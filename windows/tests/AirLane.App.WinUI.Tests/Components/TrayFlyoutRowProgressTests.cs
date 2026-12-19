using System.Net;
using AirLane.Components.Tray;
using AirLane.Services.Tray;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// flyout 行内真进度（数据源=Snapshot.Outgoing）：进度流 0→100 百分比逐帧
/// 重算、Preparing/WaitingForAcceptance/TotalBytes&lt;=0 indeterminate 边界
/// （与顶部卡 ResolveTransfer 同口径）、指纹命中门、顶部卡输入与行尾并存。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class TrayFlyoutRowProgressTests
{
    private const string Fingerprint = "FP-TRAY";

    [TestMethod]
    public void ProgressStreamMapsBytesToClampedPercentages()
    {
        // 0-1 流（逐帧）：0%→50%→100%，超额钳制 100。
        Assert.AreEqual((true, 0d), TrayFlyoutPanel.RowTailProgress(Outgoing(0, 1000), Fingerprint));
        Assert.AreEqual((true, 50d), TrayFlyoutPanel.RowTailProgress(Outgoing(500, 1000), Fingerprint));
        Assert.AreEqual((true, 100d), TrayFlyoutPanel.RowTailProgress(Outgoing(1000, 1000), Fingerprint));
        Assert.AreEqual((true, 100d), TrayFlyoutPanel.RowTailProgress(Outgoing(1200, 1000), Fingerprint));
    }

    [TestMethod]
    public void IndeterminateBoundariesMatchTheTransferCardPolicy()
    {
        // Preparing/WaitingForAcceptance（含 PIN 等待前态）与 TotalBytes<=0：
        // 行尾维持 indeterminate（顶部卡 ResolveTransfer 同口径边界）。
        Assert.AreEqual((false, 0d), TrayFlyoutPanel.RowTailProgress(Outgoing(0, 1000, TransferState.Preparing), Fingerprint));
        Assert.AreEqual((false, 0d), TrayFlyoutPanel.RowTailProgress(Outgoing(0, 1000, TransferState.WaitingForAcceptance), Fingerprint));
        Assert.AreEqual((false, 0d), TrayFlyoutPanel.RowTailProgress(Outgoing(120, 0, TransferState.Transferring), Fingerprint));
        Assert.AreEqual((false, 0d), TrayFlyoutPanel.RowTailProgress(null, Fingerprint));
    }

    [TestMethod]
    public void RowTailTracksOnlyTheMatchingReceiver()
    {
        // 出站会话指向他台：本行不消费（保持本行常规指示）。
        Assert.AreEqual((false, 0d), TrayFlyoutPanel.RowTailProgress(Outgoing(500, 1000), "FP-OTHER"));
    }

    [TestMethod]
    public void TopTransferCardInputAndRowTailCoexistOnOneSnapshot()
    {
        // 同一 Snapshot.Outgoing：顶部卡（ResolveTransfer 输入=非空在途）与
        // 行尾真进度并存——同一数据源双消费，行尾不重造顶部卡。
        var snapshot = Outgoing(250, 1000);
        Assert.IsNotNull(snapshot);
        Assert.AreEqual((true, 25d), TrayFlyoutPanel.RowTailProgress(snapshot, Fingerprint));
    }

    internal static OutgoingTransferViewState? Outgoing(
        long bytesTransferred,
        long totalBytes,
        TransferState state = TransferState.Transferring) =>
        new OutgoingTransferViewState.Pending(new OutgoingTransferSnapshot(
            null,
            Device(),
            "2 files",
            state,
            bytesTransferred,
            totalBytes,
            "Sending",
            static () => { }));

    private static LocalSendDevice Device() => new(
        "Tray peer",
        "2.2",
        null,
        LocalSendDeviceType.Desktop,
        Fingerprint,
        SupportsDownload: false,
        (DeviceEndpoint[])[new DeviceEndpoint(IPAddress.Loopback, 53318, LocalSendProtocol.Https)],
        DateTimeOffset.Now);
}

/// <summary>
/// 保持开状态机三态：发送激活期失焦不收起（sticky）；显式收起后不再保持开
/// （latch，进度流重发布不冲掉）；发送终态释放两位（IsPinned 为独立检查位，
/// 终态后照常生效）；新激活沿重开保持。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class TrayFlyoutSendHoldStateTests
{
    [TestMethod]
    public void ActiveSendHoldsTheFlyoutOpenAgainstDeactivation()
    {
        var state = new TrayFlyoutSendHoldState();
        Assert.IsFalse(state.HoldsOpen, "无发送在途：失焦照常收起。");

        state.OnOutgoingChanged(true);
        Assert.IsTrue(state.IsActive);
        Assert.IsTrue(state.HoldsOpen, "发送激活期点别处不收起（sticky）。");
    }

    [TestMethod]
    public void ExplicitDismissLatchesAndProgressRepublishDoesNotClearIt()
    {
        var state = new TrayFlyoutSendHoldState();
        state.OnOutgoingChanged(true);
        state.OnExplicitDismiss();

        Assert.IsTrue(state.CollapsedByUser);
        Assert.IsFalse(state.HoldsOpen, "显式收起后不再保持开（失焦恢复常规，不随进度流弹回）。");

        // 进度流连续重发布（AppShell 逐帧 Publish）：非沿事件不冲掉 latch。
        state.OnOutgoingChanged(true);
        state.OnOutgoingChanged(true);
        Assert.IsFalse(state.HoldsOpen, "用户表态不被进度流覆盖。");
    }

    [TestMethod]
    public void TerminalReleasesBothBitsAndNewActivationReopens()
    {
        var state = new TrayFlyoutSendHoldState();
        state.OnOutgoingChanged(true);
        state.OnExplicitDismiss();

        // 终态：释放 sticky 与 latch（IsPinned 独立检查位不受影响，照常生效）。
        state.OnOutgoingChanged(false);
        Assert.IsFalse(state.IsActive);
        Assert.IsFalse(state.CollapsedByUser);
        Assert.IsFalse(state.HoldsOpen);

        // 新激活沿：重开保持（上一轮 latch 不跨激活残留）。
        state.OnOutgoingChanged(true);
        Assert.IsTrue(state.HoldsOpen);
    }

    [TestMethod]
    public void ExplicitDismissOutsideAnActiveSendIsInert()
    {
        var state = new TrayFlyoutSendHoldState();
        state.OnExplicitDismiss();
        Assert.IsFalse(state.CollapsedByUser, "无发送在途的收起是常规行为，不置 latch。");
        Assert.IsFalse(state.HoldsOpen);
    }
}
