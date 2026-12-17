using Xunit;
using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
namespace FlylinkStudio.Tests;

public class StudioTests
{
    [Fact]
    public void ThermalGuardUsesHysteresis()
    {
        var guard = new ThermalGuard(4);
        Assert.False(guard.Sample(true, 44)); Assert.False(guard.Sample(true, 44));
        Assert.True(guard.Sample(true, 44)); Assert.Equal(1, guard.Current);
        for (int i = 0; i < 14; i++) Assert.False(guard.Sample(true, 39));
        Assert.True(guard.Sample(true, 39)); Assert.Equal(4, guard.Current);
    }
    [Fact]
    public void DiscoveryHandlesDaemonBannersAndUntrustedDevices()
    {
        var devices = Adb.Parse("* daemon started successfully\nList of devices attached\r\nABC\tdevice product:a model:Pixel_8 transport_id:5\r\n192.168.0.2:1234 offline\nQ unauthorized usb:1\n");
        Assert.Equal(3, devices.Length); Assert.Equal("Pixel 8", devices[0].Model);
        Assert.Contains("Wi-Fi", devices[1].ToString()); Assert.Contains("Allow USB", devices[2].Hint);
        Assert.Empty(Adb.Parse("List of devices attached\n"));
    }
    [Theory]
    [InlineData("192.168.1.45:37587", true)]
    [InlineData("192.168.1.45:0", false)]
    [InlineData("192.168.1.45:65536", false)]
    [InlineData("256.168.1.45:55", false)]
    [InlineData("192.168.1.45:5555 -x", false)]
    public void WirelessAddress(string s, bool valid) => Assert.Equal(valid, Adb.Endpoint(s));
    [Fact]
    public void OptionsRespectPlatformAndPrivacy()
    {
        var p = new Profile("USB", 5, 1, 1, false, false, false, false);
        Assert.Throws<InvalidOperationException>(() => p.Options(32));
        var options = p.Options(33); Assert.Contains("control=false", options);
        Assert.Contains("audio_dup=true", options); Assert.Contains("video_codec=h265", options);
        Assert.Contains("max_fps=120", options);
        Assert.Contains("video_codec_options=repeat-previous-frame-after:long=500000,i-frame-interval=1", options);
        var audioOpts = (p with { OnlySound = true }).Options(34);
        Assert.Contains("video=false", audioOpts);
        Assert.DoesNotContain("video_codec_options=", audioOpts);
        Assert.Throws<InvalidOperationException>(() => (p with { OnlySound = true, Audio = 4 }).Options(34));
        Assert.Throws<InvalidOperationException>(() => (p with { Audio = 0, Camera = true }).Options(30));
    }
    [Fact]
    public void CleanupOnlyMatchesOurOwnServer()
    {
        var id = SessionSupervisor.OwnerId("phone");
        Assert.Equal(8, id.Length);
        Assert.NotEqual(id, SessionSupervisor.OwnerId("other"));
        string text = $"PID ARGS\n101 com.genymobile.scrcpy.Server 5.0.1 scid={id} audio=true\n102 app_process / com.genymobile.scrcpy.Server 5.0.1 scid={id}\n103 sh -c com.genymobile.scrcpy.Server 5.0.1 scid={id}\n104 com.genymobile.scrcpy.Server 5.0.1 scid={id}1\n105 com.genymobile.scrcpy.Server 5.0.1 scid=abc";
        Assert.Equal(new[] { 101, 102 }, SessionSupervisor.OwnedPids(text, id));
        Assert.Equal(500, SessionSupervisor.RetryMs(1)); Assert.Equal(2500, SessionSupervisor.RetryMs(100));
    }
    [Fact]
    public void MissingTelemetryIsUnknown()
    {
        var h = Health.Parse("  status: 2\n level: 79\n scale: 100\n temperature: 425", "Thermal Status: 2\n");
        Assert.Equal(new Health(79, 42.5, true, 2), h);
        Assert.Null(Health.Parse("", "").Temperature); Assert.Null(Health.Parse("", "permission denied").Thermal);
    }
    [Fact]
    public void WizardSeparatesBuildsAndRoutes()
    {
        string path = Path.Combine(Path.GetTempPath(), Path.GetRandomFileName());
        try
        {
            new AudioProfileStore(path).Save("A|1|1", [true, true, false, true]);
            var store = new AudioProfileStore(path); Assert.True(store.Load("A|1|1")[1]);
            Assert.DoesNotContain(true, store.Load("A|2|1")); Assert.DoesNotContain(true, store.Load("A|1|2"));
        }
        finally { File.Delete(path); }
    }
    [Fact]
    public void ExportUsesSeparateArgumentsAndDoesNotOverwrite()
    {
        var args = Clips.Command("a b.mkv", "x.mp4", true, 3, 5, true, true, "h264_nvenc");
        Assert.Contains("a b.mkv", args); Assert.Contains("h264_nvenc", args); Assert.Contains("-n", args);
        Assert.Contains("gblur", args.Single(x => x.Contains("setsar")));
        Assert.Equal("3", args[Array.IndexOf(args, "-ss") + 1]); Assert.Equal("5", args[Array.IndexOf(args, "-t") + 1]);
        args = Clips.Command("a", "b", false, 0, 0, false, false, "");
        Assert.Contains("copy", args); Assert.DoesNotContain("-vf", args);
    }
    [Fact]
    public void EngineAbi()
    {
        Assert.Equal(64, Marshal.SizeOf<Stats>()); Assert.Equal(28, Marshal.SizeOf<Filter>());
        Assert.Equal(8, Marshal.SizeOf<StreamConfig>());
    }
}
