using System;
using System.IO;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Text.Json;
using System.Globalization;
using System.Linq;
namespace FlylinkStudio;

public record Clip(string Path)
{
    public string Name => System.IO.Path.GetFileName(Path);
    public string Description => $"{File.GetCreationTime(Path):ddd dd MMM · HH:mm}      {new FileInfo(Path).Length / 1048576.0:F1} MB";
}
public static class Clips
{
    public static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "Flylink Studio");
    public static string FileName(string category, string extension = "mkv") => Path.Combine(Folder, $"{category} {DateTime.Now:yyyy-MM-dd HH-mm-ss-fff}.{extension}");
    public static bool Space() => new DriveInfo(Path.GetPathRoot(Folder)!).AvailableFreeSpace > 512L * 1024 * 1024;
    public static void Show(string? file = null)
    {
        var psi = new ProcessStartInfo("explorer.exe") { UseShellExecute = false };
        psi.Arguments = file == null ? $"\"{Folder}\"" : $"/select,\"{file}\""; Process.Start(psi);
    }
    public static string[] Command(string source, string target, bool vertical, int start, int length, bool blur, bool color, string encoder)
    {
        List<string> args = ["-nostdin", "-v", "error", "-n"];
        if (start > 0) args.AddRange(["-ss", start.ToString(CultureInfo.InvariantCulture)]);
        args.AddRange(["-i", source]);
        if (length > 0) args.AddRange(["-t", length.ToString(CultureInfo.InvariantCulture)]);
        if (vertical)
        {
            var filters = blur ? "split=2[b][f];[b]scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920,gblur=sigma=32[bg];[f]scale=1080:1920:force_original_aspect_ratio=decrease[fg];[bg][fg]overlay=(W-w)/2:(H-h)/2" : "scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920";
            filters += ",setsar=1" + (color ? ",eq=saturation=1.25:contrast=1.06" : "");
            args.AddRange(["-vf", filters, "-c:v", encoder, "-pix_fmt", "yuv420p", "-b:v", "10M", "-c:a", "aac"]);
            if (encoder == "libx264") args.AddRange(["-preset", "veryfast"]);
        }
        else args.AddRange(["-c", "copy"]);
        args.AddRange(["-movflags", "+faststart", target]); return args.ToArray();
    }
    public static async Task<string> Export(string source, bool vertical, int start, int length, bool blur, bool color, CancellationToken token)
    {
        if (!File.Exists(source) || !Space()) throw new IOException("Check the selected clip and available disk space.");
        var exe = Path.Combine(AppContext.BaseDirectory, "tools", "ffmpeg.exe");
        string[] encoders = vertical ? ["h264_nvenc", "h264_qsv", "h264_amf", "libx264"] : ["copy"];
        foreach (var codec in encoders)
        {
            string target = FileName(vertical ? "Short" : "Remux", "mp4");
            string partial = target + ".partial.mp4";
            try
            {
                await Exec.Run(exe, Command(source, partial, vertical, start, length, blur, color, codec), token, 3600000);
                File.Move(partial, target); return target;
            }
            catch (InvalidOperationException) when (codec != encoders.Last()) { }
            finally { if (File.Exists(partial)) File.Delete(partial); }
        }
        throw new IOException("Unable to export.");
    }
}
public class AudioProfileStore(string file)
{
    Dictionary<string, bool[]> profiles = Read(file);
    static Dictionary<string, bool[]> Read(string path)
    {
        try { return JsonSerializer.Deserialize<Dictionary<string, bool[]>>(File.ReadAllText(path)) ?? []; } catch { return []; }
    }
    public bool[] Load(string key) => profiles.TryGetValue(key, out var v) && v.Length == 4 ? v : [false, false, false, false];
    public void Save(string key, bool[] steps)
    {
        profiles[key] = steps; Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        File.WriteAllText(file + ".new", JsonSerializer.Serialize(profiles)); File.Move(file + ".new", file, true);
    }
}
