#include "common.h"
void Mux::close()
{
    if (ctx)
    {
        av_write_trailer(ctx);
        avio_closep(&ctx->pb);
        avformat_free_context(ctx);
        ctx = nullptr;
    }
}
bool Mux::open(const Tracks &t, const std::wstring &path)
{
    close();
    index[0] = index[1] = -1;
    last[0] = last[1] = -1;
    origin = -1;
    flush = 0;
    auto raw = std::filesystem::path(path).u8string();
    auto name = reinterpret_cast<const char *>(raw.c_str());
    if (!t.valid() || std::filesystem::exists(path) ||
        avformat_alloc_output_context2(&ctx, nullptr, "matroska", name) < 0)
        return false;
    auto track = [&](AVCodecID id, bool video, const Bytes &extra) {
        if (!id)
            return true;
        auto s = avformat_new_stream(ctx, nullptr);
        if (!s)
            return false;
        s->time_base = {1, 1000000};
        index[video] = s->index;
        auto p = s->codecpar;
        p->codec_id = id;
        p->codec_type = video ? AVMEDIA_TYPE_VIDEO : AVMEDIA_TYPE_AUDIO;
        if (video)
        {
            p->width = t.width;
            p->height = t.height;
        }
        else
        {
            p->sample_rate = 48000;
            av_channel_layout_default(&p->ch_layout, 2);
            p->bits_per_coded_sample = 16;
        }
        if (!extra.empty())
        {
            p->extradata = (uint8_t *)av_mallocz(extra.size() + AV_INPUT_BUFFER_PADDING_SIZE);
            if (!p->extradata)
                return false;
            memcpy(p->extradata, extra.data(), extra.size());
            p->extradata_size = int(extra.size());
        }
        return true;
    };
    ctx->max_interleave_delta = 200000;
    AVDictionary *opts = nullptr;
    av_dict_set(&opts, "cluster_time_limit", "500", 0);
    const bool ok = track(t.v, true, t.vc) && track(t.a, false, t.ac) &&
                    avio_open(&ctx->pb, name, AVIO_FLAG_WRITE) >= 0 && avformat_write_header(ctx, &opts) >= 0;
    av_dict_free(&opts);
    if (!ok)
    {
        avio_closep(&ctx->pb);
        avformat_free_context(ctx);
        ctx = nullptr;
    }
    return ok;
}
bool Mux::put(const Item &item)
{
    if (!ctx)
        return false;
    int idx = index[item.video];
    if (idx < 0)
        return true;
    if (origin < 0)
        origin = item.pts;
    if (item.pts < origin)
        return true;
    auto pkt = av_packet_alloc();
    if (!pkt)
        return false;
    if (av_new_packet(pkt, int(item.data->size())) < 0)
    {
        av_packet_free(&pkt);
        return false;
    }
    memcpy(pkt->data, item.data->data(), item.data->size());
    pkt->stream_index = idx;
    auto pts = av_rescale_q(item.pts - origin, {1, 1000000}, ctx->streams[idx]->time_base);
    pkt->pts = pkt->dts = last[idx] = std::max(last[idx] + 1, pts);
    if (!item.video || item.key)
        pkt->flags |= AV_PKT_FLAG_KEY;
    int result = av_interleaved_write_frame(ctx, pkt);
    av_packet_free(&pkt);
    if (now() - flush >= 500000)
    {
        avio_flush(ctx->pb);
        flush = now();
    }
    return result >= 0 && ctx->pb->error >= 0;
}
void Archive::add(const Item &item)
{
    std::lock_guard g(lock);
    if (!tracks.valid())
        return;
    ring.add(item);
    if (!tail.empty() &&
        (ring.bytes + tailBytes > 512ull * 1024 * 1024 ||
         (!ring.items.empty() && item.pts - ring.items.front().pts >= int64_t(ring.seconds) * 1000000)))
        discardTail();
    if (path.empty())
        return;
    if (!file.ctx)
    {
        if (tracks.v && !(item.video && item.key))
            return;
        auto dest = std::filesystem::path(path);
        if (part)
            dest.replace_filename(dest.stem().wstring() + L"-part" + std::to_wstring(part + 1) + L".mkv");
        ++part;
        if (!file.open(tracks, dest.wstring()))
        {
            failed = true;
            path.clear();
            return;
        }
    }
    if (!file.put(item))
    {
        failed = true;
        file.close();
        path.clear();
    }
}
bool Archive::save(const std::wstring &target)
{
    Tracks config;
    std::vector<Item> copy;
    Tracks prior;
    std::vector<Item> older;
    {
        std::lock_guard g(lock);
        config = tracks;
        copy = ring.snapshot(tracks.v != AV_CODEC_ID_NONE);
        if (!tail.empty())
        {
            auto remaining =
                int64_t(ring.seconds) * 1000000 - (copy.empty() ? 0 : copy.back().pts - copy.front().pts);
            auto start = tail.begin();
            while (start != tail.end() && (tail.back().pts - start->pts > remaining ||
                                           (previous.v && !(start->video && start->key))))
                ++start;
            older.assign(start, tail.end());
            prior = previous;
        }
    }
    auto write = [](const Tracks &t, const std::vector<Item> &items, const std::wstring &name) {
        Mux out;
        if (items.empty() || !out.open(t, name))
            return false;
        for (auto &p : items)
            if (!out.put(p))
                return false;
        out.close();
        return true;
    };
    if (older.empty())
        return write(config, copy, target);
    if (!write(prior, older, target))
        return false;
    if (copy.empty())
        return true;
    auto path = std::filesystem::path(target);
    return write(config, copy, path.replace_filename(path.stem().wstring() + L"-part2.mkv").wstring());
}
