using System.Net;
using System.Security.Cryptography;
using System.Text;
using AirLane.Hooks.LocalSendNode;
using AirLane.Services.Devices;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 入向 watch 容错契约（单条请求异常不得终止订阅循环——否则节点 Running 却
/// 对后续来传失聪：发布入虚空、决策永悬、发送方超时假败）：①逐请求故障隔离
/// （坏请求 fail-closed 即拒＋留痕，watch 存活，后续好请求仍正常裁决）；②容错
/// 重挂壳（瞬态故障留痕并重新订阅，清洁完成/取消即返回）；③null 指纹归一为空键
/// 按未信任收口，不抛 NRE。真 node（临时目录、随机口、纯 HTTP）驱动 prepare-upload，
/// 受信/设置/日志均重定向临时目录，不触碰真实用户数据。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class IncomingWatchFaultToleranceTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [TestMethod]
    public async Task FaultyRequestIsDeclinedAndTheWatchSurvivesForTheNextRequest()
    {
        await using var fixture = await IncomingWatchFixture.CreateAsync();

        // warmup：正常拒收，证明订阅已挂接（消订阅-先于-监听竞态的时序依赖）。
        Assert.AreEqual(HttpStatusCode.Forbidden, await fixture.PrepareUploadAsync(),
            "warmup 正常拒收（trusted_only 非受信→Reject）。");

        // 注入故障：getIntl 抛异常 ⇒ 逐请求隔离捕获→留痕＋fail-closed 拒收（即时 403）。
        fixture.FaultArmed = true;
        Assert.AreEqual(HttpStatusCode.Forbidden, await fixture.PrepareUploadAsync(),
            "故障请求被隔离拒收（即时 403），不持留致发送方超时。");
        Assert.IsTrue(fixture.FaultReported, "单请求故障经 AppDiagnostics.Report 留痕。");

        // 解除故障：watch 必须仍存活——后续好请求仍正常裁决（watch 死亡则此处永悬超时）。
        fixture.FaultArmed = false;
        Assert.AreEqual(HttpStatusCode.Forbidden, await fixture.PrepareUploadAsync(),
            "故障后入向 watch 存活，后续请求仍正常拒收。");
        Assert.IsFalse(fixture.WatchTask.IsFaulted, "入向 watch 未因单请求故障而终止。");
    }

    [TestMethod]
    public async Task ResilientWatchReSubscribesAfterTransientFaults()
    {
        using var directory = new TemporaryDirectory();
        var previousLog = AppDiagnostics.LogDirectoryOverride;
        AppDiagnostics.LogDirectoryOverride = Path.Combine(directory.Path, "logs");
        var reports = new List<string>();
        var previous = AppDiagnostics.DiagnosticRecorder;
        AppDiagnostics.DiagnosticRecorder = (_, message) => reports.Add(message);
        try
        {
            var calls = 0;
            await IncomingWatchResilience.RunAsync(_ =>
            {
                calls++;
                if (calls <= 2)
                    throw new InvalidOperationException("injected watch fault");
                return Task.CompletedTask;
            }, CancellationToken.None, TimeSpan.Zero);

            Assert.AreEqual(3, calls, "两次瞬态故障后重挂，第三次清洁完成即返回。");
            Assert.AreEqual(2, reports.Count, "每次故障留痕一次（重挂可观测）。");
        }
        finally
        {
            AppDiagnostics.DiagnosticRecorder = previous;
            AppDiagnostics.LogDirectoryOverride = previousLog;
        }
    }

    [TestMethod]
    public async Task ResilientWatchStopsCleanlyOnCancellation()
    {
        using var cts = new CancellationTokenSource();
        var run = IncomingWatchResilience.RunAsync(
            ct => Task.Delay(Timeout.Infinite, ct), cts.Token, TimeSpan.Zero);
        cts.Cancel();
        await run;
        Assert.IsTrue(run.IsCompletedSuccessfully, "取消即清洁返回，不抛异常。");
    }

    [TestMethod]
    public void NullFingerprintIsTreatedAsUntrustedWithoutThrowing()
    {
        using var directory = new TemporaryDirectory();
        TrustedDeviceStore.FilePathOverride = Path.Combine(directory.Path, "trusted-devices.json");
        try
        {
            Assert.IsFalse(TrustedDeviceStore.Contains(null!), "null 指纹按未信任（fail-closed），不抛 NRE。");
            Assert.IsNull(TrustedDeviceStore.GetPin(null!), "null 指纹无 PIN，不抛 NRE。");
        }
        finally
        {
            TrustedDeviceStore.FilePathOverride = null;
        }
    }

    /// <summary>
    /// 入向容错驱动宿主：真 node（纯 HTTP、随机口）＋直构 coordinator（getIntl 故障闸
    /// 由 <see cref="FaultArmed"/> 控制）；prepare-upload 经回环 HttpClient 驱动，短超时
    /// 使「watch 死亡⇒决策永悬」快速暴露为测试失败而非 2min 持留。
    /// </summary>
    private sealed class IncomingWatchFixture : IAsyncDisposable
    {
        private readonly TemporaryDirectory _directory;
        private readonly LocalSendNode _node;
        private readonly HttpClient _client;
        private readonly CancellationTokenSource _cts = new();
        private readonly string _fingerprint = Convert.ToHexString(SHA256.HashData(Guid.NewGuid().ToByteArray()));
        private readonly Action<string, string>? _previousRecorder;

        public bool FaultArmed { get; set; }
        public bool FaultReported { get; private set; }
        public Task WatchTask { get; private set; } = Task.CompletedTask;

        private IncomingWatchFixture(
            TemporaryDirectory directory, LocalSendNode node, int port, Action<string, string>? previousRecorder)
        {
            _directory = directory;
            _node = node;
            _previousRecorder = previousRecorder;
            _client = new HttpClient
            {
                BaseAddress = new Uri($"http://127.0.0.1:{port}"),
                Timeout = TimeSpan.FromSeconds(5),
            };
        }

        public static async Task<IncomingWatchFixture> CreateAsync()
        {
            var directory = new TemporaryDirectory();
            TrustedDeviceStore.FilePathOverride = Path.Combine(directory.Path, "trusted-devices.json");
            AppSettingsStore.FilePathOverride = Path.Combine(directory.Path, "settings.json");
            AppDiagnostics.LogDirectoryOverride = Path.Combine(directory.Path, "logs");
            AppSettingsStore.Save(AppSettings.Default with
            {
                ReceiveAccess = ReceiveAccessMode.TrustedOnly,
                ReceivePinEnabled = false,
            });

            var nodePort = TcpPortLease.Take();
            var port = nodePort.Port;
            var node = new LocalSendNode(new LocalSendOptions
            {
                Alias = "Incoming watch receiver",
                DataDirectory = Path.Combine(directory.Path, "node"),
                DownloadDirectory = Path.Combine(directory.Path, "downloads"),
                Port = port,
                EnableHttps = false,
            });
            nodePort.Release();
            using var startup = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            await node.StartAsync(startup.Token);

            var previousRecorder = AppDiagnostics.DiagnosticRecorder;
            var fixture = new IncomingWatchFixture(directory, node, port, previousRecorder);
            AppDiagnostics.DiagnosticRecorder = (_, message) =>
            {
                if (message.Contains("incoming transfer request"))
                    fixture.FaultReported = true;
            };
            var coordinator = new IncomingTransferCoordinator(
                getIntl: () => fixture.FaultArmed
                    ? throw new InvalidOperationException("injected intl fault")
                    : English,
                getNode: () => node,
                getRuntime: () => AppRuntimeState.Initial,
                dispatchRuntime: _ => { });
            fixture.WatchTask = coordinator.WatchAsync(node, fixture._cts.Token);
            // 订阅挂接为 ms 级；短候消订阅-先于-监听竞态的时序依赖。
            await Task.Delay(200);
            return fixture;
        }

        public async Task<HttpStatusCode> PrepareUploadAsync()
        {
            var body = "{\"info\":{\"alias\":\"FaultProbe\",\"version\":\"2.2\",\"deviceModel\":\"Probe\","
                + "\"deviceType\":\"desktop\",\"fingerprint\":\"" + _fingerprint + "\",\"port\":53317,"
                + "\"protocol\":\"http\",\"download\":false},\"files\":{\"f1\":{\"id\":\"f1\","
                + "\"fileName\":\"probe.txt\",\"size\":5,\"fileType\":\"text/plain\"}}}";
            for (var attempt = 0; ; attempt++)
            {
                try
                {
                    using var content = new StringContent(body, Encoding.UTF8, "application/json");
                    using var response = await _client.PostAsync("/api/localsend/v2/prepare-upload", content);
                    return response.StatusCode;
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
            try
            {
                await WatchTask;
            }
            catch (OperationCanceledException)
            {
            }
            _cts.Dispose();
            _client.Dispose();
            await _node.DisposeAsync();
            AppDiagnostics.DiagnosticRecorder = _previousRecorder;
            TrustedDeviceStore.FilePathOverride = null;
            AppSettingsStore.FilePathOverride = null;
            AppDiagnostics.LogDirectoryOverride = null;
            await _directory.DisposeAsync();
        }
    }
}