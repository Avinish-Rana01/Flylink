using System;
using System.Diagnostics;
using System.Collections.Generic;
using System.Linq;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Text.RegularExpressions;
using System.Net;

namespace FlylinkStudio;

public record Device(string Serial, string State, string Model)
{
    public override string ToString() => $"{Model}    ·    {(Serial.Contains(':') || Serial.Contains("._adb") ? "Wi-Fi" : "USB")}    ·    {State}";
    public string Hint => State switch
    {
        "unauthorized" => "Unlock the phone and tap Allow USB debugging. Reconnect if the dialog is missing.",
        "offline" => "Reconnect the cable or refresh Wireless debugging on your phone.",
        _ => "Select a connected phone."
    };
}
public record Profile(string Serial, int Quality, int Codec, int Audio, bool OnlySound, bool Camera, bool Control, bool ScreenOff)
{
    public bool Sound => Audio != 4;
    public bool Dual => Audio is 1 or 2;
    public bool HasControl => (Control || ScreenOff) && !OnlySound && !Camera;
    public static readonly (int Size, int FPS, int Mbps)[] QualityModes = [(1280, 30, 4), (1280, 60, 8), (1600, 60, 12), (1920, 60, 16), (1920, 90, 22), (1920, 120, 28)];
    public string Options(int sdk)
    {
        if (!Sound && OnlySound) throw new InvalidOperationException("Select an audio route for audio only.");
        if (Dual && sdk < 33) throw new InvalidOperationException("Dual playback requires Android 13 or later. Choose PC monitoring.");
        if (Camera && sdk < 31) throw new InvalidOperationException("Camera capture requires Android 12 or later.");
        var q = QualityModes[Quality];
        string codec = new[] { "h264", "h265", "av1" }[Codec];
        var audio = Dual ? "playback" : "output";
        string repeat = OnlySound ? "" : " video_codec_options=repeat-previous-frame-after:long=500000,i-frame-interval=1";
        return $"video={(OnlySound ? "false" : "true")} audio={(Sound ? "true" : "false")} video_codec={codec} max_size={q.Size} max_fps={q.FPS} video_bit_rate={q.Mbps * 1000000}{repeat} audio_codec=opus audio_source={audio} audio_dup={(Dual ? "true" : "false")} control={(HasControl ? "true" : "false")} clipboard_autosync=false video_source={(Camera ? "camera" : "display")}";
    }
}
public static class Exec
{
    public static ProcessStartInfo Info(string exe, IEnumerable<string> args)
    {
        var psi = new ProcessStartInfo(exe) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
        psi.Environment["PATH"] = AppContext.BaseDirectory + ";" + Environment.GetEnvironmentVariable("PATH");
        psi.WorkingDirectory = AppContext.BaseDirectory;
        foreach (var arg in args) psi.ArgumentList.Add(arg); return psi;
    }
    public static async Task<string> Run(string exe, IEnumerable<string> args, CancellationToken token, int timeout = 9000, string? input = null)
    {
        var psi = Info(exe, args); psi.RedirectStandardInput = input != null;
        using var proc = Process.Start(psi) ?? throw new Exception("Could not launch " + Path.GetFileName(exe));
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(token); cts.CancelAfter(timeout);
        var output = proc.StandardOutput.ReadToEndAsync(); var errors = proc.StandardError.ReadToEndAsync();
        try
        {
            if (input != null) { await proc.StandardInput.WriteLineAsync(input); proc.StandardInput.Close(); }
            await proc.WaitForExitAsync(cts.Token);
        }
        catch (OperationCanceledException)
        {
            try { proc.Kill(); } catch { }
            if (!token.IsCancellationRequested) throw new TimeoutException(Path.GetFileName(exe) + " timed out."); throw;
        }
        var message = (await output).Trim(); var error = (await errors).Trim();
        if (proc.ExitCode != 0) throw new InvalidOperationException((error.Length > 0 ? error : message).Split('\n').LastOrDefault() ?? "Command failed.");
        return message;
    }
}
public static class Adb
{
    static readonly string Tools = Path.Combine(AppContext.BaseDirectory, "tools");
    public static readonly string Exe = Path.Combine(Tools, "adb.exe");
    public static string Server => Path.Combine(Tools, "scrcpy-server");
    public static Task<string> Run(CancellationToken token, params string[] args) => Exec.Run(Exe, args, token);
    public static Task<string> For(string serial, CancellationToken token, params string[] args) => Run(token, ["-s", serial, .. args]);
    public static Device[] Parse(string raw) => Regex.Matches(raw, @"(?m)^(\S+)\s+(device|offline|unauthorized|recovery|bootloader)\b([^\r\n]*)")
    .Select(m =>
    {
        var model = Regex.Match(m.Groups[3].Value, @"model:(\S+)").Groups[1].Value;
        return new Device(m.Groups[1].Value, m.Groups[2].Value, model.Length > 0 ? model.Replace('_', ' ') : m.Groups[1].Value);
    }).ToArray();
    public static async Task<Device[]> List(CancellationToken ct) => Parse(await Run(ct, "devices", "-l"));
    public static bool Endpoint(string endpoint) => Regex.IsMatch(endpoint, @"^\d{1,3}(\.\d{1,3}){3}:\d{1,5}$") && IPEndPoint.TryParse(endpoint, out var ep) && ep.Port > 0;
    public static async Task<string[]> Wireless(CancellationToken ct)
    {
        var text = await Run(ct, "mdns", "services");
        return text.Split('\n').Where(s => s.Contains("_adb-tls-connect._tcp")).Select(s => s.Trim().Split().Last()).Where(Endpoint).Distinct().ToArray();
    }
    public static async Task<string> Connect(string endpoint, string pin, CancellationToken ct)
    {
        if (!Endpoint(endpoint)) throw new ArgumentException("Use the IP address and port shown in Wireless debugging.");
        if (pin.Length != 0)
        {
            if (!Regex.IsMatch(pin, @"^[0-9]{6}$")) throw new ArgumentException("Enter the six-digit pairing code.");
            return await Exec.Run(Exe, ["pair", endpoint], ct, 25000, pin);
        }
        return await Run(ct, "connect", endpoint);
    }
    public static async Task<string> Switch(string serial, CancellationToken ct)
    {
        var response = await For(serial, ct, "shell", "ip", "-4", "addr", "show", "wlan0");
        var ip = Regex.Match(response, @"inet (\d+\.\d+\.\d+\.\d+)/").Groups[1].Value;
        if (!Endpoint(ip + ":5555")) throw new Exception("Connect the phone to Wi-Fi first.");
        await For(serial, ct, "tcpip", "5555"); await Task.Delay(1600, ct);
        return await Connect(ip + ":5555", "", ct);
    }
}
public record Health(int? Level, double? Temperature, bool Charging, int? Thermal)
{
    public static Health Parse(string battery, string thermal)
    {
        int? Field(string text, string name) => int.TryParse(Regex.Match(text, name + @":\s*(-?\d+)", RegexOptions.IgnoreCase).Groups[1].Value, out var v) ? v : null;
        var level = Field(battery, @"\blevel"); var scale = Field(battery, "scale") ?? 100;
        return new(scale > 0 ? level * 100 / scale : null, Field(battery, "temperature") / 10.0, Field(battery, @"\bstatus") is 2 or 5, Field(thermal, @"Thermal Status"));
    }
    public static async Task<Health> Get(string serial, CancellationToken ct)
    {
        var b = await Adb.For(serial, ct, "shell", "dumpsys", "battery");
        var t = await Adb.For(serial, ct, "shell", "dumpsys", "thermalservice");
        return Parse(b, t);
    }
}
