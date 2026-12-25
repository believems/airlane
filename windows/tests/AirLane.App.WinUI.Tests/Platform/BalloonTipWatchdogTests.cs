using System.Runtime.InteropServices;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using AirLane.Services.Activation;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 气球临时图标看门狗兜底的契约：结束回调可能被 shell 吞掉（安静时段、
/// 专注助手等），NIM_MODIFY 失败气球未发出时回调永不到来——代际相符的
/// 看门狗到期必须移除临时图标（残留有界）；气球结束回调提前移除且看门狗
/// 不再介入；连续 show 以代际重置看门狗，到期移除的是当前图标。测试宿主
/// 不引导 Reactor（ReactorApp.UIDispatcher 为 null），TryShow 无法端到端
/// 驱动；此处在有消息泵的 UI 线程直驱 ShowCore，抑制 NIM_MODIFY 复现
/// 「图标在、气球无、回调无」的残留现场，合成 WM_TIMER/WM_APP 自证真实
/// wndproc 决策与 Shell_NotifyIconW 移除（WmDropFilesTarget 同款合成消息
/// 口径）。真实气球全链路（shell 展示与回调吞没）候常驻运行时验证。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed partial class BalloonTipWatchdogTests
{
    private const uint WmApp = 0x8000;
    private const uint WmTimer = 0x0113;
    private const uint NinBalloonHide = 0x0403;
    private const uint NinBalloonTimeout = 0x0404;
    private const uint NinBalloonUserClick = 0x0405;

    private List<string> _diagnostics = [];

    [TestInitialize]
    public void SetUp()
    {
        _diagnostics = [];
        AppDiagnostics.DiagnosticRecorder = (_, message) => _diagnostics.Add(message);
        // 抑制 NIM_MODIFY：不发真实气球，避免真实结束回调跨测试干扰；
        // 残留现场与「图标在、气球无、回调永不到来」等价。
        BalloonTipService.SuppressBalloonForTests = true;
    }

    [TestCleanup]
    public void TearDown()
    {
        BalloonTipService.SuppressBalloonForTests = false;
        AppDiagnostics.DiagnosticRecorder = null;
    }

    /// <summary>
    /// 核心残留现场：图标已加入而结束回调永不到来（被 shell 吞掉，或
    /// NIM_MODIFY 失败气球未发出）——看门狗到期兜底移除，诊断锚定移除
    /// 走的是看门狗路径而非结束回调路径。
    /// </summary>
    [UITestMethod]
    public async Task WatchdogExpiryRemovesIconWhenBalloonEndCallbackNeverArrives()
    {
        try
        {
            BalloonTipService.ShowCore("AirLane watchdog", "Synthetic expiry self-test.");
            Assert.IsTrue(BalloonTipService.IconAddedForTests, "NIM_ADD 成功：临时图标在通知区。");
            var window = BalloonTipService.WindowForTests;
            Assert.AreNotEqual(nint.Zero, window, "气泡窗口已创建。");

            // 合成看门狗到期：此前无任何气球结束回调到达。
            _ = PostMessage(window, WmTimer, (nint)BalloonTipService.WatchdogTimerId, 0);
            await UntilAsync(() => !BalloonTipService.IconAddedForTests);
            Assert.IsTrue(
                _diagnostics.Any(message => message.Contains("watchdog", StringComparison.OrdinalIgnoreCase)),
                "移除走看门狗兜底路径（诊断锚）。");
        }
        finally
        {
            await CleanupAsync();
        }
    }

    /// <summary>
    /// 结束回调提前移除契约：三类结束通知（隐藏/超时/点击）均经回调路径
    /// 移除图标且看门狗不介入；回调停表后的游离到期是无害 no-op（图标
    /// 保持移除、服务仍可用、不落看门狗锚——KillTimer 不移除已入队列的
    /// WM_TIMER，锚是装机复验判据，不得假阳性）。
    /// </summary>
    [UITestMethod]
    public async Task BalloonEndCallbacksRemoveIconAndLeaveWatchdogInert()
    {
        try
        {
            foreach (var notification in new[] { NinBalloonHide, NinBalloonTimeout, NinBalloonUserClick })
            {
                _diagnostics.Clear();
                BalloonTipService.ShowCore("AirLane watchdog", $"Callback 0x{notification:X4} self-test.");
                Assert.IsTrue(BalloonTipService.IconAddedForTests, "临时图标已加入。");
                var window = BalloonTipService.WindowForTests;

                _ = PostMessage(window, WmApp, (nint)BalloonTipService.TrayIconId, (nint)notification);
                await UntilAsync(() => !BalloonTipService.IconAddedForTests);
                Assert.IsFalse(
                    _diagnostics.Any(message => message.Contains("watchdog", StringComparison.OrdinalIgnoreCase)),
                    $"NIN 0x{notification:X4}：移除走结束回调路径，看门狗未介入。");

                // 回调已停表：游离到期不重加图标、不破坏后续 show、不落看门狗锚。
                _ = PostMessage(window, WmTimer, (nint)BalloonTipService.WatchdogTimerId, 0);
                await Task.Delay(100);
                Assert.IsFalse(BalloonTipService.IconAddedForTests, "游离到期后图标保持移除。");
                Assert.IsFalse(
                    _diagnostics.Any(message => message.Contains("watchdog", StringComparison.OrdinalIgnoreCase)),
                    "回调已删后的游离到期不得落看门狗锚（装机复验判据不得假阳性）。");
            }
        }
        finally
        {
            await CleanupAsync();
        }
    }

    /// <summary>
    /// 连续 show 的代际重置：第一条气球未结束即来第二条——代际递增、
    /// 看门狗随新代际重置，到期移除的是当前图标（武装未捕获新代际则
    /// 守卫会拒绝移除，本测试即失败）。
    /// </summary>
    [UITestMethod]
    public async Task ConsecutiveShowsRearmWatchdogForTheCurrentGeneration()
    {
        try
        {
            BalloonTipService.ShowCore("AirLane watchdog", "First show.");
            Assert.IsTrue(BalloonTipService.IconAddedForTests, "首条 show 加入临时图标。");

            BalloonTipService.ShowCore("AirLane watchdog", "Second show.");
            Assert.IsTrue(BalloonTipService.IconAddedForTests, "连续 show 复用临时图标。");

            _ = PostMessage(
                BalloonTipService.WindowForTests, WmTimer, (nint)BalloonTipService.WatchdogTimerId, 0);
            await UntilAsync(() => !BalloonTipService.IconAddedForTests);
            Assert.IsTrue(
                _diagnostics.Any(message => message.Contains("watchdog", StringComparison.OrdinalIgnoreCase)),
                "代际相符的到期移除当前图标（重置武装捕获新代际）。");
        }
        finally
        {
            await CleanupAsync();
        }
    }

    /// <summary>
    /// 真实定时器有界残留（读数入报告）：无气球、无合成消息，唯一移除源
    /// 是真实 SetTimer 到期——图标在约 15s 看门狗上限内经真实消息泵移除。
    /// </summary>
    [UITestMethod]
    [Timeout(30_000)]
    public async Task RealWatchdogTimerBoundsIconLifetime()
    {
        try
        {
            BalloonTipService.ShowCore("AirLane watchdog", "Real timer expiry self-test.");
            Assert.IsTrue(BalloonTipService.IconAddedForTests, "临时图标已加入。");

            await Task.Delay(500);
            Assert.IsTrue(BalloonTipService.IconAddedForTests, "到期前图标保持（无其他移除源）。");

            var started = DateTime.UtcNow;
            await UntilAsync(() => !BalloonTipService.IconAddedForTests, TimeSpan.FromSeconds(18));
            var elapsed = DateTime.UtcNow - started;
            Assert.IsTrue(
                elapsed.TotalSeconds >= 14,
                $"移除发生在约 15s 的看门狗到期（实际 {elapsed.TotalSeconds:F1}s）。");
            Assert.IsTrue(
                _diagnostics.Any(message => message.Contains("watchdog", StringComparison.OrdinalIgnoreCase)),
                "真实到期走看门狗兜底路径。");
        }
        finally
        {
            await CleanupAsync();
        }
    }

    /// <summary>
    /// 代际守卫真值表：移除判定是相等契约——任何不一致都拒绝移除，
    /// 旧武装的到期不得误删新气球的图标。
    /// </summary>
    [TestMethod]
    [TestCategory("Unit")]
    public void WatchdogRemovalDecisionRequiresMatchingGeneration()
    {
        Assert.IsTrue(BalloonTipService.WatchdogShouldRemove(7, 7), "代际一致：到期移除。");
        Assert.IsFalse(BalloonTipService.WatchdogShouldRemove(6, 7), "旧武装代际：不得误删新气球图标。");
        Assert.IsFalse(BalloonTipService.WatchdogShouldRemove(8, 7), "守卫是相等契约：任何不一致均拒绝移除。");
    }

    /// <summary>兜底移除：断言失败也不把临时图标留在通知区（走真实结束回调路径）。</summary>
    private static async Task CleanupAsync()
    {
        var window = BalloonTipService.WindowForTests;
        if (window == nint.Zero || !BalloonTipService.IconAddedForTests)
            return;

        _ = PostMessage(window, WmApp, (nint)BalloonTipService.TrayIconId, (nint)NinBalloonHide);
        await UntilAsync(() => !BalloonTipService.IconAddedForTests);
    }

    private static async Task UntilAsync(Func<bool> condition, TimeSpan? timeout = null)
    {
        var deadline = DateTime.UtcNow + (timeout ?? TimeSpan.FromSeconds(10));
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the balloon tray icon state to change.");
            await Task.Delay(25);
        }
    }

    [LibraryImport("user32.dll", EntryPoint = "PostMessageW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool PostMessage(nint hWnd, uint message, nint wParam, nint lParam);
}
