#pragma once
#include <winsock2.h>
#include <windows.h>
#include <wrl/client.h>
#include <d3d11.h>
#include <array>
#include <cmath>
#include <chrono>
#include <mutex>
#include <thread>
#include <atomic>
#include <deque>
#include <filesystem>
#include <algorithm>
#include <string>
#include <vector>
#include <memory>
#include <span>
#include <stdexcept>
#include "flylink_engine.h"
extern "C"
{
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/hwcontext_d3d11va.h>
#include <libavutil/imgutils.h>
#include <libswscale/swscale.h>
#include <libswresample/swresample.h>
}
using Microsoft::WRL::ComPtr;
using namespace std::chrono_literals;
using Bytes = std::vector<uint8_t>;
inline int64_t now()
{
    return std::chrono::duration_cast<std::chrono::microseconds>(
               std::chrono::steady_clock::now().time_since_epoch())
        .count();
}
inline void check(bool ok)
{
    if (!ok)
        throw std::runtime_error("media operation failed");
}
inline void hr(HRESULT r)
{
    check(SUCCEEDED(r));
}
inline uint32_t u32(const uint8_t *p)
{
    return (uint32_t(p[0]) << 24) | (p[1] << 16) | (p[2] << 8) | p[3];
}
struct Header
{
    bool session, config, key;
    int64_t pts;
    uint32_t size, w, h;
    explicit Header(const uint8_t *p)
    {
        session = p[0] & 128;
        config = !session && (p[0] & 64);
        key = !session && (p[0] & 32);
        pts = (int64_t(u32(p) & 0x1fffffff) << 32) | u32(p + 4);
        w = session ? u32(p + 4) : 0;
        h = session ? u32(p + 8) : 0;
        size = session ? 0 : u32(p + 8);
        check(session ? (w && h && w <= 8192 && h <= 8192 && uint64_t(w) * h <= 33554432)
                      : (size && size <= 32 * 1024 * 1024));
    }
};
inline AVCodecID codec(unsigned id)
{
    switch (id)
    {
    case 0x68323634:
        return AV_CODEC_ID_H264;
    case 0x68323635:
        return AV_CODEC_ID_HEVC;
    case 0x617631:
        return AV_CODEC_ID_AV1;
    case 0x6f707573:
        return AV_CODEC_ID_OPUS;
    case 0x616163:
        return AV_CODEC_ID_AAC;
    case 0x666c6163:
        return AV_CODEC_ID_FLAC;
    case 0x726177:
        return AV_CODEC_ID_PCM_S16LE;
    default:
        return AV_CODEC_ID_NONE;
    }
}
struct Item
{
    bool video, key;
    int64_t pts;
    std::shared_ptr<Bytes> data;
};
struct Tracks
{
    AVCodecID v = AV_CODEC_ID_NONE, a = AV_CODEC_ID_NONE;
    int width = 0, height = 0;
    Bytes vc, ac;
    bool valid() const
    {
        return (v != AV_CODEC_ID_NONE || a != AV_CODEC_ID_NONE) &&
               (!v || (width && height && (!vc.empty() || v == AV_CODEC_ID_AV1))) &&
               (!a || a == AV_CODEC_ID_PCM_S16LE || !ac.empty());
    }
};
struct Ring
{
    int seconds = 60;
    size_t bytes = 0;
    std::deque<Item> items;
    void clear()
    {
        items.clear();
        bytes = 0;
    }
    void add(const Item &p)
    {
        if (!seconds)
            return;
        items.push_back(p);
        bytes += p.data->size();
        while (!items.empty() &&
               (bytes > 512ull * 1024 * 1024 || p.pts - items.front().pts > int64_t(seconds) * 1000000))
        {
            bytes -= items.front().data->size();
            items.pop_front();
        }
    }
    std::vector<Item> snapshot(bool video) const
    {
        auto start = items.begin();
        if (video)
            while (start != items.end() && (!start->video || !start->key))
                ++start;
        return {start, items.end()};
    }
};
struct Mux
{
    AVFormatContext *ctx = nullptr;
    int index[2] = {-1, -1};
    int64_t last[2] = {-1, -1}, origin = -1, flush = 0;
    ~Mux()
    {
        close();
    }
    void close();
    bool open(const Tracks &, const std::wstring &);
    bool put(const Item &);
};
struct Archive
{
    std::mutex lock;
    Ring ring;
    Tracks tracks;
    Mux file;
    std::wstring path;
    int part = 0;
    bool failed = false;
    Tracks previous;
    std::vector<Item> tail;
    size_t tailBytes = 0;
    void discardTail()
    {
        tail.clear();
        tailBytes = 0;
    }
    void reset(Tracks next = {})
    {
        file.close();
        if (!ring.items.empty())
        {
            auto old = ring.snapshot(tracks.v != AV_CODEC_ID_NONE);
            if (!old.empty())
            {
                tail = std::move(old);
                previous = tracks;
                tailBytes = ring.bytes;
            }
        }
        ring.clear();
        tracks = std::move(next);
    }
    void add(const Item &);
    bool save(const std::wstring &);
};
struct Decoder
{
    AVCodecContext *c = nullptr;
    ~Decoder()
    {
        avcodec_free_context(&c);
    }
    void init(AVCodecID id, const Bytes &extra, int w = 0, int h = 0, AVBufferRef *hw = nullptr);
    template <class F> bool decode(const Item &item, F callback)
    {
        auto pkt = av_packet_alloc();
        if (!pkt)
            return false;
        if (av_new_packet(pkt, int(item.data->size())) < 0)
        {
            av_packet_free(&pkt);
            return false;
        }
        memcpy(pkt->data, item.data->data(), item.data->size());
        pkt->pts = pkt->dts = item.pts;
        if (item.key)
            pkt->flags |= AV_PKT_FLAG_KEY;
        int r = avcodec_send_packet(c, pkt);
        av_packet_free(&pkt);
        if (r < 0)
            return false;
        auto frame = av_frame_alloc();
        if (!frame)
            return false;
        try
        {
            while ((r = avcodec_receive_frame(c, frame)) == 0)
            {
                callback(frame);
                av_frame_unref(frame);
            }
        }
        catch (...)
        {
            av_frame_free(&frame);
            throw;
        }
        av_frame_free(&frame);
        return r == AVERROR(EAGAIN) || r == AVERROR_EOF;
    }
};
struct Frame
{
    AVFrame *f;
    int64_t at;
    Frame(AVFrame *in) : f(av_frame_clone(in)), at(now())
    {
        check(f != nullptr);
    }
    ~Frame()
    {
        av_frame_free(&f);
    }
};
inline int drift(int queued)
{
    return std::clamp((1440 - queued) / 16, -240, 240);
}
struct Engine
{
    std::atomic<bool> active = false, quit = false;
    std::atomic<int> state = 0, error = 0, hardware = 0, canvas = 0, offset = 0, delay = 0;
    std::atomic<int64_t> lastPkt = 0, lastSound = 0, base = 0;
    std::atomic<uint64_t> captured = 0, decoded = 0, rendered = 0, received = 0;
    std::atomic<float> gain = 1, left = 0, right = 0;
    std::atomic<bool> muted = false, control = false, audio = false;
    std::thread stream, display;
    SOCKET command = INVALID_SOCKET;
    std::mutex cmdLock, lock;
    std::atomic<HWND> hwnd = nullptr;
    AVBufferRef *gpu = nullptr;
    std::deque<std::shared_ptr<Frame>> queue;
    std::jthread pngWriter;
    FilterParams filter = {0, 0, 0, 1, 0, 1, 0};
    std::wstring shot;
    bool filtered = true;
    Archive archive;
    int64_t sample = now();
    EngineStats rates{};
    void run(int, int, int);
    void window(std::wstring, int, int, bool);
    void play(std::stop_token, struct Sound &);
    void stop();
    bool sendControl(const Bytes &);
    int64_t due(int64_t pts)
    {
        auto t = now();
        int64_t zero = 0;
        base.compare_exchange_strong(zero, t - pts);
        return base.load() + pts;
    }
};
struct Sound
{
    std::mutex lock;
    std::deque<float> pcm;
    int64_t first = 0;
    SwrContext *swr = nullptr;
    ~Sound()
    {
        swr_free(&swr);
    }
    void push(AVFrame *, Engine &);
};
