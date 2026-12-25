using AirLane.Services.Automation;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 自动同步目标级退避闸（对齐 macOS AutoSyncBackoffGate 语义）：阈值前放行、
/// 达阈值暂停、键间独立、成功打断连续链、手动解除。键用测试内唯一指纹——
/// 闸为进程级静态，唯一键保证测试间零污染（AutoPinRejectionTests 同先例）。
/// </summary>
[TestClass]
public sealed class AutoSyncBackoffGateTests
{
    private static string Fingerprint() => $"BK-{Guid.NewGuid():N}";

    [TestMethod]
    public void FailuresBelowTheThresholdKeepTheTargetEligible()
    {
        var fingerprint = Fingerprint();
        AutoSyncBackoffGate.RecordFailure(fingerprint);
        AutoSyncBackoffGate.RecordFailure(fingerprint);

        Assert.IsFalse(AutoSyncBackoffGate.IsSuppressed(fingerprint),
            "连续失败未达阈值 3 时不暂停：自动同步照常尝试。");
    }

    [TestMethod]
    public void ReachingTheThresholdSuppressesTheTarget()
    {
        var fingerprint = Fingerprint();
        for (var i = 0; i < 3; i++)
            AutoSyncBackoffGate.RecordFailure(fingerprint);

        Assert.IsTrue(AutoSyncBackoffGate.IsSuppressed(fingerprint),
            "同目标连续失败达 3 次即暂停自动同步。");
    }

    [TestMethod]
    public void KeysAreSuppressedIndependently()
    {
        var first = Fingerprint();
        var second = Fingerprint();
        for (var i = 0; i < 3; i++)
            AutoSyncBackoffGate.RecordFailure(first);

        Assert.IsTrue(AutoSyncBackoffGate.IsSuppressed(first));
        Assert.IsFalse(AutoSyncBackoffGate.IsSuppressed(second),
            "退避键按指纹独立：A 暂停不影响 B。");
    }

    [TestMethod]
    public void SuccessClearsTheConsecutiveFailureChain()
    {
        var fingerprint = Fingerprint();
        AutoSyncBackoffGate.RecordFailure(fingerprint);
        AutoSyncBackoffGate.RecordFailure(fingerprint);
        AutoSyncBackoffGate.RecordSuccess(fingerprint);

        AutoSyncBackoffGate.RecordFailure(fingerprint);
        AutoSyncBackoffGate.RecordFailure(fingerprint);

        Assert.IsFalse(AutoSyncBackoffGate.IsSuppressed(fingerprint),
            "成功打断连续失败链（计数归零）：重新累计两次仍未达阈值。");
    }

    [TestMethod]
    public void ManualResetReleasesTheSuppressedTarget()
    {
        var fingerprint = Fingerprint();
        for (var i = 0; i < 3; i++)
            AutoSyncBackoffGate.RecordFailure(fingerprint);
        Assert.IsTrue(AutoSyncBackoffGate.IsSuppressed(fingerprint));

        AutoSyncBackoffGate.Reset(fingerprint);

        Assert.IsFalse(AutoSyncBackoffGate.IsSuppressed(fingerprint),
            "手动发送解除暂停：自动同步恢复尝试。");
    }

    [TestMethod]
    public void RecordSuccessReleasesASuppressedTarget()
    {
        var fingerprint = Fingerprint();
        for (var i = 0; i < 3; i++)
            AutoSyncBackoffGate.RecordFailure(fingerprint);
        Assert.IsTrue(AutoSyncBackoffGate.IsSuppressed(fingerprint));

        AutoSyncBackoffGate.RecordSuccess(fingerprint);

        Assert.IsFalse(AutoSyncBackoffGate.IsSuppressed(fingerprint),
            "成功记账覆盖暂停态（与 macOS recordSuccess 同语义）。");
    }

    [TestMethod]
    public void ResetOfAnUnknownKeyIsANoOp()
    {
        var fingerprint = Fingerprint();

        AutoSyncBackoffGate.Reset(fingerprint);

        Assert.IsFalse(AutoSyncBackoffGate.IsSuppressed(fingerprint),
            "未知键 reset 幂等，无副作用。");
    }
}
