using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using LocalSendDotNet.Protocol;
using LocalSendDotNet.Protocol.V2;
using Microsoft.Extensions.Logging.Abstractions;

namespace LocalSendDotNet.Core.Tests;

/// <summary>
/// 端口域契约：监听候选链/探测候选序纯函数、effectivePort 宣告回写单点、
/// 默认口备选集成、全链耗尽终态（候选链清单异常）、组播失败文案携带协议
/// 常量口、子网探测口内续探（首口吃满预算后续探命中）。
/// </summary>
[TestClass]
public sealed class PortCandidatesTests
{
    [TestMethod]
    public void CandidateListenPortsDefaultChainFollowsDocumentedOrder()
    {
        var ports = V2Server.CandidateListenPorts(TestOptions(LocalSendOptions.DefaultPort));
        Assert.AreEqual(LocalSendOptions.DefaultPort, ports[0], "首选口＝新默认 53318");
        Assert.AreEqual(53319, ports[1], "第二候选与 WebShare 明文口同值（先绑先得零特判）");
        Assert.AreEqual(53317, ports[2], "官方客户端默认口兜底");
        Assert.AreEqual(4, ports.Count, "默认档四段链");
        Assert.IsTrue(ports[3] is >= 49152 and <= 65535, "尾段随机高位口取值范围（一次随机，非扫描）");
    }

    [TestMethod]
    public void CandidateListenPortsExplicitPortYieldsSingleCandidate()
    {
        Assert.AreSequenceEqual([6000], V2Server.CandidateListenPorts(TestOptions(6000)), "显式改口仅单候选（尊重用户意图）");
    }

    [TestMethod]
    public void CandidateListenPortsInjectedHighPortIsDeterministic()
    {
        var ports = V2Server.CandidateListenPorts(TestOptions(LocalSendOptions.DefaultPort, randomHighPort: 55555));
        Assert.AreEqual(55555, ports[3], "internal 注入定值使全链耗尽终态可复现");
    }

    [TestMethod]
    public void CandidateProbePortsFollowModeOrderAndAppendUserPort()
    {
        Assert.AreSequenceEqual([53318, 53319, 53317], LocalSendNode.CandidateProbePorts(TestOptions(LocalSendOptions.DefaultPort)), "https 序与监听链前三候选对齐");
        Assert.AreSequenceEqual([53318, 53319, 53317, 6000], LocalSendNode.CandidateProbePorts(TestOptions(6000)), "意图口尾插兜底（自选口互扫场景）");
        Assert.AreSequenceEqual([53319, 53318, 53317], LocalSendNode.CandidateProbePorts(TestOptions(LocalSendOptions.DefaultPort, enableHttps: false)), "http 序前置明文口位");
        Assert.AreSequenceEqual([53319, 53318, 53317, 6000], LocalSendNode.CandidateProbePorts(TestOptions(6000, enableHttps: false)));
    }

    [TestMethod]
    public async Task CreateDeviceInfoAnnouncesEffectivePort()
    {
        var root = TestDirectory.Create();
        try
        {
            using var identity = await DeviceIdentityStore.LoadOrCreateAsync(Path.Combine(root, "data"), default);
            var options = TestOptions(53319);
            var dto = new V2ProtocolAdapter().CreateDeviceInfo(identity, options, effectivePort: 55555, announce: true);
            Assert.AreEqual(55555, dto.Port, "宣告 port 字段取运行时 effectivePort（回写单点），不取意图口");
            Assert.IsTrue(dto.Announce);
            Assert.AreEqual(options.Alias, dto.Alias);
            Assert.AreEqual(identity.Fingerprint, dto.Fingerprint);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task DefaultPortFallsBackWhenPreferredCandidateBusy()
    {
        var root = TestDirectory.Create();
        var blocker = TryOccupyTcpPort(LocalSendOptions.DefaultPort);
        if (blocker is null)
        {
            Directory.Delete(root, recursive: true);
            Assert.Inconclusive("Port 53318 is busy; the default-port fallback path cannot be exercised.");
            return;
        }
        try
        {
            await using var node = new LocalSendNode(TestOptions(LocalSendOptions.DefaultPort, root));
            await node.StartAsync();
            Assert.AreEqual(LocalSendNodeState.Running, node.State);
            Assert.IsNotNull(node.EffectivePort);
            Assert.AreNotEqual(LocalSendOptions.DefaultPort, node.EffectivePort, "首选口占用后备选生效");
            await AssertHttpInfoAsync(node, node.EffectivePort!.Value);
            await node.StopAsync();
        }
        finally
        {
            blocker.Stop();
            Directory.Delete(root, recursive: true);
        }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task AllCandidatesExhaustedThrowsWithCandidateList()
    {
        var root = TestDirectory.Create();
        using var first = TryOccupyTcpPort(LocalSendOptions.DefaultPort);
        using var second = TryOccupyTcpPort(53319);
        using var third = TryOccupyTcpPort(53317);
        var highPort = GetFreeTcpPort();
        using var high = TryOccupyTcpPort(highPort);
        if (first is null || second is null || third is null || high is null)
        {
            Directory.Delete(root, recursive: true);
            Assert.Inconclusive("A candidate port is busy; the all-candidates-exhausted path cannot be exercised.");
            return;
        }
        try
        {
            await using var node = new LocalSendNode(TestOptions(LocalSendOptions.DefaultPort, root, randomHighPort: highPort));
            var exception = await Assert.ThrowsExactlyAsync<PortUnavailableException>(() => node.StartAsync());
            Assert.AreEqual(LocalSendOptions.DefaultPort, exception.Port, "链耗尽态 Port 取首选候选口（公共 API 形态稳定）");
            Assert.AreSequenceEqual([LocalSendOptions.DefaultPort, 53319, 53317, highPort], exception.Candidates);
            Assert.IsTrue(exception.Message.Contains(string.Join(", ", exception.Candidates)), "终态消息列出全部尝试过的候选口");
            Assert.AreEqual(LocalSendNodeState.Faulted, node.State);
        }
        finally
        {
            first.Stop();
            second.Stop();
            third.Stop();
            high.Stop();
            Directory.Delete(root, recursive: true);
        }
    }

    [TestMethod]
    [Timeout(15_000)]
    public async Task MulticastStartFailureCarriesFixedDiscoveryPort()
    {
        var root = TestDirectory.Create();
        using var blocker = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
        blocker.ExclusiveAddressUse = true;
        try { blocker.Bind(new IPEndPoint(IPAddress.Any, V2Constants.DiscoveryPort)); }
        catch (SocketException)
        {
            Directory.Delete(root, recursive: true);
            Assert.Inconclusive("The fixed discovery port 53317 is busy; the multicast failure message cannot be exercised.");
            return;
        }
        try
        {
            // TCP 意图口为随机非默认值：组播失败诊断描述的是协议常量口，与 TCP 配置口无关。
            await using var discovery = new V2MulticastDiscovery(
                TestOptions(GetFreeTcpPort(), root),
                static () => null!,
                (_, _, _) => Task.CompletedTask,
                NullLogger.Instance,
                () => [IPAddress.Loopback]);
            var exception = await Assert.ThrowsExactlyAsync<DiscoveryUnavailableException>(() => discovery.StartAsync(default));
            Assert.IsTrue(exception.Message.Contains(V2Constants.DiscoveryPort.ToString()), "组播失败文案携带协议常量口 53317");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task ProbeScannedHostContinuesAfterFirstPortTimeout()
    {
        var root = TestDirectory.Create();
        var peerRoot = TestDirectory.Create();
        // 桩口 53318：接受连接不回应——TLS 握手挂起至预算耗尽（模拟防火墙静默 drop）。
        var stall = TryOccupyTcpPort(LocalSendOptions.DefaultPort);
        if (stall is null)
        {
            Directory.Delete(root, recursive: true);
            Directory.Delete(peerRoot, recursive: true);
            Assert.Inconclusive("Port 53318 is busy; the probe continuation path cannot be exercised.");
            return;
        }
        var acceptLoop = Task.Run(async () =>
        {
            while (true)
            {
                try
                {
                    if (await stall.AcceptSocketAsync() is { } accepted)
                        accepted.Dispose();
                }
                catch { break; }
            }
        });
        try
        {
            // 对端监听 53317（官方默认口位，探测序第三候选）；探测方组播组取隔离
            // 地址防组播 observe 串扰——设备表只经扫描路径填。
            await using var peer = new LocalSendNode(TestOptions(53317, peerRoot));
            await peer.StartAsync();
            var probeOptions = TestOptions(55555, root, discoveryTimeout: TimeSpan.FromMilliseconds(300), multicastAddress: IPAddress.Parse("224.0.0.250"));
            await using var node = new LocalSendNode(probeOptions);
            await node.StartAsync();

            using var gate = new SemaphoreSlim(50, 50);
            var stopwatch = Stopwatch.StartNew();
            await node.ProbeScannedHostAsync(IPAddress.Loopback, gate, CancellationToken.None);
            stopwatch.Stop();

            Assert.IsTrue(
                node.GetDevices().Any(device => device.Fingerprint == peer.Identity!.Fingerprint),
                "首候选口吃满预算后继续探测下一候选口并命中对端");
            Assert.IsTrue(stopwatch.ElapsedMilliseconds >= 250, "每口独立预算：挂起桩吃满首口预算后次口仍有完整预算");
        }
        finally
        {
            stall.Stop();
            try { await acceptLoop; } catch (Exception) { }
            Directory.Delete(root, recursive: true);
            Directory.Delete(peerRoot, recursive: true);
        }
    }

    private static async Task AssertHttpInfoAsync(LocalSendNode node, int port)
    {
        using var handler = new HttpClientHandler
        {
            ServerCertificateCustomValidationCallback = (_, certificate, _, _) =>
                certificate is not null && DeviceIdentityStore.ValidatePeerCertificate(certificate, node.Identity!.Fingerprint)
        };
        using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(5) };
        using var response = await client.GetAsync($"https://127.0.0.1:{port}/api/localsend/v2/info");
        response.EnsureSuccessStatusCode();
        using var info = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.AreEqual("test", info.RootElement.GetProperty("alias").GetString());
        Assert.AreEqual(node.Identity!.Fingerprint, info.RootElement.GetProperty("fingerprint").GetString());
    }

    // 桩口占用：IPv6Any＋DualMode 单 socket 双栈通吃（v4/v6 通配均视为已占），
    // ExclusiveAddressUse 排他绑定令 Kestrel ListenAnyIP 一绑即 AddressInUse，
    // 无须逐栈各占一次。无 IPv6 环境绑定抛 SocketException → 返回 null，调用
    // 方以 Inconclusive 退化跳过该路径。
    private static TcpListener? TryOccupyTcpPort(int port)
    {
        try
        {
            var listener = new TcpListener(IPAddress.IPv6Any, port);
            listener.Server.DualMode = true;
            listener.Server.ExclusiveAddressUse = true;
            listener.Start();
            return listener;
        }
        catch (SocketException)
        {
            return null;
        }
    }

    private static int GetFreeTcpPort()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return port;
    }

    private static LocalSendOptions TestOptions(
        int port,
        string? root = null,
        int? randomHighPort = null,
        bool enableHttps = true,
        TimeSpan? discoveryTimeout = null,
        IPAddress? multicastAddress = null)
    {
        root ??= TestDirectory.Create();
        return new LocalSendOptions
        {
            Alias = "test",
            DataDirectory = Path.Combine(root, "data"),
            DownloadDirectory = Path.Combine(root, "downloads"),
            Port = port,
            RandomHighPort = randomHighPort,
            EnableHttps = enableHttps,
            DiscoveryTimeout = discoveryTimeout ?? TimeSpan.FromMilliseconds(500),
            MulticastAddress = multicastAddress ?? LocalSendOptions.DefaultMulticastAddress,
        };
    }
}
