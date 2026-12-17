using System;
using System.Collections.Concurrent;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace FlylinkStudio;

internal sealed class CompanionStreamBridge : IDisposable
{
    public string SessionId { get; }
    public string Model { get; }
    public bool HasVideo { get; }
    public bool HasAudio { get; }
    public int LocalPort => ((IPEndPoint)localListener.LocalEndpoint).Port;

    private readonly TcpListener localListener;
    private readonly TaskCompletionSource<TcpClient> phoneVideo = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource<TcpClient> phoneAudio = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly CancellationTokenSource cts = new();
    private int disposed;
    private TcpClient? engineVideo, engineAudio;
    private TcpClient? remoteVideo, remoteAudio;
    private Task? pumpTask;

    public CompanionStreamBridge(string sessionId, string model, bool hasVideo, bool hasAudio)
    {
        SessionId = sessionId;
        Model = model;
        HasVideo = hasVideo;
        HasAudio = hasAudio;
        localListener = new TcpListener(IPAddress.Loopback, 0);
        localListener.Start(4);
    }

    public bool AttachPhoneSocket(string role, TcpClient client)
    {
        if (role == "video" && HasVideo) return phoneVideo.TrySetResult(client);
        if (role == "audio" && HasAudio) return phoneAudio.TrySetResult(client);
        return false;
    }

    public Task RunAsync(CancellationToken externalCt)
    {
        pumpTask = Task.Run(async () =>
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(cts.Token, externalCt);
            var ct = linked.Token;
            try
            {
                // Accept local connections from flylink_engine.dll (same order as Engine::run)
                if (HasVideo)
                {
                    engineVideo = await localListener.AcceptTcpClientAsync(ct);
                    engineVideo.NoDelay = true;
                }
                if (HasAudio)
                {
                    engineAudio = await localListener.AcceptTcpClientAsync(ct);
                    engineAudio.NoDelay = true;
                }

                // Wait for the phone's matching media socket(s) (up to 10s)
                using var waitCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                waitCts.CancelAfter(10000);
                if (HasVideo) remoteVideo = await phoneVideo.Task.WaitAsync(waitCts.Token);
                if (HasAudio) remoteAudio = await phoneAudio.Task.WaitAsync(waitCts.Token);

                // Write scrcpy-compatible 1-byte dummy + 64-byte device name on the primary socket
                var primary = (HasVideo ? engineVideo : engineAudio)!.GetStream();
                var preamble = new byte[65];
                preamble[0] = 0;
                var nameBytes = Encoding.UTF8.GetBytes(Model);
                Buffer.BlockCopy(nameBytes, 0, preamble, 1, Math.Min(nameBytes.Length, 63));
                await primary.WriteAsync(preamble, ct);
                await primary.FlushAsync(ct);

                var pumps = new System.Collections.Generic.List<Task>();
                if (HasVideo && remoteVideo != null && engineVideo != null)
                    pumps.Add(PumpAsync(remoteVideo.GetStream(), engineVideo.GetStream(), ct));
                if (HasAudio && remoteAudio != null && engineAudio != null)
                    pumps.Add(PumpAsync(remoteAudio.GetStream(), engineAudio.GetStream(), ct));

                await Task.WhenAny(pumps);
            }
            catch (OperationCanceledException) { }
            catch { }
            finally
            {
                CleanupSockets();
            }
        });
        return pumpTask;
    }

    private static async Task PumpAsync(NetworkStream src, NetworkStream dst, CancellationToken ct)
    {
        var buf = new byte[65536];
        while (!ct.IsCancellationRequested)
        {
            int n = await src.ReadAsync(buf, ct);
            if (n <= 0) break;
            await dst.WriteAsync(buf.AsMemory(0, n), ct);
        }
    }

    private void CleanupSockets()
    {
        try { localListener.Stop(); } catch { }
        foreach (var c in new[] { engineVideo, engineAudio, remoteVideo, remoteAudio })
            try { c?.Dispose(); } catch { }
        if (phoneVideo.Task.IsCompletedSuccessfully) try { phoneVideo.Task.Result.Dispose(); } catch { }
        if (phoneAudio.Task.IsCompletedSuccessfully) try { phoneAudio.Task.Result.Dispose(); } catch { }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref disposed, 1) != 0) return;
        try { cts.Cancel(); } catch { }
        CleanupSockets();
        cts.Dispose();
    }
}

internal sealed class CompanionService : IDisposable
{
    public const int DefaultPort = 27190;
    public const int DiscoveryPort = 27191;

    public string PairingCode { get; private set; }
    public int Port { get; private set; }
    public bool IsConnected => controlClient != null;
    public string ConnectedModel { get; private set; } = "";
    public string EndpointDisplay => $"{GetLocalIpv4()}:{Port}";
    public static string ApkPath => Path.Combine(AppContext.BaseDirectory, "tools", "FlylinkCompanion.apk");

    public event Action<bool, string>? ConnectionChanged;
    public event Action<Health>? HealthReceived;
    public event Action<string, int>? RemoteAction;
    public event Action<CompanionStreamBridge>? StreamStarted;
    public event Action<string>? StreamStopped;

    private readonly string codeFile;
    private readonly CancellationTokenSource cts = new();
    private TcpListener? listener;
    private TcpClient? controlClient;
    private StreamWriter? controlWriter;
    private readonly SemaphoreSlim writeLock = new(1, 1);
    private readonly ConcurrentDictionary<string, CompanionStreamBridge> bridges = new();

    public CompanionService(string codeFilePath, int listenPort = DefaultPort)
    {
        codeFile = codeFilePath;
        PairingCode = LoadOrCreateCode();
        StartListening(listenPort);
    }

    private string LoadOrCreateCode()
    {
        try
        {
            if (File.Exists(codeFile))
            {
                var existing = File.ReadAllText(codeFile).Trim();
                if (existing.Length == 6 && existing.All(char.IsDigit)) return existing;
            }
        }
        catch { }
        return RegenerateCode();
    }

    public string RegenerateCode()
    {
        PairingCode = RandomNumberGenerator.GetInt32(100000, 1000000).ToString();
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(codeFile)!);
            File.WriteAllText(codeFile, PairingCode);
        }
        catch { }
        return PairingCode;
    }

    private void StartListening(int preferredPort)
    {
        try
        {
            listener = new TcpListener(IPAddress.Any, preferredPort);
            listener.Start();
        }
        catch
        {
            listener = new TcpListener(IPAddress.Any, 0);
            listener.Start();
        }
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
        _ = Task.Run(() => AcceptLoop(cts.Token));
        if (preferredPort == DefaultPort) _ = Task.Run(() => BroadcastLoop(cts.Token));
    }

    public static string GetLocalIpv4()
    {
        try
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel) continue;
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    var b = ua.Address.GetAddressBytes();
                    if (b[0] == 192 && b[1] == 168 || b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31))
                        return ua.Address.ToString();
                }
            }
        }
        catch { }
        return "127.0.0.1";
    }

    private async Task BroadcastLoop(CancellationToken ct)
    {
        using var udp = new UdpClient { EnableBroadcast = true };
        var target = new IPEndPoint(IPAddress.Broadcast, DiscoveryPort);
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var ip = GetLocalIpv4();
                if (ip != "127.0.0.1")
                {
                    var payload = JsonSerializer.Serialize(new { app = "flylink-studio", host = Environment.MachineName, ip, port = Port });
                    var bytes = Encoding.UTF8.GetBytes(payload);
                    await udp.SendAsync(bytes, target, ct);
                }
            }
            catch { }
            try { await Task.Delay(2000, ct); } catch (OperationCanceledException) { break; }
        }
    }

    private async Task AcceptLoop(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested && listener != null)
        {
            TcpClient client;
            try { client = await listener.AcceptTcpClientAsync(ct); }
            catch { break; }
            client.NoDelay = true;
            _ = Task.Run(() => HandleClient(client, ct));
        }
    }

    private async Task HandleClient(TcpClient client, CancellationToken ct)
    {
        var stream = client.GetStream();
        try
        {
            var headerLine = await ReadLineAsync(stream, ct);
            if (string.IsNullOrWhiteSpace(headerLine)) { client.Dispose(); return; }
            using var doc = JsonDocument.Parse(headerLine);
            var root = doc.RootElement;
            var role = root.GetProperty("role").GetString() ?? "";
            var token = root.GetProperty("token").GetString() ?? "";

            if (token != PairingCode)
            {
                if (role == "control")
                {
                    var err = Encoding.UTF8.GetBytes("{\"type\":\"error\",\"error\":\"Wrong 6-digit code\"}\n");
                    await stream.WriteAsync(err, ct);
                }
                client.Dispose();
                return;
            }

            if (role == "control")
            {
                await HandleControlAsync(client, root, ct);
            }
            else if (role is "video" or "audio")
            {
                var sid = root.GetProperty("session").GetString() ?? "";
                if (!bridges.TryGetValue(sid, out var bridge) || !bridge.AttachPhoneSocket(role, client))
                {
                    client.Dispose();
                }
            }
            else
            {
                client.Dispose();
            }
        }
        catch
        {
            client.Dispose();
        }
    }

    private static async Task<string?> ReadLineAsync(NetworkStream stream, CancellationToken ct)
    {
        var ms = new MemoryStream();
        var one = new byte[1];
        while (ms.Length < 4096)
        {
            int n = await stream.ReadAsync(one, ct);
            if (n <= 0) return null;
            if (one[0] == (byte)'\n') break;
            if (one[0] != (byte)'\r') ms.WriteByte(one[0]);
        }
        return Encoding.UTF8.GetString(ms.ToArray());
    }

    private async Task HandleControlAsync(TcpClient client, JsonElement hello, CancellationToken ct)
    {
        var model = hello.TryGetProperty("model", out var m) ? (m.GetString() ?? "Android") : "Android";
        try { controlClient?.Dispose(); } catch { }
        controlClient = client;
        ConnectedModel = model;
        var stream = client.GetStream();
        controlWriter = new StreamWriter(stream, new UTF8Encoding(false)) { AutoFlush = true };

        var ok = JsonSerializer.Serialize(new { type = "ok", pc = Environment.MachineName });
        await SendControlLineAsync(ok, ct);
        ConnectionChanged?.Invoke(true, model);

        try
        {
            while (!ct.IsCancellationRequested)
            {
                var line = await ReadLineAsync(stream, ct);
                if (line == null) break;
                using var doc = JsonDocument.Parse(line);
                var msg = doc.RootElement;
                var type = msg.TryGetProperty("type", out var tp) ? tp.GetString() : null;
                switch (type)
                {
                    case "ping":
                        await SendControlLineAsync("{\"type\":\"pong\"}", ct);
                        break;
                    case "health":
                        int? lvl = msg.TryGetProperty("level", out var lv) ? lv.GetInt32() : null;
                        double? tmp = msg.TryGetProperty("temp", out var tm) ? tm.GetDouble() : null;
                        bool chg = msg.TryGetProperty("charging", out var cg) && cg.GetBoolean();
                        int? th = msg.TryGetProperty("thermal", out var thEl) ? thEl.GetInt32() : null;
                        HealthReceived?.Invoke(new Health(lvl, tmp, chg, th));
                        break;
                    case "action":
                        var cmd = msg.TryGetProperty("cmd", out var cm) ? (cm.GetString() ?? "") : "";
                        var val = msg.TryGetProperty("value", out var vl) ? vl.GetInt32() : 0;
                        if (cmd.Length > 0) RemoteAction?.Invoke(cmd, val);
                        break;
                    case "stream_begin":
                        var sid = msg.GetProperty("session").GetString() ?? "";
                        bool hasV = msg.TryGetProperty("video", out var ve) && ve.GetBoolean();
                        bool hasA = msg.TryGetProperty("audio", out var ae) && ae.GetBoolean();
                        if (sid.Length > 0 && (hasV || hasA))
                        {
                            var bridge = new CompanionStreamBridge(sid, model, hasV, hasA);
                            bridges[sid] = bridge;
                            StreamStarted?.Invoke(bridge);
                        }
                        break;
                    case "stream_stopped":
                        var reason = msg.TryGetProperty("reason", out var rs) ? (rs.GetString() ?? "") : "";
                        StreamStopped?.Invoke(reason);
                        break;
                }
            }
        }
        catch { }
        finally
        {
            if (controlClient == client)
            {
                controlClient = null;
                controlWriter = null;
                ConnectedModel = "";
                ConnectionChanged?.Invoke(false, "");
            }
            client.Dispose();
        }
    }

    public void RemoveBridge(string sessionId)
    {
        if (bridges.TryRemove(sessionId, out var bridge)) bridge.Dispose();
    }

    private async Task SendControlLineAsync(string json, CancellationToken ct)
    {
        var w = controlWriter;
        if (w == null) return;
        await writeLock.WaitAsync(ct);
        try { await w.WriteLineAsync(json); }
        catch { }
        finally { writeLock.Release(); }
    }

    public void PushState(bool live, bool recording, string timer, int replayMb, int filterIndex, string notice)
    {
        if (controlWriter == null) return;
        var json = JsonSerializer.Serialize(new { type = "state", live, recording, timer, replayMb, filter = filterIndex, notice });
        _ = SendControlLineAsync(json, cts.Token);
    }

    public void RequestStopStream()
    {
        if (controlWriter == null) return;
        _ = SendControlLineAsync("{\"type\":\"stop_stream\"}", cts.Token);
    }

    public void Dispose()
    {
        cts.Cancel();
        try { listener?.Stop(); } catch { }
        try { controlClient?.Dispose(); } catch { }
        foreach (var b in bridges.Values) b.Dispose();
        bridges.Clear();
        cts.Dispose();
        writeLock.Dispose();
    }
}
