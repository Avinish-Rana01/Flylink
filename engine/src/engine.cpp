#include "common.h"
#include <ws2tcpip.h>
#include <mstcpip.h>

void Decoder::init(AVCodecID id, const Bytes &extra, int w, int h, AVBufferRef *gpu)
{
    avcodec_free_context(&c);
    auto codec = avcodec_find_decoder(id);
    check(codec != nullptr);
    c = avcodec_alloc_context3(codec);
    check(c != nullptr);
    c->pkt_timebase = {1, 1000000};
    c->thread_count = 1;
    c->flags |= AV_CODEC_FLAG_LOW_DELAY;
    if (w)
    {
        c->width = w;
        c->height = h;
    }
    else
    {
        c->sample_rate = 48000;
        av_channel_layout_default(&c->ch_layout, 2);
    }
    if (gpu)
    {
        c->hw_device_ctx = av_buffer_ref(gpu);
        c->get_format = [](AVCodecContext *, const AVPixelFormat *f) {
            for (auto p = f; *p != AV_PIX_FMT_NONE; ++p)
                if (*p == AV_PIX_FMT_D3D11)
                    return *p;
            return AV_PIX_FMT_NONE;
        };
    }
    if (!extra.empty())
    {
        c->extradata = (uint8_t *)av_mallocz(extra.size() + AV_INPUT_BUFFER_PADDING_SIZE);
        check(c->extradata != nullptr);
        memcpy(c->extradata, extra.data(), extra.size());
        c->extradata_size = int(extra.size());
    }
    check(avcodec_open2(c, codec, nullptr) >= 0);
}
namespace
{
struct Socket
{
    SOCKET fd = INVALID_SOCKET;
    ~Socket()
    {
        close();
    }
    void close()
    {
        if (fd != INVALID_SOCKET)
            closesocket(fd);
        fd = INVALID_SOCKET;
    }
    bool dial(int port)
    {
        close();
        fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
        if (fd == INVALID_SOCKET)
            return false;
        sockaddr_in ep{};
        ep.sin_family = AF_INET;
        ep.sin_port = htons((u_short)port);
        ep.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        DWORD timeout = 200, enabled = 1;
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, (char *)&timeout, sizeof(timeout));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, (char *)&timeout, sizeof(timeout));
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, (char *)&enabled, sizeof(enabled));
        tcp_keepalive ka{1, 2000, 500};
        DWORD bytes = 0;
        WSAIoctl(fd, SIO_KEEPALIVE_VALS, &ka, sizeof(ka), nullptr, 0, &bytes, nullptr, nullptr);
        return connect(fd, (sockaddr *)&ep, sizeof(ep)) == 0;
    }
    void read(uint8_t *out, int len, Engine &e, bool startup = false, bool idleWait = false)
    {
        const int want = len;
        int64_t until = now() + (startup ? 15000000 : 2500000);
        while (len > 0 && e.active)
        {
            int n = recv(fd, (char *)out, len, 0);
            if (n == SOCKET_ERROR && WSAGetLastError() == WSAETIMEDOUT)
            {
                const int64_t t = now();
                const int64_t peerAlive = e.lastPkt.load();
                if (t < until || (idleWait && len == want && !startup && peerAlive > 0 && t - peerAlive < 2500000))
                    continue;
            }
            check(n > 0);
            out += n;
            len -= n;
        }
        check(len == 0);
    }
    AVCodecID id(Engine &e)
    {
        uint8_t b[4];
        read(b, 4, e, true);
        if (u32(b) == 0)
            return AV_CODEC_ID_NONE;
        auto c = codec(u32(b));
        check(c != AV_CODEC_ID_NONE);
        return c;
    }
};
void consume(Socket &s, Engine &e, bool video, AVCodecID id, bool primary)
{
    Decoder decoder;
    Sound sound;
    std::jthread playback;
    if (!video)
        playback = std::jthread([&](std::stop_token t) {
            try
            {
                e.play(t, sound);
            }
            catch (...)
            {
                e.error = 3;
                e.audio = false;
            }
        });
    bool reset = true, sw = false, warming = true;
    Bytes extra;
    // A negative monitor offset holds compressed video before decoding. Retaining
    // GPU frames here would exhaust the decoder's surface pool at high FPS.
    std::deque<Item> delayed;
    int width = 0, height = 0;
    while (e.active)
    {
        uint8_t header[12];
        // Session metadata can precede the first encoded frame by several seconds.
        s.read(header, 12, e, warming, true);
        Header h(header);
        if (h.session)
        {
            check(video);
            std::lock_guard g(e.archive.lock);
            auto t = e.archive.tracks;
            width = t.width = h.w;
            height = t.height = h.h;
            t.vc.clear();
            e.archive.reset(t);
            warming = true;
            reset = true;
            extra.clear();
            delayed.clear();
            continue;
        }
        check(!video || width > 0);
        Item packet{video, h.key, h.pts, std::make_shared<Bytes>(h.size)};
        s.read(packet.data->data(), h.size, e, warming);
        e.received += h.size;
        if (h.config)
        {
            extra = *packet.data;
            reset = true;
            delayed.clear();
            std::lock_guard g(e.archive.lock);
            auto &config = video ? e.archive.tracks.vc : e.archive.tracks.ac;
            if (!config.empty() && config != extra)
            {
                e.archive.file.close();
                e.archive.ring.clear();
            }
            config = extra;
            continue;
        }
        warming = false;
        if (video)
            ++e.captured;
        e.archive.add(packet);
        e.due(packet.pts);
        delayed.push_back(std::move(packet));
        while (!delayed.empty())
        {
            if (video && delayed.size() < 40 && e.offset < 0 &&
                e.due(delayed.front().pts) - 1000LL * e.offset.load() > now())
                break;
            auto input = std::move(delayed.front());
            delayed.pop_front();
            auto output = [&](AVFrame *f) {
                e.lastPkt = now();
                if (primary)
                    e.state = 2;
                if (video)
                {
                    ++e.decoded;
                    e.hardware = f->format == AV_PIX_FMT_D3D11;
                    auto copy = std::make_shared<Frame>(f);
                    std::lock_guard g(e.lock);
                    if (e.queue.size() >= 2)
                        e.queue.pop_front();
                    e.queue.push_back(copy);
                }
                else
                    sound.push(f, e);
            };
            try
            {
                if (reset)
                {
                    decoder.init(id, extra, width, height, video && !sw ? e.gpu : nullptr);
                    reset = false;
                }
                if (!decoder.decode(input, output) && video && !sw)
                    throw std::runtime_error("decoder");
            }
            catch (...)
            {
                if (sw || !video)
                    throw;
                sw = true;
                decoder.init(id, extra, width, height);
                reset = false;
                decoder.decode(input, output);
            }
        }
    }
}
} // namespace
bool Engine::sendControl(const Bytes &b)
{
    std::lock_guard g(cmdLock);
    return command != INVALID_SOCKET && send(command, (char *)b.data(), int(b.size()), 0) == int(b.size());
}
void Engine::run(int vp, int ap, int cp)
{
    Socket vid, aud, cmd;
    try
    {
        auto &first = vp ? vid : aud;
        bool up = false;
        auto until = now() + 15000000;
        while (active && now() < until)
        {
            uint8_t dummy = 255;
            if (first.dial(vp ? vp : ap))
            {
                try
                {
                    first.read(&dummy, 1, *this);
                    up = dummy == 0;
                    if (up)
                        break;
                }
                catch (const std::runtime_error &)
                {
                    // ADB may accept the local connection before the device socket exists.
                }
            }
            std::this_thread::sleep_for(60ms);
        }
        check(up);
        if (vp && ap)
            check(aud.dial(ap));
        if (cp)
        {
            check(cmd.dial(cp));
            std::lock_guard g(cmdLock);
            command = cmd.fd;
        }
        uint8_t name[64];
        first.read(name, sizeof(name), *this, true);
        Tracks tracks;
        if (vp)
        {
            tracks.v = vid.id(*this);
            check(tracks.v && avcodec_get_type(tracks.v) == AVMEDIA_TYPE_VIDEO);
        }
        if (ap)
        {
            tracks.a = aud.id(*this);
            check(!tracks.a || avcodec_get_type(tracks.a) == AVMEDIA_TYPE_AUDIO);
        }
        check(tracks.v || tracks.a);
        audio = tracks.a != AV_CODEC_ID_NONE;
        if (ap && !tracks.a)
            error = 2;
        {
            std::lock_guard g(archive.lock);
            archive.reset(tracks);
        }
        std::jthread sound;
        if (tracks.a)
            sound = std::jthread([&] {
                try
                {
                    consume(aud, *this, false, tracks.a, !vp);
                }
                catch (...)
                {
                    if (active)
                    {
                        audio = false;
                        error = 2;
                        std::lock_guard g(archive.lock);
                        auto next = archive.tracks;
                        next.a = AV_CODEC_ID_NONE;
                        next.ac.clear();
                        archive.reset(next);
                        if (!vp)
                            active = false;
                    }
                }
            });
        try
        {
            if (tracks.v)
                consume(vid, *this, true, tracks.v, true);
            else
                while (active)
                    std::this_thread::sleep_for(40ms);
        }
        catch (...)
        {
            active = false;
        }
        active = false;
    }
    catch (...)
    {
        active = false;
    }
    {
        std::lock_guard g(cmdLock);
        command = INVALID_SOCKET;
    }
    {
        std::lock_guard g(archive.lock);
        archive.file.close();
    }
    {
        std::lock_guard g(lock);
        queue.clear();
    }
    state = -1;
}
void Engine::stop()
{
    active = false;
    if (stream.joinable())
        stream.join();
    state = 0;
    audio = false;
    left = right = 0;
    hardware = 0;
}
#define E static_cast<Engine *>(handle)
Studio flylink_create()
{
    WSADATA data{};
    if (WSAStartup(MAKEWORD(2, 2), &data))
        return nullptr;
    return new (std::nothrow) Engine;
}
void flylink_destroy(Studio handle)
{
    if (!E)
        return;
    E->stop();
    E->quit = true;
    if (E->display.joinable())
        E->display.join();
    if (E->pngWriter.joinable())
        E->pngWriter.join();
    av_buffer_unref(&E->gpu);
    delete E;
    WSACleanup();
}
int flylink_open_capture_window(Studio handle, const wchar_t *title, int w, int h, int borderless)
{
    if (E->display.joinable())
        return E->hwnd != nullptr;
    E->display = std::thread(&Engine::window, E, std::wstring(title), w, h, borderless != 0);
    for (int i = 0; i < 200 && !E->hwnd && !E->quit; i++)
        std::this_thread::sleep_for(10ms);
    return E->hwnd != nullptr;
}
void flylink_show_capture_window(Studio handle, int visible)
{
    if (E->hwnd)
        ShowWindowAsync(E->hwnd, visible ? SW_SHOWNOACTIVATE : SW_HIDE);
}
int flylink_capture_visible(Studio handle)
{
    const auto window = E->hwnd.load();
    return window && IsWindowVisible(window);
}
int flylink_start_stream(Studio handle, int v, int a, int c, StreamConfig cfg)
{
    E->stop();
    if (!(v || a) || !E->hwnd)
        return 0;
    E->error = 0;
    E->base = 0;
    E->lastPkt = 0;
    E->lastSound = now();
    E->control = cfg.control != 0;
    E->active = true;
    E->state = 1;
    E->stream = std::thread(&Engine::run, E, v, a, c);
    return 1;
}
void flylink_stop_stream(Studio handle)
{
    E->stop();
}
void flylink_set_canvas_mode(Studio handle, int mode)
{
    E->canvas = mode;
}
void flylink_set_color_filter(Studio handle, FilterParams p)
{
    std::lock_guard g(E->lock);
    E->filter = p;
}
void flylink_set_audio_params(Studio handle, float gain, int mute, int offset)
{
    E->gain = std::clamp(gain, 0.f, 2.f);
    E->muted = mute != 0;
    E->offset = std::clamp(offset, -250, 250);
}
int flylink_start_recording(Studio handle, const wchar_t *path)
{
    std::lock_guard g(E->archive.lock);
    if (E->state != 2 || !E->archive.path.empty())
        return 0;
    E->archive.path = path;
    E->archive.failed = false;
    E->archive.part = 0;
    return 1;
}
void flylink_stop_recording(Studio handle)
{
    std::lock_guard g(E->archive.lock);
    E->archive.path.clear();
    E->archive.file.close();
}
void flylink_enable_replay_buffer(Studio handle, int seconds)
{
    std::lock_guard g(E->archive.lock);
    E->archive.ring.seconds = std::clamp(seconds, 0, 120);
    if (!seconds)
    {
        E->archive.ring.clear();
        E->archive.discardTail();
    }
}
int flylink_save_replay(Studio handle, const wchar_t *path)
{
    try
    {
        return E->archive.save(path);
    }
    catch (...)
    {
        return 0;
    }
}
int flylink_take_screenshot(Studio handle, const wchar_t *path, int filter)
{
    std::lock_guard g(E->lock);
    if (E->state != 2 || !E->shot.empty())
        return 0;
    E->shot = path;
    E->filtered = filter != 0;
    return 1;
}
int flylink_display_power(Studio handle, int on)
{
    return E->sendControl({10, uint8_t(on != 0)});
}
void flylink_get_stats(Studio handle, EngineStats *s)
{
    std::lock_guard g(E->archive.lock);
    auto dt = now() - E->sample;
    auto &r = E->rates;
    if (dt >= 950000)
    {
        r.capture = int(E->captured.exchange(0) * 1000000 / dt);
        r.decode = int(E->decoded.exchange(0) * 1000000 / dt);
        r.render = int(E->rendered.exchange(0) * 1000000 / dt);
        r.kbps = int(E->received.exchange(0) * 8000 / dt);
        E->sample = now();
    }
    auto &t = E->archive.tracks;
    r.state = E->state;
    r.width = t.width;
    r.height = t.height;
    r.hardware = E->hardware;
    r.delayMs = E->delay;
    r.bufferMB = int((E->archive.ring.bytes + E->archive.tailBytes) / 1048576);
    r.recording = !E->archive.path.empty();
    r.audio = E->audio;
    r.left = E->left;
    r.right = E->right;
    r.silenceMs = r.audio ? int((now() - E->lastSound) / 1000) : 0;
    r.error = E->archive.failed ? 4 : E->error.load();
    *s = r;
}
