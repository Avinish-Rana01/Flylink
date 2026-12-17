using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
namespace FlylinkStudio;

internal sealed class Hotkeys : IDisposable
{
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr h, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr h, int id);
    readonly HwndSource source; readonly Action<int> handler;
    public Hotkeys(Window w, Action<int> action)
    {
        source = (HwndSource)PresentationSource.FromVisual(w); handler = action;
        source.AddHook(Hook);
    }
    IntPtr Hook(IntPtr h, int m, IntPtr w, IntPtr l, ref bool handled)
    {
        if (m == 0x0312) { handled = true; handler((int)w); }
        return IntPtr.Zero;
    }
    public bool Register(string keys)
    {
        if (keys.Length != 3) return false;
        Clear(); bool result = true;
        for (int i = 0; i < keys.Length; i++) result &= RegisterHotKey(source.Handle, 500 + i, 0x4006, keys[i]);
        return result;
    }
    void Clear() { for (int i = 0; i < 3; i++) UnregisterHotKey(source.Handle, 500 + i); }
    public void Dispose() { Clear(); source.RemoveHook(Hook); }
}
