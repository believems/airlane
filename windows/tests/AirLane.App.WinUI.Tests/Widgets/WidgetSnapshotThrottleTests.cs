using System.Text.Json;
using AirLane.Hooks.LocalSendNode;
using AirLane.Services.Platform;
using AirLane.Services.Widgets;
using AirLane.TestSupport;
using LocalSendDotNet;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// Widget 快照写盘节流契约：高频进度 tick 合并（首帧立即、窗口内合并、
/// 窗口到期尾随 flush 落最新帧）；Stop 终态强制 flush 落终帧不丢；出站
/// 终态帧立即落盘。测试经临时目录+节流窗收紧，不触碰真实用户数据。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class WidgetSnapshotThrottleTests
{
    private TemporaryDirectory? _directory;
    private TimeSpan _window;

    [TestInitialize]
    public void SetUp()
    {
        _directory = new TemporaryDirectory();
        _window = WidgetAppHost.SnapshotFlushWindow;
        WidgetAppHost.SnapshotDirectoryOverride = _directory.Path;
        WidgetAppHost.SnapshotFlushWindow = TimeSpan.FromMilliseconds(5000);
        AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
        WidgetAppHost.ResetSnapshotWriteTracking();
    }

    [TestCleanup]
    public void TearDown()
    {
        // 未收尾的 Start（断言失败中途退出）在此兜底释放句柄；Stop 幂等。
        WidgetAppHost.Stop();
        WidgetAppHost.ResetSnapshotWriteTracking();
        WidgetAppHost.SnapshotFlushWindow = _window;
        WidgetAppHost.SnapshotDirectoryOverride = null;
        AppDiagnostics.LogDirectoryOverride = null;
        _directory?.Dispose();
    }

    private string SnapshotPath => Path.Combine(_directory!.Path, WidgetAppHost.SnapshotFileName);

    private static void Tick(AppRuntimeState runtime, bool serverDesired = true) =>
        WidgetAppHost.Update(runtime, AppSettings.Default, outgoing: null, serverDesired);

    private WidgetSnapshotFile ReadSnapshot()
    {
        Assert.IsTrue(File.Exists(SnapshotPath), "快照文件应存在。");
        return JsonSerializer.Deserialize(File.ReadAllText(SnapshotPath), WidgetHostJsonContext.Default.WidgetSnapshotFile)!;
    }

    [TestMethod]
    public void HighFrequencyTicksCoalesceIntoAFewWrites()
    {
        for (var i = 0; i < 30; i++)
            Tick(AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Running });

        Assert.AreEqual(
            1,
            WidgetAppHost.SnapshotDiskWrites,
            "首帧立即落盘，节流窗内的 30 次 tick 合并不再逐次写盘。");
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task TrailingFlushWritesTheLatestFrameAfterTheWindow()
    {
        WidgetAppHost.SnapshotFlushWindow = TimeSpan.FromMilliseconds(60);

        Tick(AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Stopped });
        Assert.AreEqual(1, WidgetAppHost.SnapshotDiskWrites, "首帧立即落盘。");
        Assert.IsFalse(ReadSnapshot().ServerRunning, "首帧为未运行态。");

        // 高频 tick 全落在首帧后的节流窗内：合并为一次尾随 flush。
        for (var i = 0; i < 20; i++)
            Tick(AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Running });

        await Task.Delay(600);
        Assert.AreEqual(
            2,
            WidgetAppHost.SnapshotDiskWrites,
            "窗内 20 次 tick 合并为一次尾随写盘。");
        Assert.IsTrue(ReadSnapshot().ServerRunning, "尾随 flush 落的是最新帧而非首帧。");
    }

    [TestMethod]
    public void StopForcesAFlushOfTheFinalState()
    {
        // Stop 的终态 flush 只在已启动生命周期内生效（未 Start 时 Stop 为 no-op）。
        WidgetAppHost.Start();
        WidgetAppHost.ResetSnapshotWriteTracking();

        Tick(AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Running });
        Assert.AreEqual(1, WidgetAppHost.SnapshotDiskWrites, "首帧立即落盘。");

        // 窗内高频 tick 全部合并挂起（节流窗 5000ms 不放行）。
        for (var i = 0; i < 20; i++)
            Tick(AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Running });
        Assert.AreEqual(1, WidgetAppHost.SnapshotDiskWrites, "窗内 tick 合并挂起。");

        WidgetAppHost.Stop();

        Assert.AreEqual(2, WidgetAppHost.SnapshotDiskWrites, "Stop 终态强制 flush，合并挂起收敛为一次写盘。");
        Assert.IsFalse(ReadSnapshot().ServerRunning, "末帧是 Stop 终态而非节流前的首帧。");
    }

    [TestMethod]
    public void FinishedOutgoingTransferFrameFlushesImmediately()
    {
        var receiver = new LocalSendDevice(
            "Mac", "2.2", null, LocalSendDeviceType.Desktop, "ABC123", false, [], DateTimeOffset.UnixEpoch);
        var transfer = new OutgoingTransferSnapshot(
            null, receiver, "photos.zip", TransferState.Transferring, 50, 100, "Sending", static () => { });
        var running = AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Running };

        // 首帧：出站进行中（快照带传输行）。
        WidgetAppHost.Update(running, AppSettings.Default, new OutgoingTransferViewState.Pending(transfer), serverDesired: true);
        Assert.AreEqual(1, WidgetAppHost.SnapshotDiskWrites, "首帧立即落盘。");

        // 窗内高频进度 tick：合并挂起，不逐次写盘。
        for (var i = 0; i < 10; i++)
            WidgetAppHost.Update(
                running,
                AppSettings.Default,
                new OutgoingTransferViewState.Pending(transfer with { BytesTransferred = 50 + i }),
                serverDesired: true);

        // 出站终态帧：立即落盘并清传输行，不等节流窗（末帧不丢）。
        WidgetAppHost.Update(
            running,
            AppSettings.Default,
            new OutgoingTransferViewState.Finished(transfer with { BytesTransferred = 100, State = TransferState.Completed }, IsError: false),
            serverDesired: true);

        Assert.AreEqual(2, WidgetAppHost.SnapshotDiskWrites, "窗内 tick 合并后，出站终态帧强制立即落盘。");
        Assert.IsNull(ReadSnapshot().Transfer, "终态帧已清快照传输行，不停留在窗前的进行中帧。");
    }

    /// <summary>
    /// 死锁回归（锁内 Timer.Dispose 防御）：forceFlush 收敛路径（终态帧/
    /// Stop）与节流尾随 flush 的 Timer 回调两路并发，须在限时内全部完成
    /// （Timer 回调等 WriteGate 时 force 线程不得在锁内 Dispose 阻塞等回调）。
    /// </summary>
    [TestMethod]
    [Timeout(30_000)]
    public async Task ForcedFlushesConcurrentWithTimerFlushesNeverDeadlock()
    {
        WidgetAppHost.SnapshotFlushWindow = TimeSpan.FromMilliseconds(30);
        var receiver = new LocalSendDevice(
            "Mac", "2.2", null, LocalSendDeviceType.Desktop, "ABC123", false, [], DateTimeOffset.UnixEpoch);
        var transfer = new OutgoingTransferSnapshot(
            null, receiver, "photos.zip", TransferState.Transferring, 50, 100, "Sending", static () => { });
        var running = AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Running };
        WidgetAppHost.Update(running, AppSettings.Default, new OutgoingTransferViewState.Pending(transfer), serverDesired: true);

        // 两路并发 3 秒：高频 tick（挂起尾随 flush → Timer 回调 FlushPendingSnapshot）
        // 与高频终态帧（forceFlush → CancelPendingSnapshotFlush 的 Timer 收敛）。
        using var cancel = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        var ticking = Task.Run(() =>
        {
            while (!cancel.IsCancellationRequested)
                WidgetAppHost.Update(running, AppSettings.Default, new OutgoingTransferViewState.Pending(transfer), serverDesired: true);
        });
        var forcing = Task.Run(() =>
        {
            while (!cancel.IsCancellationRequested)
                WidgetAppHost.Update(
                    running,
                    AppSettings.Default,
                    new OutgoingTransferViewState.Finished(transfer with { State = TransferState.Completed, BytesTransferred = 100 }, IsError: false),
                    serverDesired: true);
        });

        // 挂死形态：任一循环不退出 → WhenAll 超时失败（20 秒余量远大于 3 秒窗）。
        await Task.WhenAll(ticking, forcing).WaitAsync(TimeSpan.FromSeconds(20));
        Assert.IsTrue(WidgetAppHost.SnapshotDiskWrites > 1, "并发期间快照持续写盘（合并正确性不因并发漂移）。");
    }
}
