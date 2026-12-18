using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 出站传输队列批（M3a 任务 19-20）：队列调度（K 并行/超限 queued/终态
/// 出队/取消分档）、多选批次编排（失败隔离/三态汇总/PIN 不阻断）、焦点行
/// 分流契约（前台→焦点、后台→仅列表、终态→焦点行清空）。
/// </summary>
[TestClass]
public sealed class OutgoingTransferQueueTests
{
    /// <summary>受控执行单元：启动门（TCS）让测试精确编排「进行中」窗口。</summary>
    private sealed class ControlledUnit
    {
        private readonly TaskCompletionSource _started = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly TaskCompletionSource _release = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task Started => _started.Task;
        public Task Release => _release.Task;
        public int Cancelled => _cancelled;
        public void MarkStarted() => _started.SetResult();

        public Func<Task> Work => async () =>
        {
            _started.SetResult();
            await _release.Task;
        };

        public Task CancelHandler() => Task.Run(() => Interlocked.Increment(ref _cancelled));
        private int _cancelled;

        public void Complete() => _release.SetResult();
    }

    private static LocalSendDevice Device(string alias) => new(
        alias,
        "2.2",
        Environment.MachineName,
        LocalSendDeviceType.Desktop,
        alias,
        true,
        (DeviceEndpoint[])[new DeviceEndpoint(System.Net.IPAddress.Loopback, 53317, LocalSendProtocol.Https)],
        DateTimeOffset.UtcNow);

    private static async Task UntilAsync(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow > deadline)
                Assert.Fail("Condition was not met within the timeout.");
            await Task.Delay(10);
        }
    }

    [TestMethod]
    public async Task QueueRunsAtMostKConcurrentSessionsAndQueuesTheRest()
    {
        var queue = new OutgoingTransferQueue(sessionLimit: 2);
        var units = Enumerable.Range(0, 4).Select(_ => new ControlledUnit()).ToArray();

        var tickets = units.Select(unit => queue.Submit(_ => unit.Work())).ToArray();
        await UntilAsync(() => units.Take(2).All(unit => unit.Started.IsCompleted));

        Assert.IsTrue(units.Skip(2).All(unit => !unit.Started.IsCompleted),
            "Beyond the K limit, units stay queued and are not started.");

        // 终态出队：第一个单元结束即出队下一个。
        units[0].Complete();
        await UntilAsync(() => units[2].Started.IsCompleted);
        Assert.IsFalse(units[3].Started.IsCompleted, "Only one queued unit starts per finished session.");

        units[1].Complete();
        units[2].Complete();
        await UntilAsync(() => units[3].Started.IsCompleted);
        units[3].Complete();
        await UntilAsync(() => queue.IsIdle);
    }

    [TestMethod]
    public async Task CancellingAQueuedUnitStaysLocalAndNeverRunsTheWork()
    {
        var queue = new OutgoingTransferQueue(sessionLimit: 1);
        var blocker = new ControlledUnit();
        var queued = new ControlledUnit();

        queue.Submit(_ => blocker.Work());
        var queuedTicket = queue.Submit(_ => queued.Work());
        await UntilAsync(() => blocker.Started.IsCompleted);

        // queued 分档取消：本地移除，不调 work、不调取消句柄（远端会话不存在）。
        var outcome = queue.Cancel(queuedTicket);
        Assert.AreEqual(OutgoingCancelOutcome.RemovedFromQueue, outcome);

        blocker.Complete();
        await UntilAsync(() => queue.IsIdle);
        Assert.IsFalse(queued.Started.IsCompleted, "A cancelled queued unit never starts.");
        Assert.AreEqual(0, queued.Cancelled, "The cancel handler (remote POST /cancel path) is never invoked.");
    }

    [TestMethod]
    public async Task CancellingAnInFlightUnitForwardsToTheRegisteredHandler()
    {
        var queue = new OutgoingTransferQueue(sessionLimit: 1);
        var unit = new ControlledUnit();
        var ticket = queue.Submit(_ => unit.Work());
        await UntilAsync(() => unit.Started.IsCompleted);

        // 进行中注册取消句柄（生产形态：本地 token 中断 + node 内部 POST /cancel）。
        queue.RegisterCancelHandler(ticket, unit.CancelHandler);
        var outcome = queue.Cancel(ticket);

        Assert.AreEqual(OutgoingCancelOutcome.ForwardedCancel, outcome);
        await UntilAsync(() => unit.Cancelled == 1);
        unit.Complete();
        await UntilAsync(() => queue.IsIdle);
    }

    [TestMethod]
    public async Task CancellingAnUnknownOrFinishedTicketReportsUnknown()
    {
        var queue = new OutgoingTransferQueue();
        var finished = new ControlledUnit();
        var ticket = queue.Submit(_ => finished.Work());
        await UntilAsync(() => finished.Started.IsCompleted);
        finished.Complete();
        await UntilAsync(() => queue.IsIdle);

        Assert.AreEqual(OutgoingCancelOutcome.Unknown, queue.Cancel(ticket), "终态后无从取消。");
        Assert.AreEqual(OutgoingCancelOutcome.Unknown, queue.Cancel(OutgoingQueueTicket.New()),
            "未知凭据无从取消。");
    }

    [TestMethod]
    public async Task CancelBeforeHandlerRegistrationExecutesItUponRegistration()
    {
        // 窄竞态（R2）：进行中取消先于句柄注册——记入 pending，注册即补执行，
        // 会话终态正常推进（不空转）。
        var queue = new OutgoingTransferQueue(sessionLimit: 1);
        var unit = new ControlledUnit();
        var registrationGate = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var ticket = queue.Submit(async session =>
        {
            unit.MarkStarted();
            await registrationGate.Task;
            queue.RegisterCancelHandler(session, unit.CancelHandler);
            await unit.Release;
        });

        await UntilAsync(() => unit.Started.IsCompleted);
        var outcome = queue.Cancel(ticket);
        Assert.AreEqual(OutgoingCancelOutcome.ForwardedCancel, outcome, "进行中无句柄仍报 ForwardedCancel（pending 记入）。");

        registrationGate.SetResult();
        await UntilAsync(() => unit.Cancelled == 1);
        unit.Complete();
        await UntilAsync(() => queue.IsIdle);
    }

    [TestMethod]
    public async Task BatchRunnerRunsTargetsConcurrentlyAndSummarizesThreeWays()
    {
        var devices = (LocalSendDevice[])[Device("A"), Device("B"), Device("C")];

        var inFlight = 0;
        var peakInFlight = 0;
        // 汇聚屏障：每台到达后等其余台也到达（三台同时进行，验证批次并发；
        // 会话级 K 约束由 startSession 内部的队列提交保证，批次编排不再占席位）。
        // 计数单调不减（不 Decrement）：先过的台若使计数回落，后到的台会永等超时。
        var outcome = await OutgoingBatchRunner.RunAsync(
            devices,
            async device =>
            {
                var current = Interlocked.Increment(ref inFlight);
                peakInFlight = Math.Max(peakInFlight, current);
                await UntilAsync(() => Volatile.Read(ref inFlight) >= devices.Length);
                return device.Alias switch
                {
                    "A" => new AirLane.Models.OutgoingTransferResult.Completed(Guid.NewGuid(), []),
                    "B" => new AirLane.Models.OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: false),
                    _ => new AirLane.Models.OutgoingTransferResult.RateLimited(Guid.NewGuid()),
                };
            },
            exception => exception.Message);

        // 多台并行：三台同时进行中。
        Assert.AreEqual(3, peakInFlight, "All three targets run concurrently.");

        // 三态汇总：1/3 成功且失败首因归类 PIN。
        Assert.AreEqual(BroadcastOutcomeKind.PartiallySucceeded, outcome.Kind);
        Assert.AreEqual(3, outcome.TotalCount);
        Assert.AreEqual(1, outcome.SucceededCount);
        Assert.AreEqual("pin", outcome.FirstError, "单台 PinRequired 按失败处理且不阻断其余台。");
    }

    [TestMethod]
    public async Task BatchRunnerIsolatesPerTargetFailures()
    {
        var devices = (LocalSendDevice[])[Device("A"), Device("B")];

        var outcome = await OutgoingBatchRunner.RunAsync(
            devices,
            device => device.Alias == "A"
                ? Task.FromResult<AirLane.Models.OutgoingTransferResult>(
                    new AirLane.Models.OutgoingTransferResult.Completed(Guid.NewGuid(), []))
                : throw new IOException("peer unreachable"),
            exception => exception.Message);

        // 单台执行器异常在批次内归类为该台失败，其余台照常完成。
        Assert.AreEqual(BroadcastOutcomeKind.PartiallySucceeded, outcome.Kind);
        Assert.AreEqual(1, outcome.SucceededCount);
        Assert.AreEqual("peer unreachable", outcome.FirstError);
    }

    /// <summary>首因为保存的 PIN 被拒（InvalidPin）：独立 pin-rejected 短码＋携带对端指纹/别名——批汇总补引导文案的判定输入。</summary>
    [TestMethod]
    public async Task BatchRunnerCarriesThePeerContextWhenTheFirstFailureIsARejectedPin()
    {
        var devices = (LocalSendDevice[])[Device("A"), Device("B")];

        var outcome = await OutgoingBatchRunner.RunAsync(
            devices,
            device => device.Alias == "A"
                ? Task.FromResult<AirLane.Models.OutgoingTransferResult>(
                    new AirLane.Models.OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: true))
                : Task.FromResult<AirLane.Models.OutgoingTransferResult>(
                    new AirLane.Models.OutgoingTransferResult.Completed(Guid.NewGuid(), [])),
            exception => exception.Message);

        Assert.AreEqual("pin-rejected", outcome.FirstError, "保存的 PIN 被拒独立成短码（普通 pin 需求仍是 pin）。");
        Assert.AreEqual("A", outcome.PinRejectedFingerprint, "对端指纹随首因携带（引导文案的库存 PIN 判定）。");
        Assert.AreEqual("A", outcome.PinRejectedAlias, "对端别名随首因携带（引导文案 {device} 槽位）。");
    }

    /// <summary>普通 PinRequired（对端要求 PIN，非被拒）：短码保持 pin，不携带引导文案上下文（弹窗当场重输路径）。</summary>
    [TestMethod]
    public async Task BatchRunnerKeepsThePlainPinShortCodeWithoutGuideContext()
    {
        var devices = (LocalSendDevice[])[Device("A")];

        var outcome = await OutgoingBatchRunner.RunAsync(
            devices,
            _ => Task.FromResult<AirLane.Models.OutgoingTransferResult>(
                new AirLane.Models.OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: false)),
            exception => exception.Message);

        Assert.AreEqual("pin", outcome.FirstError);
        Assert.IsNull(outcome.PinRejectedFingerprint);
        Assert.IsNull(outcome.PinRejectedAlias);
    }

    // ——— 任务 20：焦点行分流契约 ———

    [TestMethod]
    public void ForegroundSessionsOwnTheFocusRowAndBackgroundSessionsDoNot()
    {
        var tracker = new OutgoingTransferFocusTracker();
        var foreground = Guid.NewGuid();
        var background = Guid.NewGuid();

        tracker.MarkForeground(foreground);
        Assert.IsTrue(tracker.ShouldPublishToFocus(foreground), "前台触发的会话推 overlay 焦点行。");
        Assert.IsFalse(tracker.ShouldPublishToFocus(background), "后台会话不抢焦点行（仅列表区）。");
    }

    [TestMethod]
    public void ForegroundBatchHoldsFocusUntilEverySessionFinishes()
    {
        var tracker = new OutgoingTransferFocusTracker();
        var batch = new[] { Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid() };
        tracker.MarkForeground(batch);
        Assert.IsTrue(tracker.HasFocus);

        tracker.MarkFinished(batch[0]);
        Assert.IsTrue(tracker.HasFocus, "批次内逐台终态，未全部结束前焦点行不清空。");
        Assert.IsFalse(tracker.ShouldPublishToFocus(batch[0]), "已终态会话不再推焦点行。");

        tracker.MarkFinished(batch[1]);
        tracker.MarkFinished(batch[2]);
        Assert.IsFalse(tracker.HasFocus, "前台批次全部终态即焦点行清空。");
    }

    [TestMethod]
    public void NewForegroundOperationReplacesThePreviousFocus()
    {
        var tracker = new OutgoingTransferFocusTracker();
        var first = Guid.NewGuid();
        var second = Guid.NewGuid();
        tracker.MarkForeground(first);
        tracker.MarkForeground(second);

        Assert.IsFalse(tracker.ShouldPublishToFocus(first), "最后一次前台主动操作决定焦点行。");
        Assert.IsTrue(tracker.ShouldPublishToFocus(second));
    }

    [TestMethod]
    public void BackgroundSessionFinishNeverClearsTheForegroundFocus()
    {
        var tracker = new OutgoingTransferFocusTracker();
        var foreground = Guid.NewGuid();
        tracker.MarkForeground(foreground);

        var background = Guid.NewGuid();
        tracker.MarkFinished(background);
        Assert.IsTrue(tracker.HasFocus, "后台会话终态不影响前台焦点行。");
    }
}
