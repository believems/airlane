using AirLane.Windowing;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 托盘浮层展示序列的有界重试守卫：原生/合成器瞬态失败（如睡眠恢复后窗口
/// 可见化抛 COMException）不得让浮层无声滞留隐藏态——每次失败留痕、序列整体
/// 重跑、至多 ShowAttempts 次，末次仍败留痕后上抛。纯委托入参无头可测；真实
/// 窗口可见化（ReactorWindow.Show）依赖 WinUI 桌面环境，不在无头面覆盖。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class TrayFlyoutShowGuardTests
{
    [TestMethod]
    public void FirstTrySucceeds_NoFailureReported()
    {
        var runs = 0;
        var reported = new List<int>();
        TrayFlyoutHost.RunShowGuarded(
            () => runs++,
            (_, attempt) => reported.Add(attempt),
            TrayFlyoutHost.ShowAttempts);
        Assert.AreEqual(1, runs, "首次成功只跑一次序列。");
        Assert.AreEqual(0, reported.Count, "成功路径零留痕。");
    }

    [TestMethod]
    public void TransientFailureThenSuccess_ReportsAndRetries()
    {
        var runs = 0;
        var reported = new List<int>();
        var retries = 0;
        TrayFlyoutHost.RunShowGuarded(
            () =>
            {
                runs++;
                if (runs == 1)
                    throw new InvalidOperationException("transient show failure");
            },
            (_, attempt) => reported.Add(attempt),
            TrayFlyoutHost.ShowAttempts,
            () => retries++);
        Assert.AreEqual(2, runs, "首次失败后重跑序列并成功。");
        CollectionAssert.AreEqual(new[] { 1 }, reported, "首次失败留痕一次（尝试序号 1）。");
        Assert.AreEqual(1, retries, "重试前让步恰好一次。");
    }

    [TestMethod]
    public void PersistentFailure_ReportsEachAttemptThenRethrows()
    {
        var runs = 0;
        var reported = new List<int>();
        var retries = 0;
        var thrown = Assert.ThrowsExactly<InvalidOperationException>(() =>
            TrayFlyoutHost.RunShowGuarded(
                () =>
                {
                    runs++;
                    throw new InvalidOperationException("persistent show failure");
                },
                (_, attempt) => reported.Add(attempt),
                TrayFlyoutHost.ShowAttempts,
                () => retries++));
        Assert.AreEqual("persistent show failure", thrown.Message, "末次失败上抛原异常。");
        Assert.AreEqual(TrayFlyoutHost.ShowAttempts, runs, "序列跑满有界次数。");
        CollectionAssert.AreEqual(
            Enumerable.Range(1, TrayFlyoutHost.ShowAttempts).ToArray(),
            reported,
            "每次失败均留痕（不再无声）。");
        Assert.AreEqual(TrayFlyoutHost.ShowAttempts - 1, retries, "末次失败不再让步重试。");
    }

    [TestMethod]
    public void RetryRecoversOnLastAttempt_NoRethrow()
    {
        var runs = 0;
        var reported = new List<int>();
        TrayFlyoutHost.RunShowGuarded(
            () =>
            {
                runs++;
                if (runs < TrayFlyoutHost.ShowAttempts)
                    throw new InvalidOperationException("transient show failure");
            },
            (_, attempt) => reported.Add(attempt),
            TrayFlyoutHost.ShowAttempts);
        Assert.AreEqual(TrayFlyoutHost.ShowAttempts, runs, "末次尝试恢复成功。");
        Assert.AreEqual(TrayFlyoutHost.ShowAttempts - 1, reported.Count, "恢复前的失败逐次留痕。");
    }
}
