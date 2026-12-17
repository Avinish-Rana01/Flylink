#include "common.h"
#include <d3dcompiler.h>
#include <iostream>
#include <fstream>

static void transmit(SOCKET s, const void *p, int n)
{
    while (n > 0)
    {
        int sent = send(s, (const char *)p, n, 0);
        check(sent > 0);
        p = (const char *)p + sent;
        n -= sent;
    }
}
static void frame(SOCKET s, int flags, int64_t pts, const uint8_t *bytes, int size)
{
    uint32_t words[] = {htonl(uint32_t(flags) << 24), htonl(uint32_t(pts)), htonl(size)};
    transmit(s, words, 12);
    transmit(s, bytes, size);
}
static void fixture()
{
    check(system("ffmpeg -y -loglevel error -f lavfi -i testsrc2=size=320x180:rate=25:duration=3 -c:v "
                 "libx264 -g 25 -bf 0 -f h264 fixture.h264") == 0);
    AVFormatContext *source = nullptr;
    check(avformat_open_input(&source, "fixture.h264", nullptr, nullptr) >= 0);
    check(avformat_find_stream_info(source, nullptr) >= 0);
    auto engine = flylink_create();
    check(engine && flylink_open_capture_window(engine, L"Flylink test", 640, 360, 1));
    auto address = std::to_wstring(now());
    auto record = L"record-" + address + L".mkv", replay = L"clip-" + address + L".mkv",
         image = L"frame-" + address + L".png";
    auto server = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    sockaddr_in endpoint{};
    endpoint.sin_family = AF_INET;
    endpoint.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    check(bind(server, (sockaddr *)&endpoint, sizeof(endpoint)) == 0);
    int len = sizeof(endpoint);
    getsockname(server, (sockaddr *)&endpoint, &len);
    listen(server, 3);
    auto port = ntohs(endpoint.sin_port);
    check(flylink_start_stream(engine, port, port, 0, {}));
    auto v = accept(server, nullptr, nullptr);
    char dummy = 0;
    transmit(v, &dummy, 1);
    auto a = accept(server, nullptr, nullptr);
    char name[64] = "Fixture";
    transmit(v, name, 64);
    transmit(v, "h264", 4);
    transmit(a, "\0raw", 4);
    uint32_t session[] = {htonl(0x80000000), htonl(320), htonl(180)};
    transmit(v, session, 12);
    auto config = source->streams[0]->codecpar;
    frame(v, 64, 0, config->extradata, config->extradata_size);
    // Encoders can initialize after the normal 2.5s steady-state watchdog.
    std::this_thread::sleep_for(3100ms);
    AVPacket *p = av_packet_alloc();
    int i = 0;
    while (av_read_frame(source, p) >= 0)
    {
        frame(v, (p->flags & AV_PKT_FLAG_KEY) ? 32 : 0, 40000 * i, p->data, p->size);
        std::array<int16_t, 3840> pcm{};
        for (int j = 0; j < 1920; j++)
            pcm[2 * j] = pcm[2 * j + 1] = int16_t(300 * sin(.06 * j));
        frame(a, 0, 40000 * i, (uint8_t *)pcm.data(), sizeof(pcm));
        av_packet_unref(p);
        std::this_thread::sleep_for(40ms);
        if (i == 8)
            check(flylink_start_recording(engine, record.c_str()));
        if (i == 38)
            check(flylink_take_screenshot(engine, image.c_str(), 1));
        i++;
    }
    av_packet_free(&p);
    avformat_close_input(&source);
    std::this_thread::sleep_for(200ms);
    EngineStats stats{};
    flylink_get_stats(engine, &stats);
    std::cout << "Preview " << stats.width << "x" << stats.height << " render " << stats.render
              << "fps, hardware " << stats.hardware << ", error " << stats.error << std::endl;
    check(stats.render > 0 && stats.width == 320 && std::filesystem::file_size(image) > 1024);
    std::this_thread::sleep_for(3000ms);
    flylink_get_stats(engine, &stats);
    check(stats.state == -1);
    closesocket(v);
    closesocket(a);
    flylink_stop_stream(engine);
    check(flylink_save_replay(engine, replay.c_str()));

    // Reconnect on the same capture window with an Opus-only stream. The
    // recorder should start a new MKV and replay should keep both parts.
    check(system("ffmpeg -y -loglevel error -f lavfi -i sine=duration=1:frequency=880:sample_rate=48000 "
                 "-ac 2 -c:a libopus fixture.opus") == 0);
    check(avformat_open_input(&source, "fixture.opus", nullptr, nullptr) >= 0);
    check(avformat_find_stream_info(source, nullptr) >= 0);
    check(flylink_start_stream(engine, 0, port, 0, {1, 0}));
    a = accept(server, nullptr, nullptr);
    transmit(a, &dummy, 1);
    transmit(a, name, 64);
    transmit(a, "opus", 4);
    config = source->streams[0]->codecpar;
    frame(a, 64, 0, config->extradata, config->extradata_size);
    p = av_packet_alloc();
    i = 0;
    while (av_read_frame(source, p) >= 0)
    {
        frame(a, 0, 20000 * i++, p->data, p->size);
        av_packet_unref(p);
        std::this_thread::sleep_for(20ms);
    }
    av_packet_free(&p);
    avformat_close_input(&source);
    flylink_get_stats(engine, &stats);
    check(stats.width == 0 && stats.state == 2 && stats.recording && stats.error != 4);
    flylink_stop_recording(engine);
    check(flylink_save_replay(engine, (L"both-" + address + L".mkv").c_str()));
    closesocket(a);
    closesocket(server);
    flylink_destroy(engine);
    for (auto prefix : {L"both-", L"record-"})
    {
        auto file = prefix + address + L"-part2.mkv";
        check(_wsystem((L"ffmpeg -loglevel error -xerror -i " + file + L" -map 0:a -f null -").c_str()) == 0);
    }
    for (auto file : {record, replay})
    {
        check(_wsystem((L"ffprobe -v error -show_entries stream=codec_name " + file).c_str()) == 0);
        check(_wsystem(
                  (L"ffmpeg -loglevel error -xerror -i " + file + L" -map 0:v -map 0:a -f null -").c_str()) ==
              0);
    }
    std::ifstream in(record, std::ios::binary);
    Bytes saved((std::istreambuf_iterator<char>(in)), {});
    std::ofstream interrupted("interrupted.mkv", std::ios::binary);
    interrupted.write((char *)saved.data(), saved.size() * 9 / 10);
    interrupted.close();
    check(system("ffprobe -v error -select_streams v -show_entries stream=width interrupted.mkv") == 0);
}
int main()
{
    uint8_t h[] = {128, 0, 0, 0, 0, 0, 5, 0, 0, 0, 2, 208};
    Header header(h);
    check(header.session && header.w == 1280 && header.h == 720);
    h[0] = 32;
    Header key(h);
    check(key.key && key.size == 720);
    h[0] = 64;
    check(Header(h).config);
    Ring ring;
    ring.seconds = 1;
    auto data = std::make_shared<Bytes>(10);
    ring.add({true, true, 0, data});
    ring.add({true, false, 500000, data});
    ring.add({true, true, 1400000, data});
    check(ring.snapshot(true).size() == 1 && ring.bytes == 20);
    check(drift(1440) == 0 && drift(2880) < 0);
    for (auto stage : {"vs", "ps"})
    {
        ComPtr<ID3DBlob> blob, log;
        auto r = D3DCompileFromFile(L"filter.hlsl", nullptr, nullptr, stage,
                                    *stage == 'v' ? "vs_5_0" : "ps_5_0", 0, 0, &blob, &log);
        if (log)
            fprintf(stderr, "%s", (char *)log->GetBufferPointer());
        hr(r);
    }
    fixture();
}
