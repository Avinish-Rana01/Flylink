#pragma once
#include <stdint.h>
#ifdef FLYLINK_BUILD
#define FL __declspec(dllexport)
#else
#define FL __declspec(dllimport)
#endif
#ifdef __cplusplus
extern "C"
{
#endif
    typedef struct
    {
        float vibrance, shadows, sharpen, contrast, brightness, gamma, warmth;
    } FilterParams;
    typedef struct
    {
        int state, width, height, hardware, capture, decode, render, kbps, delayMs, bufferMB, recording,
            silenceMs, audio, error;
        float left, right;
    } EngineStats;
    typedef struct
    {
        int audioOnly, control;
    } StreamConfig;
    typedef void *Studio;
    FL Studio flylink_create(void);
    FL void flylink_destroy(Studio);
    FL int flylink_open_capture_window(Studio, const wchar_t *, int, int, int);
    FL void flylink_show_capture_window(Studio, int);
    FL int flylink_capture_visible(Studio);
    FL int flylink_start_stream(Studio, int, int, int, StreamConfig);
    FL void flylink_stop_stream(Studio);
    FL void flylink_set_canvas_mode(Studio, int);
    FL void flylink_set_color_filter(Studio, FilterParams);
    FL void flylink_set_audio_params(Studio, float, int, int);
    FL int flylink_start_recording(Studio, const wchar_t *);
    FL void flylink_stop_recording(Studio);
    FL void flylink_enable_replay_buffer(Studio, int);
    FL int flylink_save_replay(Studio, const wchar_t *);
    FL int flylink_take_screenshot(Studio, const wchar_t *, int);
    FL int flylink_display_power(Studio, int);
    FL void flylink_get_stats(Studio, EngineStats *);
#ifdef __cplusplus
}
#endif
