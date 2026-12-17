using System;
using System.Runtime.InteropServices;

namespace FlylinkStudio;

public partial class App : System.Windows.Application
{
    [DllImport("user32.dll")]
    private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    static App()
    {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
    }
}
