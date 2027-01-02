using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using LocalSendDotNet.Protocol.V2;

namespace LocalSendDotNet.Core.Tests;

/// <summary>
/// 拒绝原因 403 扩展头契约（X-AirLane-Decline-Reason）：策略拒绝（DeclineAsync
/// 携带原因）带头且值精确为两枚 kebab-case 线上值；手点拒绝（默认原因）、决策
/// 超时 408（Windows 接收侧形态）、PIN 401、指纹不匹配 403 一律不带。发送端
/// 解析采用宽容口径（修剪空白→小写→全字；空/未知→Unspecified）。真 node 回环
/// HTTP/TLS 驱动，原始 HttpClient 直接断言响应头（字面量）。
/// </summary>
[TestClass]
public sealed class DeclineReasonHeaderTests
{
    private const string ReasonHeader = "X-AirLane-Decline-Reason";

    [TestMethod]
    [Timeout(30_000)]
    public async Task UntrustedPolicyDeclineCarriesExactWireHeader()
    {
        await using var setup = await Fixture.CreateAsync();
        var (status, reason) = await setup.DeclineViaWireAsync(TransferDeclineReason.Untrusted);

        Assert.AreEqual(HttpStatusCode.Forbidden, status, "策略拒收保持 403。");
        Assert.AreEqual("untrusted", reason, "403 头取值为字面量 untrusted（kebab-case）。");
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task ReceivingOffPolicyDeclineCarriesExactWireHeader()
    {
        await using var setup = await Fixture.CreateAsync();
        var (status, reason) = await setup.DeclineViaWireAsync(TransferDeclineReason.ReceivingOff);

        Assert.AreEqual(HttpStatusCode.Forbidden, status, "策略拒收保持 403。");
        Assert.AreEqual("receiving-off", reason, "403 头取值为字面量 receiving-off（kebab-case）。");
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task ManualDeclineOmitsReasonHeader()
    {
        await using var setup = await Fixture.CreateAsync();

        // 默认 DeclineAsync（无原因）＝用户手点拒绝形态：403 无头。
        var (status, reason) = await setup.DeclineViaWireAsync(TransferDeclineReason.Unspecified);

        Assert.AreEqual(HttpStatusCode.Forbidden, status, "手点拒绝保持 403。");
        Assert.IsNull(reason, "手点拒绝 403 不携带原因头。");
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task DecisionTimeoutOmitsReasonHeader()
    {
        await using var setup = await Fixture.CreateAsync(decisionTimeout: TimeSpan.FromSeconds(1));

        var requestTask = NextRequestAsync(setup.Node);
        var responseTask = setup.PostPrepareAsync();
        await requestTask;
        // 宿主不裁决：接收侧决策超时收尾（Windows 形态）→ 408 无头。
        using var response = await responseTask;

        Assert.AreEqual(HttpStatusCode.RequestTimeout, response.StatusCode, "决策超时保持 408。");
        Assert.IsFalse(response.Headers.Contains(ReasonHeader), "决策超时 408 不携带原因头。");
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task PinGateRejectionOmitsReasonHeader()
    {
        await using var setup = await Fixture.CreateAsync(receivePin: "97531");

        // PIN 闸先于策略裁决：错误 PIN（含缺失）在 401 返回，无原因头。
        using var response = await setup.PostPrepareAsync();

        Assert.AreEqual(HttpStatusCode.Unauthorized, response.StatusCode, "PIN 闸拒绝保持 401。");
        Assert.IsFalse(response.Headers.Contains(ReasonHeader), "PIN 401 不携带原因头。");
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task FingerprintMismatchRejectionOmitsReasonHeader()
    {
        await using var setup = await Fixture.CreateAsync(https: true);

        // mTLS 客户端证书指纹与 prepare 宣告指纹不符 → 403 ClientFingerprintMismatch，
        // 不进入 onPrepare 裁决，无原因头。
        using var response = await setup.PostPrepareAsync(spoofedFingerprint: new string('0', 64));

        Assert.AreEqual(HttpStatusCode.Forbidden, response.StatusCode, "指纹不匹配保持 403。");
        Assert.IsFalse(response.Headers.Contains(ReasonHeader), "指纹不匹配 403 不携带原因头。");
    }

    [TestMethod]
    public void ParseToleratesCaseAndSurroundingWhitespace()
    {
        // 解析四态之一：大小写不敏感＋首尾空白容错（双端统一宽容口径）。
        Assert.AreEqual(TransferDeclineReason.Untrusted, TransferDeclineReasons.Parse("untrusted"));
        Assert.AreEqual(TransferDeclineReason.Untrusted, TransferDeclineReasons.Parse("UNTRUSTED"));
        Assert.AreEqual(TransferDeclineReason.Untrusted, TransferDeclineReasons.Parse("  Untrusted \t"));
        Assert.AreEqual(TransferDeclineReason.ReceivingOff, TransferDeclineReasons.Parse("receiving-off"));
        Assert.AreEqual(TransferDeclineReason.ReceivingOff, TransferDeclineReasons.Parse(" Receiving-Off "));
        Assert.AreEqual(TransferDeclineReason.ReceivingOff, TransferDeclineReasons.Parse("RECEIVING-OFF"));
    }

    [TestMethod]
    public void ParseMapsEmptyUnknownAndMissingValuesToUnspecified()
    {
        // 解析四态之一：空、未知、缺失一律 Unspecified（通用拒绝文案兜底，
        // 官方 LocalSend 对端无此头同路径）。
        Assert.AreEqual(TransferDeclineReason.Unspecified, TransferDeclineReasons.Parse(null));
        Assert.AreEqual(TransferDeclineReason.Unspecified, TransferDeclineReasons.Parse(string.Empty));
        Assert.AreEqual(TransferDeclineReason.Unspecified, TransferDeclineReasons.Parse("   "));
        Assert.AreEqual(TransferDeclineReason.Unspecified, TransferDeclineReasons.Parse("busy"));
        Assert.AreEqual(TransferDeclineReason.Unspecified, TransferDeclineReasons.Parse("receivingoff"));
        Assert.AreEqual(TransferDeclineReason.Unspecified, TransferDeclineReasons.Parse("receiving off"));
    }

    [TestMethod]
    public void WireValuesAreExactKebabCaseLiterals()
    {
        // 线上值单源钉死：互转纯函数输出必须是两枚 kebab-case 字面量。
        Assert.AreEqual("untrusted", TransferDeclineReasons.ToWireValue(TransferDeclineReason.Untrusted));
        Assert.AreEqual("receiving-off", TransferDeclineReasons.ToWireValue(TransferDeclineReason.ReceivingOff));
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task SenderSeesDeclineReasonInSendOutcome()
    {
        // 节点对节点全链：接收端 DeclineAsync 携带原因 → 403 头 → 发送端
        // V2HttpClient 解析 → TransferDeclinedException.Reason → SendOutcome.Declined.Reason。
        var root = TestDirectory.Create();
        var senderPort = GetFreePort();
        var receiverPort = GetFreePort();
        await using var sender = CreateNode("Sender", Path.Combine(root, "sender"), Path.Combine(root, "sender-downloads"), senderPort);
        await using var receiver = CreateNode("Receiver", Path.Combine(root, "receiver"), Path.Combine(root, "downloads"), receiverPort);
        try
        {
            await Task.WhenAll(sender.StartAsync(), receiver.StartAsync());
            var device = new LocalSendDevice("Receiver", "2.2", null, LocalSendDeviceType.Desktop,
                receiver.Identity!.Fingerprint, false,
                [new DeviceEndpoint(IPAddress.Loopback, receiverPort, LocalSendProtocol.Https)], DateTimeOffset.UtcNow);
            var requestTask = NextRequestAsync(receiver);
            var sendTask = sender.SendAsync(device, [new SendTextItem("blocked")]);
            var request = await requestTask;

            await receiver.DeclineAsync(request.RequestId, declineReason: TransferDeclineReason.ReceivingOff);

            var outcome = (await sendTask).RequireDeclined();
            Assert.AreEqual(TransferDeclineReason.ReceivingOff, outcome.Reason,
                "发送端终态携带对端拒绝原因。");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    private static async Task<IncomingTransferRequest> NextRequestAsync(LocalSendNode node)
    {
        await foreach (var request in node.WatchIncomingTransfersAsync())
            return request;
        throw new InvalidOperationException("Incoming request stream ended.");
    }

    private static LocalSendNode CreateNode(string alias, string data, string downloads, int port) => new(new LocalSendOptions
    {
        Alias = alias,
        DataDirectory = data,
        DownloadDirectory = downloads,
        Port = port,
        RequestTimeout = TimeSpan.FromSeconds(15),
        IncomingDecisionTimeout = TimeSpan.FromSeconds(5),
    });

    private static int GetFreePort()
    {
        using var probe = new TcpListener(IPAddress.Loopback, 0);
        probe.Start();
        var port = ((IPEndPoint)probe.LocalEndpoint).Port;
        probe.Stop();
        return port;
    }

    /// <summary>
    /// 接收端驱动宿主：真 node（http/https 随用例）＋原始 HttpClient（http 直连、
    /// https 带 TLS 客户端证书并按接收端指纹校验服务端）——直接断言线上响应头。
    /// </summary>
    private sealed class Fixture : IAsyncDisposable
    {
        private readonly string _root;
        private readonly string _fingerprint;

        public required LocalSendNode Node { get; init; }

        public required HttpClient Client { get; init; }

        private Fixture(string root, string fingerprint)
        {
            _root = root;
            _fingerprint = fingerprint;
        }

        public static async Task<Fixture> CreateAsync(
            TimeSpan? decisionTimeout = null,
            string? receivePin = null,
            bool https = false)
        {
            var root = TestDirectory.Create();
            var port = GetFreePort();
            var node = new LocalSendNode(new LocalSendOptions
            {
                Alias = "Decline receiver",
                DataDirectory = Path.Combine(root, "node"),
                DownloadDirectory = Path.Combine(root, "downloads"),
                Port = port,
                EnableHttps = https,
                ReceivePin = receivePin,
                IncomingDecisionTimeout = decisionTimeout ?? TimeSpan.FromSeconds(5),
                NetworkWhitelist = [],
            });
            await node.StartAsync();
            var scheme = https ? "https" : "http";
            HttpClient client;
            if (https)
            {
                var senderIdentity = await DeviceIdentityStore.LoadOrCreateAsync(Path.Combine(root, "sender"), default);
                client = CreateTlsClient(new Uri($"{scheme}://127.0.0.1:{port}"), senderIdentity, node.Identity!.Fingerprint);
            }
            else
            {
                client = new HttpClient { BaseAddress = new Uri($"{scheme}://127.0.0.1:{port}"), Timeout = TimeSpan.FromSeconds(10) };
            }

            return new Fixture(root, Convert.ToHexString(SHA256.HashData(Guid.NewGuid().ToByteArray())))
            {
                Node = node,
                Client = client,
            };
        }

        /// <summary>发布请求→宿主按给定原因拒收→回读 403 响应头（字面量）。</summary>
        public async Task<(HttpStatusCode Status, string? Reason)> DeclineViaWireAsync(TransferDeclineReason reason)
        {
            var requestTask = NextRequestAsync(Node);
            var responseTask = PostPrepareAsync();
            var request = await requestTask;
            await Node.DeclineAsync(request.RequestId, declineReason: reason);
            using var response = await responseTask;
            var reasonHeader = response.Headers.TryGetValues(ReasonHeader, out var values)
                ? string.Join(",", values)
                : null;
            return (response.StatusCode, reasonHeader);
        }

        public Task<HttpResponseMessage> PostPrepareAsync(string? spoofedFingerprint = null)
        {
            var payload = JsonSerializer.Serialize(new PrepareUploadRequestDto
            {
                Info = new DeviceInfoDto
                {
                    Alias = "DeclineProbe",
                    Version = V2Constants.Version,
                    DeviceType = "desktop",
                    Fingerprint = spoofedFingerprint ?? _fingerprint,
                    Port = 1,
                    Protocol = "http",
                },
                Files = new Dictionary<string, FileDto>
                {
                    ["probe-file"] = new()
                    {
                        Id = "probe-file",
                        FileName = "probe.txt",
                        Size = Encoding.UTF8.GetByteCount("probe"),
                        FileType = "text/plain",
                    },
                },
            }, V2JsonContext.Default.PrepareUploadRequestDto);
            // 请求体的生命周期长于本方法（POST 在途）：不随方法返回释放，
            // 交由 GC 收尾（测试体量小，无泄漏压力）。
            var content = new StringContent(payload, Encoding.UTF8, "application/json");
            return Client.PostAsync(V2Constants.BasePath + "/prepare-upload", content);
        }

        public async ValueTask DisposeAsync()
        {
            Client.Dispose();
            await Node.DisposeAsync();
            Directory.Delete(_root, recursive: true);
        }

        private static HttpClient CreateTlsClient(Uri target, DeviceIdentity identity, string receiverFingerprint)
        {
            var handler = new SocketsHttpHandler
            {
                UseProxy = false,
                SslOptions = new SslClientAuthenticationOptions
                {
                    ClientCertificates = new X509CertificateCollection { identity.Certificate },
                    RemoteCertificateValidationCallback = (_, certificate, _, _) =>
                    {
                        if (certificate is null) return false;
                        using var peer = X509CertificateLoader.LoadCertificate(certificate.GetRawCertData());
                        return DeviceIdentityStore.ValidatePeerCertificate(peer, receiverFingerprint);
                    },
                },
            };
            return new HttpClient(handler) { BaseAddress = target, Timeout = TimeSpan.FromSeconds(10) };
        }
    }
}
