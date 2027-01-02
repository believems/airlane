using System.Net;
using System.Security.Cryptography;
using System.Text;
using AirLane.Hooks.LocalSendNode;
using AirLane.Models;
using AirLane.Services.Devices;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 策略拒绝原因的接收端线上契约（App 层全链）：TrustedOnly 档非信任拒收的
/// prepare-upload 403 带 X-AirLane-Decline-Reason: untrusted；Off 档带
/// receiving-off。真 node（纯 HTTP、随机口）＋真 coordinator 回环驱动，
/// 受信/设置/日志均重定向临时目录，不触碰真实用户数据。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class PolicyDeclineHeaderTests
{
    private const string ReasonHeader = "X-AirLane-Decline-Reason";
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [TestMethod]
    public async Task TrustedOnlyRejectionCarriesUntrustedReasonHeader()
    {
        await using var fixture = await PolicyDeclineFixture.CreateAsync(ReceiveAccessMode.TrustedOnly);

        var (status, reason) = await fixture.PrepareUploadAsync();

        Assert.AreEqual(HttpStatusCode.Forbidden, status, "策略拒收保持 403。");
        Assert.AreEqual("untrusted", reason, "TrustedOnly 档非信任拒收带 untrusted 原因头。");
    }

    [TestMethod]
    public async Task OffModeRejectionCarriesReceivingOffReasonHeader()
    {
        await using var fixture = await PolicyDeclineFixture.CreateAsync(ReceiveAccessMode.Off);

        var (status, reason) = await fixture.PrepareUploadAsync();

        Assert.AreEqual(HttpStatusCode.Forbidden, status, "策略拒收保持 403。");
        Assert.AreEqual("receiving-off", reason, "Off 档拒收带 receiving-off 原因头。");
    }

    /// <summary>
    /// 策略拒收驱动宿主：真 node（纯 HTTP、随机口）＋直构 coordinator；prepare-upload
    /// 经回环 HttpClient 驱动并回读响应头。设置按用例注入接收档位（TrustedOnly 的
    /// 非信任判定依赖空信任库）。
    /// </summary>
    private sealed class PolicyDeclineFixture : IAsyncDisposable
    {
        private readonly TemporaryDirectory _directory;
        private readonly LocalSendNode _node;
        private readonly HttpClient _client;
        private readonly CancellationTokenSource _cts = new();
        private readonly string _fingerprint = Convert.ToHexString(SHA256.HashData(Guid.NewGuid().ToByteArray()));
        private Task _watchTask = Task.CompletedTask;

        private PolicyDeclineFixture(TemporaryDirectory directory, LocalSendNode node, int port)
        {
            _directory = directory;
            _node = node;
            _client = new HttpClient
            {
                BaseAddress = new Uri($"http://127.0.0.1:{port}"),
                Timeout = TimeSpan.FromSeconds(5),
            };
        }

        public static async Task<PolicyDeclineFixture> CreateAsync(ReceiveAccessMode mode)
        {
            var directory = new TemporaryDirectory();
            TrustedDeviceStore.FilePathOverride = Path.Combine(directory.Path, "trusted-devices.json");
            AppSettingsStore.FilePathOverride = Path.Combine(directory.Path, "settings.json");
            AppDiagnostics.LogDirectoryOverride = Path.Combine(directory.Path, "logs");
            AppSettingsStore.Save(AppSettings.Default with
            {
                ReceiveAccess = mode,
                ReceivePinEnabled = false,
            });

            var nodePort = TcpPortLease.Take();
            var port = nodePort.Port;
            var node = new LocalSendNode(new LocalSendOptions
            {
                Alias = "Policy decline receiver",
                DataDirectory = Path.Combine(directory.Path, "node"),
                DownloadDirectory = Path.Combine(directory.Path, "downloads"),
                Port = port,
                EnableHttps = false,
            });
            nodePort.Release();
            using var startup = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            await node.StartAsync(startup.Token);

            var fixture = new PolicyDeclineFixture(directory, node, port);
            var coordinator = new IncomingTransferCoordinator(
                getIntl: () => English,
                getNode: () => node,
                getRuntime: () => AppRuntimeState.Initial,
                dispatchRuntime: _ => { });
            fixture._watchTask = coordinator.WatchAsync(node, fixture._cts.Token);
            // 订阅挂接为 ms 级；短候消订阅-先于-监听竞态的时序依赖。
            await Task.Delay(200);
            return fixture;
        }

        public async Task<(HttpStatusCode Status, string? Reason)> PrepareUploadAsync()
        {
            var body = "{\"info\":{\"alias\":\"PolicyProbe\",\"version\":\"2.2\",\"deviceModel\":\"Probe\","
                + "\"deviceType\":\"desktop\",\"fingerprint\":\"" + _fingerprint + "\",\"port\":53317,"
                + "\"protocol\":\"http\",\"download\":false},\"files\":{\"f1\":{\"id\":\"f1\","
                + "\"fileName\":\"probe.txt\",\"size\":5,\"fileType\":\"text/plain\"}}}";
            for (var attempt = 0; ; attempt++)
            {
                try
                {
                    using var content = new StringContent(body, Encoding.UTF8, "application/json");
                    using var response = await _client.PostAsync("/api/localsend/v2/prepare-upload", content);
                    var reason = response.Headers.TryGetValues(ReasonHeader, out var values)
                        ? string.Join(",", values)
                        : null;
                    return (response.StatusCode, reason);
                }
                catch (Exception) when (attempt < 3)
                {
                    await Task.Delay(200);
                }
            }
        }

        public async ValueTask DisposeAsync()
        {
            _cts.Cancel();
            try { await _watchTask; }
            catch (OperationCanceledException) { }
            _cts.Dispose();
            _client.Dispose();
            await _node.DisposeAsync();
            TrustedDeviceStore.FilePathOverride = null;
            AppSettingsStore.FilePathOverride = null;
            AppDiagnostics.LogDirectoryOverride = null;
            await _directory.DisposeAsync();
        }
    }
}
