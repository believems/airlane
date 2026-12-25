using System.Net;
using AirLane.Services.Automation;
using AirLane.Services.Devices;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 自动链路（剪贴板/截图同步）对端 PIN 拒收行为矩阵（I1 作废＋I3 去抖）：
/// 保存值被拒先作废该设备 PIN 记忆（错值不再被后续携带）再节流通知——静默
/// 动作不弹模态窗（自动链路无 PIN 输入面）；同一目标指纹窗口期内只通知一次，
/// 任一发送成功后清除去抖键可再提醒；通知分类闸/母闸关闭时不发。真 node 对
/// HttpListener 假对端（401=PinRequired——请求带 pin 即 InvalidPin、204=
/// Completed 短路）驱动；信任设备档与设置档均重定向临时目录，不触碰真实用户
/// 数据。去抖占用态经探测调用观测（占用时 NotifyOnce 静默返回 false）。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class AutoPinRejectionTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [TestMethod]
    public async Task ClipboardPinRejectionNotifiesOncePerDeviceUntilASuccessResets()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        // 同设备两次被拒：窗口期内只通知一次（去抖键保持占用）。
        await fixture.SendClipboardAsync(fingerprint, NoPin);
        Assert.IsTrue(fixture.NoticeKeyOccupied(fingerprint), "首次被拒后去抖键被占用（通知已发）。");
        await fixture.SendClipboardAsync(fingerprint, NoPin);
        Assert.IsTrue(fixture.NoticeKeyOccupied(fingerprint), "同设备第二次被拒窗口期内静默（键仍占用）。");

        // 任一发送成功（I3）：清除该设备去抖键，下次被拒可再提醒。
        fixture.Peer.RespondToPin = static _ => 204;
        await fixture.SendClipboardAsync(fingerprint, NoPin);
        Assert.IsFalse(fixture.NoticeKeyOccupied(fingerprint), "成功发送清除去抖键，下次被拒可再提醒。");
    }

    [TestMethod]
    public async Task PinRejectionNoticeCountsIndependentlyPerDeviceFingerprint()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        var first = $"TEST-{Guid.NewGuid():N}";
        var second = $"TEST-{Guid.NewGuid():N}";

        await fixture.SendClipboardAsync(first, NoPin);
        await fixture.SendClipboardAsync(second, NoPin);

        Assert.IsTrue(fixture.NoticeKeyOccupied(first), "异设备各自占用去抖键。");
        Assert.IsTrue(fixture.NoticeKeyOccupied(second), "异设备各自占用去抖键。");
    }

    [TestMethod]
    public async Task ClipboardSyncCategoryGateSuppressesThePinRejectionNotice()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        // 分类闸关（剪贴板同步分类）：不发——去抖键未被占用证明 NotifyOnce 未被调。
        AppSettingsStore.Save(AppSettings.Default with { NotificationsClipboardSyncEnabled = false });
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        await fixture.SendClipboardAsync(fingerprint, NoPin);

        Assert.IsFalse(fixture.NoticeKeyOccupied(fingerprint), "分类闸关时不发通知（键未占用）。");
    }

    [TestMethod]
    public async Task NotificationMasterGateSuppressesThePinRejectionNotice()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        // 母闸关（全分类关）：不发。
        AppSettingsStore.Save(AppSettings.Default with { NotificationsEnabled = false });
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        await fixture.SendClipboardAsync(fingerprint, NoPin);

        Assert.IsFalse(fixture.NoticeKeyOccupied(fingerprint), "母闸关时不发通知（键未占用）。");
    }

    [TestMethod]
    public async Task SavedClipboardPinRejectionInvalidatesMemoryAndNotifies()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.SetPin(fingerprint, "1111");

        // 保存值被拒（请求带 pin 的 401=InvalidPin）：作废该设备 PIN 记忆＋
        // 节流通知（保存值被拒口径）。不弹模态窗——自动链路无 PIN 输入面
        // （SendItemsToDeviceAsync 不构造任何 PIN 弹窗，静默终态）。
        await fixture.SendClipboardAsync(fingerprint, TrustedDeviceStore.GetPin);

        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "保存值被拒 ⇒ 作废（错值不再被后续携带）。");
        Assert.IsTrue(fixture.NoticeKeyOccupied(fingerprint), "作废后仍发节流通知（保存值被拒口径）。");
    }

    [TestMethod]
    public async Task UnconfiguredClipboardPinRejectionNotifiesWithoutInvalidation()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        // 未配置被拒（无 pin 的 401）：维持现状——通知发引导配置口径，无记忆可作废。
        await fixture.SendClipboardAsync(fingerprint, NoPin);

        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "未配置被拒无记忆可作废。");
        Assert.IsTrue(fixture.NoticeKeyOccupied(fingerprint), "未配置被拒仍发节流通知。");
    }

    [TestMethod]
    public async Task ScreenshotSavedPinRejectionInvalidatesMemoryAndNotifies()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        await fixture.RegisterPeerDeviceAsync(fingerprint);
        AppSettingsStore.Save(AppSettings.Default with
        {
            ScreenshotSyncEnabled = true,
            ScreenshotSyncTargetFingerprint = fingerprint,
        });
        TrustedDeviceStore.SetPin(fingerprint, "1111");

        // 截图链同规：保存值被拒先作废再节流通知（I1，与剪贴板链同语义）。
        await fixture.SendScreenshotAsync(fingerprint, TrustedDeviceStore.GetPin);

        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "截图链保存值被拒 ⇒ 同规作废。");
        Assert.IsTrue(fixture.NoticeKeyOccupied(fingerprint), "截图链作废后仍发节流通知。");
    }

    [TestMethod]
    public async Task ScreenshotSuccessResetsTheNoticeKeyForTheNextRejection()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        await fixture.RegisterPeerDeviceAsync(fingerprint);
        AppSettingsStore.Save(AppSettings.Default with
        {
            ScreenshotSyncEnabled = true,
            ScreenshotSyncTargetFingerprint = fingerprint,
        });

        await fixture.SendScreenshotAsync(fingerprint, NoPin);
        Assert.IsTrue(fixture.NoticeKeyOccupied(fingerprint), "截图链首次被拒占用去抖键。");

        fixture.Peer.RespondToPin = static _ => 204;
        await fixture.SendScreenshotAsync(fingerprint, NoPin);
        Assert.IsFalse(fixture.NoticeKeyOccupied(fingerprint), "截图链发送成功清除去抖键（I3）。");
    }

    private static string? NoPin(string fingerprint) => null;

    /// <summary>
    /// 发送结局观测（退避闸记账数据源，对齐 macOS dad7559）：401 拒收按未
    /// 完成收口（false），204 短路按完成收口（true）。
    /// </summary>
    [TestMethod]
    public async Task ClipboardSendOutcomeReflectsThePeerDecision()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        Assert.IsFalse(await fixture.SendClipboardAsync(fingerprint, NoPin),
            "对端 401（PinRequired）按未完成收口——退避闸按失败记账。");

        fixture.Peer.RespondToPin = static _ => 204;
        Assert.IsTrue(await fixture.SendClipboardAsync(fingerprint, NoPin),
            "对端 204 按完成收口——退避闸按成功记账。");
    }

    /// <summary>
    /// 截图链目标级退避（对齐 macOS）：连续失败达阈值的目标暂停自动发送，
    /// 不再触达对端；手动发送（退避闸 Reset）后恢复触达。
    /// </summary>
    [TestMethod]
    public async Task SuppressedScreenshotTargetIsNotContactedUntilManualReset()
    {
        await using var fixture = await AutoPinPeerFixture.CreateAsync();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        await fixture.RegisterPeerDeviceAsync(fingerprint);
        AppSettingsStore.Save(AppSettings.Default with
        {
            ScreenshotSyncEnabled = true,
            ScreenshotSyncTargetFingerprint = fingerprint,
        });

        // 线通证明：带保存 PIN 的首次发送到达对端（prepare-upload 的 pin 查询
        // 参数被记录）；对端 401 → InvalidPin → 保存值作废＋退避闸记失败一次。
        TrustedDeviceStore.SetPin(fingerprint, "1111");
        await fixture.SendScreenshotAsync(fingerprint, TrustedDeviceStore.GetPin);
        Assert.AreEqual("1111", fixture.Peer.LastPin, "未暂停时截图发送触达对端。");

        // 补足连续失败至阈值：自动发送跳过，对端不再被触达。
        AutoSyncBackoffGate.RecordFailure(fingerprint);
        AutoSyncBackoffGate.RecordFailure(fingerprint);
        Assert.IsTrue(AutoSyncBackoffGate.IsSuppressed(fingerprint));
        await fixture.SendScreenshotAsync(fingerprint, TrustedDeviceStore.GetPin);
        Assert.AreEqual("1111", fixture.Peer.LastPin, "暂停中的目标不再触达对端（LastPin 未被覆写）。");

        // 手动发送（退避闸解除）后恢复触达。
        AutoSyncBackoffGate.Reset(fingerprint);
        await fixture.SendScreenshotAsync(fingerprint, NoPin);
        Assert.IsNull(fixture.Peer.LastPin, "手动解除后恢复自动发送：本轮无 pin 携带触达对端。");
    }

    /// <summary>
    /// 自动链路驱动宿主：真 node（临时目录、随机口、纯 HTTP）对共享假对端
    /// <see cref="PinHttpPeer"/>；剪贴板链直发（设备手工构造，不经发现/注册）、
    /// 截图链经 register 注册命中目标解析。出站队列经共享实例（K 全局约束），
    /// 驱动后轮询回空闲即 work 收尾。
    /// </summary>
    private sealed class AutoPinPeerFixture : IAsyncDisposable
    {
        private readonly TemporaryDirectory _directory;
        private readonly PinHttpPeer _peer;
        private readonly LocalSendNode _node;

        private AutoPinPeerFixture(TemporaryDirectory directory, PinHttpPeer peer, LocalSendNode node)
        {
            _directory = directory;
            _peer = peer;
            _node = node;
        }

        public PinHttpPeer Peer => _peer;

        public static async Task<AutoPinPeerFixture> CreateAsync()
        {
            var directory = new TemporaryDirectory();
            TrustedDeviceStore.FilePathOverride = Path.Combine(directory.Path, "trusted-devices.json");
            AppSettingsStore.FilePathOverride = Path.Combine(directory.Path, "settings.json");
            AppDiagnostics.LogDirectoryOverride = Path.Combine(directory.Path, "logs");

            var peer = new PinHttpPeer();
            peer.Start();
            // node 意图口占位：释放点紧贴 StartAsync（消「先取号后使用」的跨语句窗口）。
            var nodePort = TcpPortLease.Take();
            var node = new LocalSendNode(new LocalSendOptions
            {
                Alias = "Auto sync sender",
                DataDirectory = Path.Combine(directory.Path, "node"),
                DownloadDirectory = Path.Combine(directory.Path, "downloads"),
                Port = nodePort.Port,
                EnableHttps = false,
            });
            var fixture = new AutoPinPeerFixture(directory, peer, node);
            nodePort.Release();
            using var startup = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            await node.StartAsync(startup.Token);
            return fixture;
        }

        /// <summary>剪贴板链驱动：直接调静默发送编排（与 WatchAsync 生产路径同一方法），返回会话是否完成。</summary>
        public async Task<bool> SendClipboardAsync(string fingerprint, Func<string, string?> getDevicePin)
        {
            var completed = await AutoClipboardSync.SendItemsToDeviceAsync(
                _node,
                Device(fingerprint, PeerEndpoint()),
                (SendItem[])[new SendTextItem("auto sync payload")],
                verifyChecksums: false,
                CancellationToken.None,
                getDevicePin,
                () => English);
            await WaitOutgoingQueueIdleAsync();
            return completed;
        }

        /// <summary>截图链驱动：目标解析命中注册设备（单目标唯一指纹）。</summary>
        public async Task SendScreenshotAsync(string fingerprint, Func<string, string?> getDevicePin)
        {
            var coordinator = new AutoScreenshotSync(
                isTrustedFingerprint: static _ => true,
                getDevicePin: getDevicePin,
                getIntl: () => English);
            var path = Path.Combine(_directory.Path, "screenshot.png");
            await File.WriteAllTextAsync(path, "fake png payload");
            await coordinator.SendScreenshotAsync(_node, path, CancellationToken.None);
        }

        /// <summary>register 假对端设备（截图链目标解析需要设备在 node 设备表中）。</summary>
        public async Task RegisterPeerDeviceAsync(string fingerprint) =>
            await _node.AddKnownDeviceAsync(PeerEndpoint(), fingerprint, CancellationToken.None);

        /// <summary>去抖键占用探测：占用时 NotifyOnce 静默返回 false（通知未发）。</summary>
        public bool NoticeKeyOccupied(string fingerprint) =>
            !PeerPinNotice.NotifyOnce(() => English, fingerprint, "Probe", savedPinRejected: false);

        /// <summary>假对端 LocalSend 端点（回环 HTTP）。</summary>
        private DeviceEndpoint PeerEndpoint() => new(_peer.Address, _peer.Port, LocalSendProtocol.Http);

        private static LocalSendDevice Device(string fingerprint, DeviceEndpoint endpoint) => new(
            "Pin peer", "2.2", null, LocalSendDeviceType.Desktop, fingerprint,
            SupportsDownload: false,
            (DeviceEndpoint[])[endpoint],
            DateTimeOffset.Now);

        private static async Task WaitOutgoingQueueIdleAsync()
        {
            var deadline = DateTime.UtcNow.AddSeconds(10);
            while (!OutgoingTransferQueue.Shared.IsIdle && DateTime.UtcNow < deadline)
                await Task.Delay(25);
            Assert.IsTrue(OutgoingTransferQueue.Shared.IsIdle, "出站队列应在超时前回到空闲。");
        }

        public async ValueTask DisposeAsync()
        {
            await _node.DisposeAsync();
            _peer.Dispose();
            TrustedDeviceStore.FilePathOverride = null;
            AppSettingsStore.FilePathOverride = null;
            AppDiagnostics.LogDirectoryOverride = null;
            _directory.Dispose();
        }
    }
}
