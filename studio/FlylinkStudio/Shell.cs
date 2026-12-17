using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace FlylinkStudio;

public partial class MainWindow
{
    private bool light, collapsed, wasMaximized;
    private readonly List<string> messages = new();
    private static readonly string ThemeFile = Path.Combine(Local, "appearance.txt");

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int length);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int x, y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int left, top, right, bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct MINMAXINFO
    {
        public POINT ptReserved, ptMaxSize, ptMaxPosition, ptMinTrackSize, ptMaxTrackSize;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    private struct MONITORINFO
    {
        public int cbSize;
        public RECT rcMonitor, rcWork;
        public uint dwFlags;
    }

    private IntPtr ShellWndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == 0x0024) // WM_GETMINMAXINFO: clamp maximized frameless window to monitor work area
        {
            var monitor = MonitorFromWindow(hwnd, 2); // MONITOR_DEFAULTTONEAREST
            if (monitor != IntPtr.Zero)
            {
                var info = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
                if (GetMonitorInfo(monitor, ref info))
                {
                    var mmi = Marshal.PtrToStructure<MINMAXINFO>(lParam);
                    mmi.ptMaxPosition.x = Math.Abs(info.rcWork.left - info.rcMonitor.left);
                    mmi.ptMaxPosition.y = Math.Abs(info.rcWork.top - info.rcMonitor.top);
                    mmi.ptMaxSize.x = Math.Abs(info.rcWork.right - info.rcWork.left);
                    mmi.ptMaxSize.y = Math.Abs(info.rcWork.bottom - info.rcWork.top);
                    Marshal.StructureToPtr(mmi, lParam, true);
                }
            }
        }
        return IntPtr.Zero;
    }

    void InitializeShell()
    {
        SourceInitialized += (_, _) =>
        {
            var handle = new WindowInteropHelper(this).Handle;
            HwndSource.FromHwnd(handle)?.AddHook(ShellWndProc);
            int rounded = 2, none = -2;
            DwmSetWindowAttribute(handle, 33, ref rounded, 4);
            DwmSetWindowAttribute(handle, 34, ref none, 4);
        };
        StateChanged += (_, _) =>
        {
            if (WindowState != WindowState.Minimized) wasMaximized = WindowState == WindowState.Maximized;
            bool full = WindowState == WindowState.Maximized;
            Root.Margin = new Thickness(0);
            MaxGlyph.Data = Geometry.Parse(full ? "M4 8H16V20H4ZM8 8V4H20V16H16" : "M5 5H19V19H5Z");
        };
        foreach (var box in new[] { PowerOff, Control, Thermal, Mute })
            box.Click += AnimateSwitch;
        if (Environment.GetCommandLineArgs().Length == 1)
        {
            var work = SystemParameters.WorkArea;
            if (Width > work.Width - 24) Width = Math.Max(MinWidth, work.Width - 24);
            if (Height > work.Height - 24) Height = Math.Max(MinHeight, work.Height - 24);
            WindowStartupLocation = WindowStartupLocation.Manual;
            Left = work.Left + Math.Max(0, (work.Width - Width) / 2);
            Top = work.Top + Math.Max(0, (work.Height - Height) / 2);
            try { if (File.Exists(ThemeFile)) SetTheme(File.ReadAllText(ThemeFile) == "light"); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        LogMessage(d.Notice);
    }

    private static DoubleAnimation Tween(double to, int ms) => new()
    {
        To = to,
        Duration = TimeSpan.FromMilliseconds(SystemParameters.ClientAreaAnimation ? ms : 0),
        EasingFunction = new CubicEase { EasingMode = EasingMode.EaseInOut }
    };

    private static void AnimateSwitch(object sender, RoutedEventArgs e)
    {
        // Click covers pointer and keyboard activation without animating restored values.
        var box = (CheckBox)sender;
        if (box.Template.FindName("Knob", box) is not FrameworkElement knob) return;
        var slide = new TranslateTransform();
        knob.RenderTransform = slide;
        var animation = Tween(0, 165);
        animation.From = box.IsChecked == true ? -20 : 20;
        slide.BeginAnimation(TranslateTransform.XProperty, animation);
    }

    void ModeBarSizeChanged(object sender, SizeChangedEventArgs e)
    {
        bool narrow = e.NewSize.Width < 810;
        DockPanel.SetDock(SwitchPanel, narrow ? Dock.Bottom : Dock.Right);
        SwitchPanel.Margin = narrow ? new Thickness(0, 12, 0, 0) : new Thickness();
        Metrics.Rows = narrow ? 2 : 1;
    }

    void CollapseClick(object sender, RoutedEventArgs e)
    {
        collapsed = !collapsed;
        Sidebar.BeginAnimation(WidthProperty, Tween(collapsed ? 0 : 216, 240));
        SideOffset.BeginAnimation(TranslateTransform.XProperty, Tween(collapsed ? -22 : 0, 240));
        SideContent.BeginAnimation(OpacityProperty, Tween(collapsed ? 0 : 1, 170));
        SideContent.IsEnabled = !collapsed;
    }

    void SetTheme(bool useLight)
    {
        light = useLight;
        var theme = new Uri(light ? "Light.xaml" : "Dark.xaml", UriKind.Relative);
        Application.Current.Resources.MergedDictionaries[0] = new ResourceDictionary { Source = theme };
        ThemeGlyph.Data = Geometry.Parse(light ? "M20 15A9 9 0 0 1 9 3A9.5 9.5 0 1 0 20 15Z" : "M12 17A5 5 0 1 0 11.99 17M12 1V3M12 21V23M1 12H3M21 12H23M4 4L5.6 5.6M18.4 18.4L20 20M4 20L5.6 18.4M18.4 5.6L20 4");
        d.Light = light;
        if (ready) Tick(false);
    }

    void ThemeClick(object sender, RoutedEventArgs e)
    {
        SetTheme(!light);
        try { File.WriteAllText(ThemeFile, light ? "light" : "dark"); }
        catch (Exception ex) { Note(ex.Message); }
    }

    void Utilities(object sender, RoutedEventArgs e) => ShowMenu(false);
    void ShowMenu(bool trayMenu)
    {
        if (trayMenu) SetForegroundWindow(new WindowInteropHelper(this).Handle);
        var menu = UtilityButton.ContextMenu!;
        menu.PlacementTarget = UtilityButton;
        menu.Placement = trayMenu ? PlacementMode.MousePoint : PlacementMode.Bottom;
        menu.IsOpen = true;
    }
    void OpenStudio(object sender, RoutedEventArgs e) { Restore(); ShowPage(0); }
    void MinimizeApp(object sender, RoutedEventArgs e) => SystemCommands.MinimizeWindow(this);
    void MaximizeApp(object sender, RoutedEventArgs e)
    {
        if (WindowState == WindowState.Maximized) SystemCommands.RestoreWindow(this);
        else SystemCommands.MaximizeWindow(this);
    }
    void ExitApp(object sender, RoutedEventArgs e) => Close();

    void LogMessage(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return;
        messages.Insert(0, $"{DateTime.Now:HH:mm:ss}    {text}");
        if (messages.Count > 100) messages.RemoveAt(100);
        Log.Text = string.Join(Environment.NewLine, messages);
    }

    void ActivityClick(object sender, RoutedEventArgs e)
    {
        if (Drawer.Visibility == Visibility.Visible) { Drawer.Visibility = Visibility.Collapsed; return; }
        Drawer.Visibility = Visibility.Visible;
        var lift = Tween(0, 200);
        lift.From = 24;
        DrawerOffset.BeginAnimation(TranslateTransform.YProperty, lift);
        var fade = Tween(1, 170);
        fade.From = 0;
        Drawer.BeginAnimation(OpacityProperty, fade);
    }
    void ClearLog(object sender, RoutedEventArgs e) { messages.Clear(); Log.Text = "No recent activity."; }
    void ShellKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape && Drawer.Visibility == Visibility.Visible)
        {
            Drawer.Visibility = Visibility.Collapsed;
            e.Handled = true;
        }
    }
}
