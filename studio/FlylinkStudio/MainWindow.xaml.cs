using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using System.Diagnostics;
using Forms = System.Windows.Forms;

namespace FlylinkStudio;

public partial class MainWindow : Window
{
    static readonly string Local = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Flylink Studio");
    readonly Dashboard d = new();
    readonly AudioProfileStore profiles = new(Path.Combine(Local, "audio.json"));
    readonly DispatcherTimer clock = new() { Interval = TimeSpan.FromMilliseconds(250) };
    readonly CancellationTokenSource lifetime = new();
    readonly Stopwatch recording = new();
    readonly Engine engine = new();
    SessionSupervisor supervisor = null!;
    Hotkeys? hotkeys;
    CompanionService? companion;
    CompanionStreamBridge? activeBridge;
    Forms.NotifyIcon? tray;
    CancellationTokenSource? session;
    Health? health;
    Task? stream, replay, export;
    string profileKey = "", keys = "RSP";
    bool ready, applying, visible, closing, closed, scanning;
    long nextScan, nextSpace, nextCompanionSync;
    Device? Phone => Devices.SelectedItem as Device;
    CheckBox[] Tests => [Game, Mic, Squad, Echo];

    public MainWindow()
    {
        InitializeComponent(); InitializeShell(); DataContext = d;
        supervisor = new(engine, Report, h => health = h);
        Loaded += Initialize;
        Closing += Shutdown;
        clock.Tick += (_, _) => Tick();
        Mute.Click += (_, _) => Apply();
        Thermal.Click += (_, _) => supervisor.ThermalGuard = Thermal.IsChecked == true;
    }
    async void Initialize(object sender, RoutedEventArgs e)
    {
        Loaded -= Initialize;
        var preview = Environment.GetCommandLineArgs().Skip(1).ToArray();
        bool test = preview.Length == 2 && preview[0] == "--preview";
        try
        {
            if (!engine.Open()) throw new InvalidOperationException("Could not initialize Direct3D. Check the display driver and installation files.");
            ready = true; ShowPage(0); Apply(); Tick(false);
            if (test)
            {
                d.CompanionEndpoint = "192.168.1.10:27190";
                d.CompanionCode = "482915";
                SetKeys(keys);
                for (int i = 0; i < 6; i++)
                {
                    ShowPage(i < 3 ? i : 0);
                    if (i == 3)
                    {
                        Width = MinWidth;
                        Thermal.IsChecked = true;
                        Thermal.RaiseEvent(new RoutedEventArgs(CheckBox.ClickEvent));
                        OnlyAudio.IsChecked = true;
                        if (Screen.IsChecked == true) throw new InvalidOperationException("Capture modes must be exclusive.");
                    }
                    if (i == 4)
                    {
                        CollapseClick(this, new());
                        ActivityClick(this, new());
                    }
                    if (i == 5)
                    {
                        if (Sidebar.ActualWidth > 1) throw new InvalidOperationException("Sidebar failed to collapse.");
                        SetTheme(true);
                        CollapseClick(this, new());
                        Width = 1260;
                    }
                    Tick(false);
                    if (i >= 3) await Task.Delay(350);
                    await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
                    var element = (FrameworkElement)Content;
                    var bitmap = new RenderTargetBitmap((int)element.ActualWidth, (int)element.ActualHeight, 96, 96, PixelFormats.Pbgra32);
                    bitmap.Render(element); var png = new PngBitmapEncoder(); png.Frames.Add(BitmapFrame.Create(bitmap));
                    using var output = File.Create(Path.Combine(preview[1], $"page{i}.png")); png.Save(output);
                }
                Close(); return;
            }
            Directory.CreateDirectory(Local);
            Directory.CreateDirectory(Clips.Folder);
            hotkeys = new(this, id =>
            {
                if (id == 500) Record(this, new());
                if (id == 501) Replay(this, new());
                if (id == 502) Shot(this, new());
            });
            companion = new(Path.Combine(Local, "companion_code.txt"));
            d.CompanionEndpoint = companion.EndpointDisplay;
            d.CompanionCode = companion.PairingCode;
            companion.ConnectionChanged += (connected, model) => Dispatcher.BeginInvoke(() =>
            {
                d.CompanionStatus = connected ? $"Connected · {model} (Remote Deck & Wi-Fi ready)" : "Waiting for Companion app on Wi-Fi.";
                if (!connected && session == null) health = null;
                Note(connected ? $"Companion connected: {model}" : "Companion disconnected.");
                d.Update();
            });
            companion.HealthReceived += h => Dispatcher.BeginInvoke(() =>
            {
                if (session == null || activeBridge != null) health = h;
            });
            companion.RemoteAction += (cmd, val) => Dispatcher.BeginInvoke(() => HandleCompanionAction(cmd, val));
            companion.StreamStarted += bridge => Dispatcher.BeginInvoke(() => StartCompanionStream(bridge));
            companion.StreamStopped += reason => Dispatcher.BeginInvoke(() =>
            {
                if (activeBridge != null)
                {
                    if (!string.IsNullOrWhiteSpace(reason)) Note(reason);
                    session?.Cancel();
                }
            });
            string keyFile = Path.Combine(Local, "keys.txt");
            if (File.Exists(keyFile) && ValidKeys(File.ReadAllText(keyFile))) keys = File.ReadAllText(keyFile);
            SetKeys(keys);
            if (!hotkeys.Register(keys)) Note("A global key is already in use. Choose different keys in Setup.");
            tray = new Forms.NotifyIcon { Text = "Flylink Studio", Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!), Visible = true };
            tray.MouseUp += (_, e) => { if (e.Button == Forms.MouseButtons.Right) ShowMenu(true); };
            tray.DoubleClick += (_, _) => Restore();
            StateChanged += (_, _) => { if (WindowState == WindowState.Minimized) Hide(); };
            clock.Start();
            await ScanDevices();
        }
        catch (Exception ex)
        {
            if (test) { File.WriteAllText(Path.Combine(preview[1], "error.log"), ex.ToString()); Environment.ExitCode = 1; }
            else MessageBox.Show(this, ex.Message, "Studio startup", MessageBoxButton.OK, MessageBoxImage.Error);
            Close();
        }
    }
    void Restore() { Show(); WindowState = wasMaximized ? WindowState.Maximized : WindowState.Normal; Activate(); }
    async void Shutdown(object? sender, System.ComponentModel.CancelEventArgs e)
    {
        if (closed) return;
        e.Cancel = true; if (closing) return;
        closing = true; ready = false; clock.Stop(); IsEnabled = false;
        hotkeys?.Dispose(); companion?.Dispose(); tray?.Dispose(); lifetime.Cancel(); session?.Cancel();
        await Task.Yield();
        foreach (var task in new[] { stream, replay, export }) if (task != null) try { await task; } catch { }
        engine.Dispose(); lifetime.Dispose(); closed = true; Close();
    }
    void Note(string text) { LogMessage(text); d.Notice = text; d.Update(); }
    void Report(string text)
    {
        d.Status = text == "Live" ? supervisor.Quality == Quality.SelectedIndex ? "Live" : "Live · 720p60" : text.Length > 36 ? "Connecting" : text;
        if (text != "Live") Note(text);
        else
        {
            profileKey = $"{Phone?.Model}|{supervisor.Build}|{Route.SelectedIndex}";
            var steps = profiles.Load(profileKey); for (int i = 0; i < 4; i++) Tests[i].IsChecked = steps[i];
            d.ProfileName = $"{Phone?.Model}   /   {((ComboBoxItem)Route.SelectedItem).Content}";
            Note("Connected. Use Setup to check audio and configure OBS.");
        }
    }
    void Tick(bool scan = true)
    {
        if (!ready) return;
        var s = engine.Stats;
        bool live = s.State == 2;
        bool active = session != null;
        var now = Environment.TickCount64;
        if (scan && !active && now >= nextScan && !Devices.IsDropDownOpen) _ = ScanDevices();
        if (now >= nextSpace && s.Recording != 0)
        {
            nextSpace = now + 3000;
            try { if (!Clips.Space()) throw new IOException("Recording stopped. Less than 512 MB free."); }
            catch (Exception e) { engine.StopRecord(); Note(e.Message); }
        }
        if (recording.IsRunning && s.Recording == 0)
        {
            recording.Reset(); if (s.Error == 4) Note("Recording stopped. Check write access and free disk space.");
        }
        d.Timer = recording.Elapsed.ToString(@"hh\:mm\:ss");
        PeakL.Value = s.Left; PeakR.Value = s.Right;
        RecordButton.IsEnabled = live || s.Recording != 0;
        RecordLabel.Text = s.Recording != 0 ? "Stop" : "Record";
        RecordDot.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, s.Recording != 0 ? "Danger" : "ThumbHover");
        ReplayButton.IsEnabled = active && Duration.SelectedIndex > 0 && (live || s.ReplayMb > 0) && replay?.IsCompleted != false;
        ShotButton.IsEnabled = live && s.Width > 0 && OnlyAudio.IsChecked != true;
        SaveTest.IsEnabled = live && profileKey != "";
        StartButton.IsEnabled = active ? session?.IsCancellationRequested == false : Phone?.State == "device";
        visible = engine.WindowVisible;
        ObsLabel.Text = visible ? "Hide OBS window" : "OBS window";
        d.Refresh(s, health, active, visible, activeBridge != null ? !activeBridge.HasVideo : OnlyAudio.IsChecked == true);
        if (companion?.IsConnected == true && now >= nextCompanionSync)
        {
            nextCompanionSync = now + 900;
            companion.PushState(live, s.Recording != 0, d.Timer, s.ReplayMb, Presets.SelectedIndex, d.Notice);
        }
    }
    async Task ScanDevices()
    {
        if (scanning || session != null || closing) return;
        scanning = true;
        try
        {
            var list = await Adb.List(lifetime.Token);
            if (session != null || closing || Devices.IsDropDownOpen) return;
            var keep = Phone?.Serial;
            if (!list.SequenceEqual(Devices.Items.Cast<Device>()))
            {
                Devices.ItemsSource = list;
                Devices.SelectedItem = list.FirstOrDefault(x => x.Serial == keep) ?? list.FirstOrDefault(x => x.State == "device") ?? list.FirstOrDefault();
            }
            Devices.IsEnabled = list.Length > 0;
            DeviceChanged(this, null);
        }
        catch (Exception ex) { if (!closing) Note(ex.Message); }
        finally { nextScan = Environment.TickCount64 + 3000; scanning = false; }
    }
    async void Refresh(object sender, RoutedEventArgs e) => await ScanDevices();
    void DeviceChanged(object sender, SelectionChangedEventArgs? e)
    {
        if (!ready || session != null) return;
        var p = Phone;
        NoDevice.Visibility = p == null ? Visibility.Visible : Visibility.Collapsed;
        d.Status = p == null ? "Waiting for phone" : p.State == "device" ? "Ready" : p.State;
        if (p != null && p.State != "device") d.Notice = p.Hint;
        else if (p != null && d.Notice.StartsWith("Connect a phone")) d.Notice = "Choose a quality preset, then start your session.";
        d.Hint = p?.Model.ToLowerInvariant() switch
        {
            string m when m.Contains("xiaomi") || m.Contains("redmi") || m.Contains("poco") => "On HyperOS, PC control may also need USB debugging (Security settings).",
            string m when m.Contains("samsung") || m.StartsWith("sm-") => "Check Samsung USB drivers and Auto Blocker restrictions if authorization fails.",
            string m when m.Contains("vivo") || m.Contains("iqoo") || m.Contains("oppo") || m.Contains("realme") => "Check the phone’s additional USB authorization prompts and system security settings.",
            _ => ""
        };
        d.Update();
    }
    void SetVisible(bool show) { visible = show; engine.Show(show); ObsLabel.Text = show ? "Hide OBS window" : "OBS window"; }
    void ToggleObs(object sender, RoutedEventArgs e) => SetVisible(!visible);
    async void Start(object sender, RoutedEventArgs e)
    {
        if (session != null) { session.Cancel(); StartButton.IsEnabled = false; return; }
        if (Phone is not { State: "device" } phone) return;
        var p = new Profile(phone.Serial, Quality.SelectedIndex, Codec.SelectedIndex, Route.SelectedIndex, OnlyAudio.IsChecked == true, Camera.IsChecked == true, Control.IsChecked == true, PowerOff.IsChecked == true);
        if (p.OnlySound && (p.Camera || p.Control || p.ScreenOff || !p.Sound)) { Note("For audio only, select a sound route and turn off camera, PC control and screen off."); return; }
        if (p.Camera && (p.Control || p.ScreenOff)) { Note("Camera mode requires PC control and screen off to be unchecked."); return; }
        if (p.Control && MessageBox.Show(this, "Mouse control sends taps to the phone. Some games prohibit this and may penalize your account. Enable only where permitted?", "Enable PC control?", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
        session = new();
        SetVisible(!p.OnlySound);
        void Lock(bool busy)
        {
            foreach (var item in new UIElement[] { Devices, Quality, Codec, Screen, OnlyAudio, Camera, PowerOff, Control, Route, Switch }) item.IsEnabled = !busy;
            StartGlyph.Data = Geometry.Parse(busy ? "M5 5H19V19H5Z" : "M6 3L21 12L6 21Z");
            StartButton.SetResourceReference(StyleProperty, busy ? "EndSession" : "Primary");
            StartLabel.Text = busy ? "End session" : "Start session";
        }
        Lock(true); profileKey = "";
        try { stream = supervisor.Run(p, session.Token); await stream; }
        catch (OperationCanceledException) { }
        catch (Exception ex) { Note(ex.Message); }
        finally
        {
            engine.StopRecord(); recording.Reset(); session.Dispose(); session = null;
            engine.Apply(Filter.Presets[0], 0, 1, false, 0, 0); Apply();
            SetVisible(false); Lock(false); DeviceChanged(this, null);
            d.ProfileName = "Start a session to load and save your test results."; profileKey = "";
            foreach (var box in Tests) box.IsChecked = false;
            if (!closing) { Tick(); _ = ScanDevices(); }
        }
    }
    void Apply()
    {
        if (!ready || applying) return;
        var f = new Filter((float)Vibrance.Value / 100, (float)Shadows.Value / 100, (float)Sharpen.Value / 100, (float)Contrast.Value / 100, (float)Brightness.Value / 100, (float)Gamma.Value / 100, (float)Warmth.Value / 100);
        engine.Apply(f, CanvasMode.SelectedIndex, Gain.Value / 100, Mute.IsChecked == true, (int)Sync.Value, new[] { 0, 30, 60, 120 }[Duration.SelectedIndex]);
    }
    void Adjust(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (!ready || applying) return;
        if (sender != Gain && sender != Sync) Presets.SelectedIndex = 5;
        Apply();
    }
    void ModeChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!ready) return;
        if (sender == Route && Route.SelectedIndex == 3) Note("Bluetooth guide uses PC monitoring. Pair your headset with Windows and choose it as the default output before starting.");
        if (sender == Route && Route.SelectedIndex == 2) Note("Squad mode duplicates playback. Keep your game mic on the phone and verify in Setup.");
        Apply();
    }
    void Reset(object sender, RoutedEventArgs e) { Presets.SelectedIndex = 0; SetFilter(0); }
    void Preset(object sender, SelectionChangedEventArgs e) { if (ready && Presets.SelectedIndex is >= 0 and < 5) SetFilter(Presets.SelectedIndex); }
    void SetFilter(int index)
    {
        applying = true; var f = Filter.Presets[index];
        Vibrance.Value = f.Vibrance * 100; Shadows.Value = f.Lift * 100; Sharpen.Value = f.Sharp * 100; Contrast.Value = f.Contrast * 100; Brightness.Value = f.Brightness * 100; Gamma.Value = f.Gamma * 100; Warmth.Value = f.Warmth * 100;
        applying = false; Apply();
    }

    bool CanWrite()
    {
        try { if (Clips.Space()) return true; Note("Free at least 512 MB on the Videos drive."); }
        catch (Exception ex) { Note(ex.Message); }
        return false;
    }
    void Record(object sender, RoutedEventArgs e)
    {
        if (!ready || !RecordButton.IsEnabled) return;
        if (engine.Stats.Recording != 0)
        {
            engine.StopRecord(); recording.Reset(); Note("Recording stopped. Check Clips for completed segments."); ReloadClips();
        }
        else if (CanWrite() && engine.Record(Clips.FileName("Session")))
        {
            recording.Restart(); Note("Recording armed. Each video segment starts on the next keyframe.");
        }
        Tick();
    }
    async void Replay(object sender, RoutedEventArgs e)
    {
        if (!ready || !ReplayButton.IsEnabled || !CanWrite()) return;
        ReplayButton.IsEnabled = false;
        var path = Clips.FileName("Replay");
        try
        {
            var save = Task.Run(() => engine.Replay(path)); replay = save;
            Note(await save ? "Replay saved to Clips." : "No complete replay yet. Wait for a keyframe and check storage.");
            ReloadClips();
        }
        catch (Exception ex) { Note(ex.Message); }
    }
    void Shot(object sender, RoutedEventArgs e)
    {
        if (!ready || !ShotButton.IsEnabled || !CanWrite()) return;
        Note(engine.Screenshot(Clips.FileName("Frame", "png"), Filtered.IsChecked == true) ? "Screenshot requested. Check Clips after the next frame." : "Waiting for video.");
    }
    void Navigate(object sender, RoutedEventArgs e) => ShowPage(int.Parse((string)((Button)sender).Tag));
    void ShowPage(int index)
    {
        var pages = new UIElement[] { StudioPage, ClipsPage, SetupPage }; var nav = new[] { Nav0, Nav1, Nav2 };
        Drawer.Visibility = Visibility.Collapsed;
        PageTitle.Text = new[] { "Studio", "Clips & recordings", "Setup" }[index];
        for (int i = 0; i < pages.Length; i++)
        {
            pages[i].Visibility = i == index ? Visibility.Visible : Visibility.Collapsed;
            nav[i].SetResourceReference(StyleProperty, i == index ? "SelectedNav" : "Nav");
        }
        Scroll.ScrollToHome(); if (index == 1) ReloadClips();
    }
    void Reload(object sender, RoutedEventArgs e) => ReloadClips();
    void ReloadClips()
    {
        try
        {
            var prev = Library.SelectedItem as Clip;
            var items = Directory.Exists(Clips.Folder) ? Directory.EnumerateFiles(Clips.Folder).Where(p => Path.GetExtension(p).ToLowerInvariant() is ".mkv" or ".mp4" or ".png").Where(p => !p.EndsWith(".partial.mp4")).OrderByDescending(File.GetCreationTime).Select(p => new Clip(p)).ToArray() : [];
            Library.ItemsSource = items;
            Library.SelectedItem = items.FirstOrDefault(c => c == prev) ?? items.FirstOrDefault();
            Empty.Visibility = items.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            d.Storage = $"{items.Length} captures    ·    {new DriveInfo(Path.GetPathRoot(Clips.Folder)!).AvailableFreeSpace / 1073741824.0:F1} GB free";
            ClipChanged(this, null); d.Update();
        }
        catch (Exception ex) { Note(ex.Message); }
    }
    void ClipChanged(object sender, SelectionChangedEventArgs? e)
    {
        var c = Library.SelectedItem as Clip; Reveal.IsEnabled = c != null;
        var ext = Path.GetExtension(c?.Path)?.ToLowerInvariant();
        Vertical.IsEnabled = (ext is ".mkv" or ".mp4") && export?.IsCompleted != false;
        Remux.IsEnabled = Vertical.IsEnabled && ext == ".mkv";
    }
    void OpenFolder(object sender, RoutedEventArgs e)
    {
        try { Clips.Show(sender == Reveal ? (Library.SelectedItem as Clip)?.Path : null); } catch (Exception ex) { Note(ex.Message); }
    }
    async void Export(object sender, RoutedEventArgs e)
    {
        if (Library.SelectedItem is not Clip c || export?.IsCompleted == false) return;
        bool vertical = sender == Vertical;
        int start = 0, length = 0;
        if (vertical && (!int.TryParse(FromSec.Text, out start) || start < 0 || !int.TryParse(LengthSec.Text, out length) || length < 0)) { Note("Use whole seconds of zero or more."); return; }
        try
        {
            using (var read = File.Open(c.Path, FileMode.Open, FileAccess.Read, FileShare.Read)) { }
            d.Job = "Exporting " + c.Name + " …"; d.Update();
            var job = Clips.Export(c.Path, vertical, start, length, Blur.IsChecked == true, Color.IsChecked == true, lifetime.Token);
            export = job; ClipChanged(this, null);
            d.Job = "Saved " + Path.GetFileName(await job);
        }
        catch (Exception ex) { d.Job = ex.Message; }
        finally { LogMessage(d.Job); ReloadClips(); }
    }
    void PickEndpoint(object sender, SelectionChangedEventArgs e) { if (Endpoints.SelectedItem is string endpoint) Address.Text = endpoint; }
    async void Wireless(object sender, RoutedEventArgs e)
    {
        if (sender == Switch)
        {
            if (Phone is not { State: "device" } || session != null) { Note("Select an authorized USB device and end the session first."); return; }
            if (MessageBox.Show(this, "Enable ADB on TCP port 5555? Use only on a trusted private network. Restart the phone or run adb usb to return to USB.", "USB to Wi-Fi", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
        }
        Scan.IsEnabled = PairButton.IsEnabled = Switch.IsEnabled = Join.IsEnabled = false;
        d.WirelessResult = "Working…"; d.Update();
        try
        {
            var ct = lifetime.Token;
            if (sender == Scan)
            {
                var endpoints = await Adb.Wireless(ct); Endpoints.ItemsSource = endpoints;
                Endpoints.Visibility = endpoints.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
                d.WirelessResult = endpoints.Length == 0 ? "No devices discovered. Enter the address manually." : "Choose a device address, then connect.";
            }
            else if (sender == Switch) d.WirelessResult = await Adb.Switch(Phone!.Serial, ct);
            else if (sender == PairButton && Pin.Text.Length != 6) d.WirelessResult = "Enter your six-digit code.";
            else d.WirelessResult = await Adb.Connect(Address.Text.Trim(), sender == PairButton ? Pin.Text : "", ct);
            await ScanDevices();
        }
        catch (Exception ex) { d.WirelessResult = ex.Message; }
        finally { Pin.Clear(); LogMessage(d.WirelessResult); Scan.IsEnabled = PairButton.IsEnabled = Join.IsEnabled = true; Switch.IsEnabled = session == null; d.Update(); }
    }
    void SaveChecks(object sender, RoutedEventArgs e)
    {
        if (profileKey == "") return;
        try { profiles.Save(profileKey, Tests.Select(t => t.IsChecked == true).ToArray()); Note("Audio test saved for this model, Android build and route."); }
        catch (Exception ex) { Note(ex.Message); }
    }
    static bool ValidKeys(string s) => s.Length == 3 && s.All(c => c is >= 'A' and <= 'Z') && s.Distinct().Count() == 3;
    void SetKeys(string s)
    {
        keys = s; KeyR.Text = s[0].ToString(); KeyS.Text = s[1].ToString(); KeyP.Text = s[2].ToString();
        Shortcut0.Text = s[0].ToString();
        Shortcut1.Text = s[1].ToString();
        Shortcut2.Text = s[2].ToString();
    }
    void HandleCompanionAction(string cmd, int value)
    {
        if (!ready) return;
        switch (cmd)
        {
            case "record": Record(this, new()); break;
            case "replay": Replay(this, new()); break;
            case "screenshot": Shot(this, new()); break;
            case "obs": ToggleObs(this, new()); break;
            case "filter":
                if (value is >= 0 and < 5) { Presets.SelectedIndex = value; SetFilter(value); }
                break;
        }
    }

    async void StartCompanionStream(CompanionStreamBridge bridge)
    {
        if (session != null)
        {
            companion?.RemoveBridge(bridge.SessionId);
            Note("End the current session before starting a Companion Wi-Fi stream.");
            return;
        }
        activeBridge = bridge;
        session = new();
        SetVisible(bridge.HasVideo);
        void Lock(bool busy)
        {
            foreach (var item in new UIElement[] { Devices, Quality, Codec, Screen, OnlyAudio, Camera, PowerOff, Control, Route, Switch }) item.IsEnabled = !busy;
            StartGlyph.Data = Geometry.Parse(busy ? "M5 5H19V19H5Z" : "M6 3L21 12L6 21Z");
            StartButton.SetResourceReference(StyleProperty, busy ? "EndSession" : "Primary");
            StartLabel.Text = busy ? "End session" : "Start session";
        }
        Lock(true);
        d.Status = "Connecting · Companion";
        Note($"Companion Wi-Fi stream starting from {bridge.Model}…");
        try
        {
            var profile = new Profile("companion", 1, 0, bridge.HasAudio ? 0 : 4, !bridge.HasVideo, false, false, false);
            var bridgeTask = bridge.RunAsync(session.Token);
            engine.Start(bridge.LocalPort, profile);
            var ct = session.Token;
            stream = Task.Run(async () =>
            {
                bool live = false;
                while (!ct.IsCancellationRequested && !bridgeTask.IsCompleted)
                {
                    await Task.Delay(150, ct);
                    var st = engine.Stats.State;
                    if (st == 2 && !live)
                    {
                        live = true;
                        _ = Dispatcher.BeginInvoke(() =>
                        {
                            d.Status = "Live · Companion";
                            Note($"Companion Wi-Fi live from {bridge.Model}.");
                        });
                    }
                    if (st < 0) break;
                }
            }, ct);
            await stream;
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) { Note(ex.Message); }
        finally
        {
            companion?.RequestStopStream();
            engine.StopRecord(); recording.Reset();
            await Task.Run(engine.Stop);
            companion?.RemoveBridge(bridge.SessionId);
            activeBridge = null;
            session?.Dispose(); session = null;
            engine.Apply(Filter.Presets[0], 0, 1, false, 0, 0); Apply();
            SetVisible(false); Lock(false); DeviceChanged(this, null);
            if (!closing) { Tick(); _ = ScanDevices(); }
        }
    }

    void NewCompanionCode(object sender, RoutedEventArgs e)
    {
        if (companion == null) return;
        d.CompanionCode = companion.RegenerateCode();
        d.CompanionEndpoint = companion.EndpointDisplay;
        Note("Generated a new 6-digit Companion pairing code.");
        d.Update();
    }

    async void InstallCompanionApk(object sender, RoutedEventArgs e)
    {
        if (Phone is not { State: "device" } phone)
        {
            Note("Connect and select an authorized Android phone in Studio first.");
            return;
        }
        if (!File.Exists(CompanionService.ApkPath))
        {
            Note("FlylinkCompanion.apk not found in tools folder. Rebuild with packaging/build.ps1.");
            return;
        }
        InstallApkButton.IsEnabled = false;
        d.CompanionStatus = $"Installing FlylinkCompanion.apk on {phone.Model}…";
        d.Update();
        try
        {
            await Exec.Run(Adb.Exe, ["-s", phone.Serial, "install", "-r", CompanionService.ApkPath], lifetime.Token, 60000);
            d.CompanionStatus = $"Installed Flylink Companion on {phone.Model}. Open it on your phone!";
            Note(d.CompanionStatus);
        }
        catch (Exception ex)
        {
            d.CompanionStatus = "Install failed: " + ex.Message;
            Note(d.CompanionStatus);
        }
        finally
        {
            InstallApkButton.IsEnabled = true;
            d.Update();
        }
    }

    void ApplyKeys(object sender, RoutedEventArgs e)
    {
        var candidate = (KeyR.Text + KeyS.Text + KeyP.Text).ToUpperInvariant();
        if (!ValidKeys(candidate)) { Note("Use three different letters from A to Z."); return; }
        if (hotkeys?.Register(candidate) != true) { hotkeys?.Register(keys); Note("One or more shortcuts are taken. Try different letters."); return; }
        SetKeys(candidate);
        try { File.WriteAllText(Path.Combine(Local, "keys.txt"), keys); Note("Global shortcuts saved."); }
        catch (Exception ex) { Note(ex.Message); }
    }
}
