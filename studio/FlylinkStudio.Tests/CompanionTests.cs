using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Xunit;

namespace FlylinkStudio.Tests;

public class CompanionTests
{
    [Fact]
    public async Task CompanionControlHandshakeHealthAndActionsWork()
    {
        var codeFile = Path.Combine(Path.GetTempPath(), $"flylink-code-{Guid.NewGuid():N}.txt");
        try
        {
            using var svc = new CompanionService(codeFile, 0);
            Assert.Equal(6, svc.PairingCode.Length);

            // 1. Wrong 6-digit code must be rejected
            using (var bad = new TcpClient())
            {
                await bad.ConnectAsync(IPAddress.Loopback, svc.Port);
                using var w = new StreamWriter(bad.GetStream(), new UTF8Encoding(false)) { AutoFlush = true };
                using var r = new StreamReader(bad.GetStream(), Encoding.UTF8);
                await w.WriteLineAsync("{\"role\":\"control\",\"token\":\"000000\",\"model\":\"BadPhone\"}");
                var resp = await r.ReadLineAsync();
                Assert.NotNull(resp);
                Assert.Contains("error", resp);
            }

            // 2. Valid 6-digit code connects, delivers health telemetry and remote actions
            var connected = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
            var healthTcs = new TaskCompletionSource<Health>(TaskCreationOptions.RunContinuationsAsynchronously);
            var actionTcs = new TaskCompletionSource<(string, int)>(TaskCreationOptions.RunContinuationsAsynchronously);
            var bridgeTcs = new TaskCompletionSource<CompanionStreamBridge>(TaskCreationOptions.RunContinuationsAsynchronously);

            svc.ConnectionChanged += (ok, model) => { if (ok) connected.TrySetResult(model); };
            svc.HealthReceived += h => healthTcs.TrySetResult(h);
            svc.RemoteAction += (cmd, val) => actionTcs.TrySetResult((cmd, val));
            svc.StreamStarted += b => bridgeTcs.TrySetResult(b);

            using var good = new TcpClient();
            await good.ConnectAsync(IPAddress.Loopback, svc.Port);
            using var gw = new StreamWriter(good.GetStream(), new UTF8Encoding(false)) { AutoFlush = true };
            using var gr = new StreamReader(good.GetStream(), Encoding.UTF8);
            var hello = JsonSerializer.Serialize(new { role = "control", token = svc.PairingCode, model = "Pixel Test", sdk = 35 });
            await gw.WriteLineAsync(hello);
            var okResp = await gr.ReadLineAsync();
            Assert.NotNull(okResp);
            Assert.Contains("\"ok\"", okResp);
            Assert.Equal("Pixel Test", await connected.Task.WaitAsync(TimeSpan.FromSeconds(5)));

            await gw.WriteLineAsync("{\"type\":\"health\",\"level\":82,\"temp\":38.5,\"charging\":true,\"thermal\":1}");
            var h = await healthTcs.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.Equal(82, h.Level);
            Assert.Equal(38.5, h.Temperature);
            Assert.True(h.Charging);
            Assert.Equal(1, h.Thermal);

            await gw.WriteLineAsync("{\"type\":\"action\",\"cmd\":\"filter\",\"value\":2}");
            var (cmd, val) = await actionTcs.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.Equal("filter", cmd);
            Assert.Equal(2, val);

            // 3. Companion stream bridge delivers scrcpy preamble (0x00 + 64-byte name) + raw stream bytes
            await gw.WriteLineAsync("{\"type\":\"stream_begin\",\"session\":\"sess1\",\"video\":true,\"audio\":false}");
            using var bridge = await bridgeTcs.Task.WaitAsync(TimeSpan.FromSeconds(5));
            using var bridgeCts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var pumpTask = bridge.RunAsync(bridgeCts.Token);

            using var localEngine = new TcpClient();
            await localEngine.ConnectAsync(IPAddress.Loopback, bridge.LocalPort);

            using var phoneVideo = new TcpClient();
            await phoneVideo.ConnectAsync(IPAddress.Loopback, svc.Port);
            var vStream = phoneVideo.GetStream();
            var vHdr = Encoding.UTF8.GetBytes($"{{\"role\":\"video\",\"token\":\"{svc.PairingCode}\",\"session\":\"sess1\"}}\n");
            await vStream.WriteAsync(vHdr);
            await vStream.WriteAsync("h264"u8.ToArray());
            await vStream.FlushAsync();

            var recv = new byte[69];
            int got = 0;
            while (got < recv.Length)
            {
                int n = await localEngine.GetStream().ReadAsync(recv.AsMemory(got), bridgeCts.Token);
                Assert.True(n > 0);
                got += n;
            }
            Assert.Equal(0, recv[0]); // scrcpy dummy byte
            Assert.StartsWith("Pixel Test", Encoding.UTF8.GetString(recv, 1, 10));
            Assert.Equal("h264", Encoding.ASCII.GetString(recv, 65, 4));
            bridgeCts.Cancel();
            await pumpTask;
        }
        finally
        {
            if (File.Exists(codeFile)) File.Delete(codeFile);
        }
    }
}
