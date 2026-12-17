using System;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Linq;
using System.Text.RegularExpressions;
namespace FlylinkStudio;

internal sealed class ThermalGuard
{
    readonly int requested;
    public ThermalGuard(int quality) { Current = requested = quality; }
    int hot, cool;
    public int Current { get; private set; }
    public bool Sample(bool enabled, double? battery)
    {
        hot = enabled && battery > 43 ? hot + 1 : 0;
        cool = enabled && battery < 40 ? cool + 1 : 0;
        int next = !enabled || cool >= 15 ? requested : hot >= 3 ? Math.Min(requested, 1) : Current;
        if (next == Current) return false;
        Current = next;
        return true;
    }
}

internal sealed class SessionSupervisor(Engine engine, Action<string> report, Action<Health?> health)
{
    public static string OwnerId(string serial) => (BitConverter.ToUInt32(SHA256.HashData(Encoding.UTF8.GetBytes(Environment.MachineName + "|" + Environment.UserName + "|" + serial))) & 0x7fffffff).ToString("x8");
    public static int[] OwnedPids(string lines, string id) => lines.Split('\n').Select(s => Regex.Match(s, @"^\s*(\d+)\s+(?:\S*/)?(?:app_process(?:32|64)?\s+/\s+)?com\.genymobile\.scrcpy\.Server 5\.0\.1 scid=" + Regex.Escape(id) + @"(?:\s|$)"))
    .Where(m => m.Success && int.TryParse(m.Groups[1].Value, out _)).Select(m => int.Parse(m.Groups[1].Value)).Where(v => v > 1).ToArray();
    public static int RetryMs(int failures) => Math.Min(2500, 500 * failures);
    public string Build { get; private set; } = "";
    public bool ThermalGuard { get; set; }
    public int Quality { get; private set; }
    async Task Clean(string serial, string id, CancellationToken ct)
    {
        var list = await Adb.For(serial, ct, "shell", "ps", "-A", "-o", "PID,ARGS");
        foreach (var pid in OwnedPids(list, id)) await Adb.For(serial, ct, "shell", "kill", "-TERM", pid.ToString());
    }
    public async Task Run(Profile initial, CancellationToken ct)
    {
        var serial = initial.Serial; var owner = OwnerId(serial);
        var path = "/data/local/tmp/flylink-" + owner + ".jar";
        int failures = 0; Quality = initial.Quality;
        var guard = new ThermalGuard(initial.Quality);
        while (!ct.IsCancellationRequested)
        {
            int port = 0; Process? proc = null;
            try
            {
                report(failures == 0 ? "Preparing device" : "Reconnecting");
                var state = (await Adb.List(ct)).FirstOrDefault(d => d.Serial == serial);
                if (state?.State != "device")
                {
                    if (Adb.Endpoint(serial) && failures % 3 == 1) await Adb.Connect(serial, "", ct);
                    throw new Exception(state?.Hint ?? "Waiting for the same phone…");
                }
                int sdk = int.Parse(await Adb.For(serial, ct, "shell", "getprop", "ro.build.version.sdk"));
                if (sdk < 30) { report("Requires Android 11 or newer."); return; }
                Build = await Adb.For(serial, ct, "shell", "getprop", "ro.build.fingerprint");
                var o = initial with { Quality = Quality };
                string options;
                try { options = o.Options(sdk); } catch (Exception e) { report(e.Message); return; }
                await Clean(serial, owner, ct);
                await Adb.For(serial, ct, "push", Adb.Server, path);
                port = int.Parse(await Adb.For(serial, ct, "forward", "tcp:0", "localabstract:scrcpy_" + owner));
                var command = $"CLASSPATH={path} app_process / com.genymobile.scrcpy.Server 5.0.1 scid={owner} tunnel_forward=true {options}";
                proc = new Process { StartInfo = Exec.Info(Adb.Exe, ["-s", serial, "shell", command]) };
                string diagnostic = "";
                void Log(object sender, DataReceivedEventArgs e) { if (e.Data?.Contains("ERROR") == true) diagnostic = e.Data; }
                proc.OutputDataReceived += Log; proc.ErrorDataReceived += Log; proc.Start(); proc.BeginOutputReadLine(); proc.BeginErrorReadLine();
                engine.Start(port, o);
                bool up = false; long next = 0;
                Task<Health>? request = null;
                while (!proc.HasExited)
                {
                    await Task.Delay(150, ct);
                    var stats = engine.Stats;
                    if (stats.State < 0) break;
                    if (stats.State == 2 && !up) { up = true; failures = 0; report("Live"); if (o.ScreenOff && o.HasControl) engine.Power(false); }
                    if (up && request == null && Environment.TickCount64 >= next) { request = Health.Get(serial, ct); next = Environment.TickCount64 + 2000; }
                    if (request != null && request.IsCompleted)
                    {
                        try
                        {
                            var current = await request; health(current);
                            if (guard.Sample(ThermalGuard, current.Temperature))
                            {
                                Quality = guard.Current; report(Quality == initial.Quality ? "Restoring quality" : "Battery warm · switching to 720p60"); break;
                            }
                        }
                        catch { health(null); }
                        request = null;
                    }
                }
                if (!ct.IsCancellationRequested) report(diagnostic.Length == 0 ? "Signal lost · reconnecting" : diagnostic);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { break; }
            catch (Exception e) { report(e.Message); }
            finally
            {
                if (initial.ScreenOff) engine.Power(true);
                await Task.Run(engine.Stop);
                if (proc != null)
                {
                    try { if (!proc.HasExited) proc.Kill(); } catch { }
                    proc.Dispose();
                }
                if (port != 0)
                {
                    using var clean = new CancellationTokenSource(1800);
                    try
                    {
                        await Adb.For(serial, clean.Token, "forward", "--remove", "tcp:" + port);
                        await Clean(serial, owner, clean.Token);
                        await Adb.For(serial, clean.Token, "shell", "rm", "-f", path);
                    }
                    catch { }
                }
                health(null);
            }
            failures++;
            if (!ct.IsCancellationRequested) await Task.Delay(RetryMs(failures), ct);
        }
    }
}
