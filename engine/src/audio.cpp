#include "common.h"
#include <audioclient.h>
#include <mmdeviceapi.h>
void Sound::push(AVFrame *f, Engine &e)
{
    AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO;
    if (!swr)
    {
        check(swr_alloc_set_opts2(&swr, &stereo, AV_SAMPLE_FMT_FLT, 48000, &f->ch_layout,
                                  AVSampleFormat(f->format), f->sample_rate, 0, nullptr) >= 0);
        check(swr_init(swr) >= 0);
    }
    int64_t target = e.due(f->pts) + 1000ll * std::max(0, e.offset.load());
    std::lock_guard g(lock);
    if (pcm.empty())
        first = target;
    int frames = int(pcm.size() / 2);
    const int delta =
        int(std::clamp<int64_t>((first + frames * 1000000ll / 48000 - target) * 48 / 1000, -2400, 2400));
    if (std::abs(delta) > 1440)
    {
        pcm.clear();
        first = target;
    }
    else
        swr_set_compensation(swr, drift(1440 + delta), 48000);
    int cap = swr_get_out_samples(swr, f->nb_samples);
    check(cap > 0);
    std::vector<float> samples(cap * 2);
    auto bytes = (uint8_t *)samples.data();
    int n = swr_convert(swr, &bytes, cap, (const uint8_t **)f->extended_data, f->nb_samples);
    check(n >= 0);
    pcm.insert(pcm.end(), samples.begin(), samples.begin() + 2 * n);
    if (pcm.size() > 48000)
    {
        pcm.clear();
        first = 0;
    }
}
void Engine::play(std::stop_token stop, Sound &sound)
{
    hr(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
    struct Cleanup
    {
        HANDLE event = CreateEvent(nullptr, FALSE, FALSE, nullptr);
        ~Cleanup()
        {
            CloseHandle(event);
            CoUninitialize();
        }
    } cleanup;
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDevice> device;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioRenderClient> sink;
    hr(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)));
    hr(devices->GetDefaultAudioEndpoint(eRender, eConsole, &device));
    hr(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void **)client.GetAddressOf()));
    WAVEFORMATEX fmt{WAVE_FORMAT_IEEE_FLOAT, 2, 48000, 384000, 8, 32, 0};
    hr(client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                          AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                              AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                          250000, 0, &fmt, nullptr));
    hr(client->SetEventHandle(cleanup.event));
    hr(client->GetService(IID_PPV_ARGS(&sink)));
    UINT32 size = 0;
    hr(client->GetBufferSize(&size));
    hr(client->Start());
    while (!stop.stop_requested() && active)
    {
        if (WaitForSingleObject(cleanup.event, 100) != WAIT_OBJECT_0)
            continue;
        UINT32 used = 0;
        hr(client->GetCurrentPadding(&used));
        auto frames = size - used;
        if (!frames)
            continue;
        BYTE *raw = nullptr;
        hr(sink->GetBuffer(frames, &raw));
        auto dest = (float *)raw;
        float l = 0, r = 0, scale = muted ? 0.f : gain.load();
        std::fill_n(dest, frames * 2, 0.f);
        {
            std::lock_guard g(sound.lock);
            auto &q = sound.pcm;
            const auto playAt = now() + used * 1000000ll / 48000;
            if (!q.empty() && playAt - sound.first > 100000)
            {
                size_t skip = std::min(q.size() / 2, size_t((playAt - sound.first) * 48 / 1000));
                q.erase(q.begin(), q.begin() + 2 * skip);
                sound.first += skip * 1000000 / 48000;
            }
            const auto gap = std::clamp<int64_t>((sound.first - playAt) * 48 / 1000, 0, frames);
            auto count = std::min(q.size() / 2, size_t(frames - gap));
            for (size_t i = 0; i < count; i++)
            {
                float a = q.front();
                q.pop_front();
                float b = q.front();
                q.pop_front();
                l = std::max(l, std::abs(a));
                r = std::max(r, std::abs(b));
                dest[(i + gap) * 2] = std::clamp(a * scale, -1.f, 1.f);
                dest[(i + gap) * 2 + 1] = std::clamp(b * scale, -1.f, 1.f);
            }
            sound.first += count * 1000000 / 48000;
        }
        left = std::max(l, left.load() * .92f);
        right = std::max(r, right.load() * .92f);
        if (l > .001f || r > .001f)
            lastSound = now();
        hr(sink->ReleaseBuffer(frames, 0));
    }
    client->Stop();
}
