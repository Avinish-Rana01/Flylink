using FlylinkStudio;
using System.Diagnostics;
using System.Text.RegularExpressions;

if (args.Length != 1 || !Regex.IsMatch(args[0], @"^emulator-\d+$")) throw new ArgumentException("Supply a disposable local emulator serial.");
var id = args[0];
var dir = Path.Combine(Environment.CurrentDirectory, "out", "emulator", DateTime.Now.ToString("yyyyMMdd-HHmmss"));
Directory.CreateDirectory(dir);
Console.WriteLine(dir);
using var engine = new Engine();
void Check(bool ok, string what) { if (!ok) throw new Exception(what); }
Check(engine.Open(), "D3D11 initialization");
engine.Apply(Filter.Presets[1], 0, 1, false, 0, 30);
using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(100));
var ct = timeout.Token;
Check(await Adb.For(id, ct, "shell", "getprop", "ro.kernel.qemu") == "1", "Use an emulator");
int starts = 0;
Health? latest = null;
var supervisor = new SessionSupervisor(engine, s => { Console.WriteLine(s); if (s == "Live") Interlocked.Increment(ref starts); }, h => { if (h != null) latest = h; });
var profile = new Profile(id, 0, 0, 0, false, false, false, false);
async Task Run(bool audioOnly)
{
    using var session = CancellationTokenSource.CreateLinkedTokenSource(ct);
    int before = starts;
    var task = supervisor.Run(profile with { OnlySound = audioOnly }, session.Token);
    try
    {
        while (starts == before && !task.IsCompleted) await Task.Delay(100, ct);
        Check(starts > before, "Did not connect");
        if (audioOnly)
        {
            await Task.Delay(1300, ct);
            Check(engine.Stats.Width == 0 && engine.Stats.Audio == 1 && engine.Stats.Kbps > 0, "Missing audio stream");
            Check(engine.Replay(Path.Combine(dir, "sound.mkv")), "Audio replay");
            return;
        }
        Check(engine.Record(Path.Combine(dir, "match.mkv")), "Start recording");
        await Task.Delay(2200, ct);
        Check(engine.Screenshot(Path.Combine(dir, "screen.png"), true), "Capture PNG");
        await Task.Delay(1500, ct);
        var stats = engine.Stats;
        Console.WriteLine($"Display {stats.Width}x{stats.Height} GPU={stats.Hardware} Render={stats.Render} Audio={stats.Audio} Error={stats.Error} {latest}");
        Check(stats.Audio == 1 && stats.Width > 0 && File.Exists(Path.Combine(dir, "screen.png")), "Missing tracks or screenshot");
        var owned = SessionSupervisor.OwnedPids(await Adb.For(id, ct, "shell", "ps", "-A", "-o", "PID,ARGS"), SessionSupervisor.OwnerId(id));
        Check(owned.Length == 1, "Expected one Flylink server");
        var watch = Stopwatch.StartNew();
        await Adb.For(id, ct, "shell", "kill", "-TERM", owned.Single().ToString());
        while (starts < before + 2) await Task.Delay(100, ct);
        Console.WriteLine($"Server restart to live: {watch.ElapsedMilliseconds} ms");
        await Task.Delay(2000, ct);
        Check(engine.Replay(Path.Combine(dir, "replay.mkv")), "Save replay after restart");
        engine.StopRecord();
    }
    finally { session.Cancel(); try { await task; } catch (OperationCanceledException) { } }
}
await Run(false);
engine.Apply(Filter.Presets[0], 0, 1, false, 0, 0);
engine.Apply(Filter.Presets[0], 0, 1, false, 0, 30);
await Run(true);
var orphan = SessionSupervisor.OwnedPids(await Adb.For(id, ct, "shell", "ps", "-A", "-o", "PID,ARGS"), SessionSupervisor.OwnerId(id));
Check(orphan.Length == 0, "Orphaned server");
var source = Path.Combine(dir, "replay.mkv");
foreach (var vertical in new[] { false, true })
{
    var file = Path.Combine(dir, vertical ? "short.mp4" : "remux.mp4");
    await Exec.Run(Path.Combine(AppContext.BaseDirectory, "tools", "ffmpeg.exe"), Clips.Command(source, file, vertical, 0, vertical ? 1 : 0, true, true, "libx264"), ct, 18000);
}
foreach (var file in Directory.GetFiles(dir).Where(f => f.EndsWith(".mp4") || f.EndsWith(".mkv")))
{
    Console.WriteLine(Path.GetFileName(file) + " " + await Exec.Run(Path.Combine(AppContext.BaseDirectory, "tools", "ffprobe.exe"), ["-v", "error", "-show_entries", "stream=codec_name,width,height", "-of", "csv", file], ct));
}
