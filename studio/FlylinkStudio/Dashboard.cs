using System;
using System.ComponentModel;
namespace FlylinkStudio;

internal sealed class Dashboard : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    public void Update() => PropertyChanged?.Invoke(this, new(null));
    public bool Light { get; set; }
    public string Notice { get; set; } = "Connect a phone over USB, or open Setup for wireless pairing.";
    public string ProfileName { get; set; } = "Start a session to load and save your test results.";
    public string Status { get; set; } = "Waiting for phone";
    public string StatusColor { get; set; } = "#9CA3AF";
    public string Sound { get; set; } = "";
    public string Buffer { get; set; } = "";
    public string Output { get; set; } = "";
    public string Capture { get; set; } = "";
    public string Decode { get; set; } = "";
    public string Render { get; set; } = "";
    public string Bitrate { get; set; } = "";
    public string Queue { get; set; } = "";
    public string Battery { get; set; } = "";
    public string Temp { get; set; } = "";
    public string Heat { get; set; } = "#F4F4F5";
    public string Thermal { get; set; } = "";
    public string Timer { get; set; } = "00:00:00";
    public string Storage { get; set; } = "";
    public string Job { get; set; } = "";
    public string Hint { get; set; } = "";
    public string WirelessResult { get; set; } = "";
    public string CompanionEndpoint { get; set; } = "";
    public string CompanionCode { get; set; } = "";
    public string CompanionStatus { get; set; } = "Waiting for Companion app on Wi-Fi.";
    public void Refresh(Stats s, Health? h, bool running, bool visible, bool audioOnly)
    {
        var live = s.State == 2;
        StatusColor = live ? "#10B981" : running ? "#F59E0B" : "#9CA3AF";
        string Fps(int n) => live && !audioOnly ? $"{n} fps" : "—";
        Capture = Fps(s.Capture); Decode = Fps(s.Decode); Render = Fps(s.Render);
        Bitrate = live ? $"{s.Kbps / 1000.0:F1} Mb/s" : "—";
        Queue = live && !audioOnly ? $"{s.Delay} ms" : "—";
        Output = live && !audioOnly ? $"{s.Width} × {s.Height}   /   {(s.Hardware == 1 ? "D3D11VA" : "Software")}   /   {(visible ? "OBS ready" : "Window hidden")}" : audioOnly ? "Audio only" : visible ? "OBS window open" : "Waiting for video";
        Buffer = $"{s.ReplayMb} MB buffered    ·    MKV passthrough";
        Sound = !live ? "Monitor idle" : s.Error == 3 ? "Check Windows output" : s.Error == 2 ? "Audio unavailable" : s.Audio == 0 ? "Video only" : s.Silence > 5000 ? $"Silent for {s.Silence / 1000}s · Check route" : "48 kHz stereo";
        Battery = h?.Level != null ? $"{h.Level}%{(h.Charging ? " +" : "")}" : "—";
        Temp = h?.Temperature != null ? $"{h.Temperature:F1} °C" : "—";
        Heat = h?.Temperature > 43 ? "#EF5350" : h?.Temperature > 40 ? "#F59E0B" : Light ? "#19191D" : "#F4F4F5";
        Thermal = h?.Thermal switch { 0 => "Normal", 1 => "Light", 2 => "Moderate", 3 => "Severe", 4 => "Critical", 5 => "Emergency", 6 => "Shutdown", _ => "—" };
        Update();
    }
}
