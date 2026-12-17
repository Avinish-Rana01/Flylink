using System;
using System.Threading.Tasks;
using System.Runtime.InteropServices;
namespace FlylinkStudio;

[StructLayout(LayoutKind.Sequential)]
public struct Filter(float vibrance, float lift, float sharp, float contrast, float brightness, float gamma, float warmth)
{
    public float Vibrance = vibrance, Lift = lift, Sharp = sharp, Contrast = contrast, Brightness = brightness, Gamma = gamma, Warmth = warmth;
    public static readonly Filter[] Presets = [new(0, 0, 0, 1, 0, 1, 0), new(.55f, .10f, .60f, 1.12f, 0, 1.05f, -.025f), new(.85f, .08f, .55f, 1.25f, .02f, 1.08f, 0), new(.28f, .38f, .4f, 1, .03f, 1.3f, 0), new(.10f, .03f, .15f, 1.1f, -.03f, 1.04f, .09f)];
}
[StructLayout(LayoutKind.Sequential)]
public struct Stats
{
    public int State, Width, Height, Hardware, Capture, Decode, Render, Kbps, Delay, ReplayMb, Recording, Silence, Audio, Error;
    public float Left, Right;
}
[StructLayout(LayoutKind.Sequential)]
internal record struct StreamConfig(int AudioOnly, int Control);
internal sealed class Engine : IDisposable
{
    const string Dll = "flylink_engine.dll";
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern IntPtr flylink_create();
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_destroy(IntPtr p);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern int flylink_open_capture_window(IntPtr p, string title, int width, int height, int borderless);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_show_capture_window(IntPtr p, int visible);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern int flylink_start_stream(IntPtr p, int video, int audio, int control, StreamConfig config);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_stop_stream(IntPtr p);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_set_canvas_mode(IntPtr p, int mode);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_set_color_filter(IntPtr p, Filter filter);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_set_audio_params(IntPtr p, float gain, int mute, int offset);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern int flylink_start_recording(IntPtr p, string path);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_stop_recording(IntPtr p);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_enable_replay_buffer(IntPtr p, int seconds);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern int flylink_save_replay(IntPtr p, string path);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern int flylink_take_screenshot(IntPtr p, string path, int filtered);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern int flylink_display_power(IntPtr p, int on);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, ExactSpelling = true)] static extern void flylink_get_stats(IntPtr p, out Stats stats);
    IntPtr p = flylink_create();
    public bool Open() => p != IntPtr.Zero && flylink_open_capture_window(p, "Flylink Studio • Gameplay", 1280, 720, 1) == 1;
    public void Show(bool show) => flylink_show_capture_window(p, show ? 1 : 0);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    static extern int flylink_capture_visible(IntPtr p);
    public bool WindowVisible => flylink_capture_visible(p) != 0;
    public void Apply(Filter filter, int mode, double gain, bool mute, int shift, int seconds)
    {
        flylink_set_color_filter(p, filter); flylink_set_canvas_mode(p, mode);
        flylink_set_audio_params(p, (float)gain, mute ? 1 : 0, shift); flylink_enable_replay_buffer(p, seconds);
    }
    public void Start(int port, Profile o)
    {
        if (flylink_start_stream(p, o.OnlySound ? 0 : port, o.Sound ? port : 0, o.HasControl ? port : 0, new(o.OnlySound ? 1 : 0, o.Control ? 1 : 0)) != 1) throw new InvalidOperationException("Renderer unavailable");
    }
    public void Power(bool on) => flylink_display_power(p, on ? 1 : 0);
    public void Stop() => flylink_stop_stream(p);
    public Stats Stats { get { flylink_get_stats(p, out var s); return s; } }
    public bool Record(string name) => flylink_start_recording(p, name) != 0;
    public void StopRecord() => flylink_stop_recording(p);
    public bool Screenshot(string name, bool filtered) => flylink_take_screenshot(p, name, filtered ? 1 : 0) != 0;
    public bool Replay(string name) => flylink_save_replay(p, name) != 0;
    public void Dispose() { if (p != IntPtr.Zero) { flylink_destroy(p); p = IntPtr.Zero; } }
}
