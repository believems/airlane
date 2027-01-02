using AirLane.Models;
using AirLane.Services.Transfers;
using LocalSendDotNet;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 接收访问门卫与拒绝原因映射（全组合）：四档 × 信任态的裁决矩阵不变式
/// （Off/TrustedOnly 非信任→Reject；Ask 非信任→Confirm；信任与 FullAccess→Allow）
/// ＋ Reject 档的原因映射单源（Off→ReceivingOff，其余 Reject→Untrusted）。
/// </summary>
[TestClass]
public sealed class ReceiveAccessPolicyTests
{
    [TestMethod]
    public void DecisionMatrixCoversEveryModeAndTrustCombination()
    {
        Assert.AreEqual(ReceiveAccessDecision.Reject, Decide(ReceiveAccessMode.Off, trusted: false), "off 拒收（与信任无关）。");
        Assert.AreEqual(ReceiveAccessDecision.Reject, Decide(ReceiveAccessMode.Off, trusted: true), "off 拒收（与信任无关）。");
        Assert.AreEqual(ReceiveAccessDecision.Reject, Decide(ReceiveAccessMode.TrustedOnly, trusted: false), "仅信任档非信任拒收。");
        Assert.AreEqual(ReceiveAccessDecision.Allow, Decide(ReceiveAccessMode.TrustedOnly, trusted: true), "仅信任档信任放行。");
        Assert.AreEqual(ReceiveAccessDecision.Confirm, Decide(ReceiveAccessMode.Ask, trusted: false), "ask 档非信任确认。");
        Assert.AreEqual(ReceiveAccessDecision.Allow, Decide(ReceiveAccessMode.Ask, trusted: true), "ask 档信任免打扰。");
        Assert.AreEqual(ReceiveAccessDecision.Allow, Decide(ReceiveAccessMode.FullAccess, trusted: false), "全开放放行。");
        Assert.AreEqual(ReceiveAccessDecision.Allow, Decide(ReceiveAccessMode.FullAccess, trusted: true), "全开放放行。");
    }

    [TestMethod]
    public void DeclineReasonMapsEveryMode()
    {
        Assert.AreEqual(TransferDeclineReason.ReceivingOff, Reason(ReceiveAccessMode.Off), "off 档拒收原因是接收关闭。");
        Assert.AreEqual(TransferDeclineReason.Untrusted, Reason(ReceiveAccessMode.TrustedOnly), "仅信任档拒收原因是未受信任。");
        // Ask/FullAccess 不产 Reject；映射按「其余 Reject 形态→Untrusted」收口。
        Assert.AreEqual(TransferDeclineReason.Untrusted, Reason(ReceiveAccessMode.Ask));
        Assert.AreEqual(TransferDeclineReason.Untrusted, Reason(ReceiveAccessMode.FullAccess));
    }

    private static ReceiveAccessDecision Decide(ReceiveAccessMode mode, bool trusted) =>
        ReceiveAccessPolicy.Decide(mode, trusted);

    private static TransferDeclineReason Reason(ReceiveAccessMode mode) =>
        ReceiveAccessPolicy.DeclineReason(mode);
}
