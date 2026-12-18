using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 「进行中的传输」出站行的终态收口契约：完成终态行短窗驻留后自动收口
/// （裁决值缩样加速），收口即记墓碑——同会话迟到进度帧不复活行。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class OutgoingTransferListStoreTests
{
    [TestInitialize]
    public void SetUp()
    {
        OutgoingTransferListStore.Reset();
        OutgoingTransferListStore.CompletedRowRetention = TimeSpan.FromMilliseconds(150);
    }

    [TestCleanup]
    public void TearDown()
    {
        OutgoingTransferListStore.Reset();
        OutgoingTransferListStore.CompletedRowRetention = TimeSpan.FromSeconds(5);
    }

    [TestMethod]
    public async Task CompletedRowIsRetainedBrieflyThenCollapses()
    {
        OutgoingTransferListStore.Complete(Row(TransferState.Completed, 100));

        Assert.AreEqual(1, OutgoingTransferListStore.Rows.Count, "完成终态行须短窗驻留。");
        await UntilEmptyAsync();
        Assert.AreEqual(0, OutgoingTransferListStore.Rows.Count, "短窗到期终态行自动收口。");
    }

    [TestMethod]
    public async Task LateProgressFramesDoNotReviveCollapsedRows()
    {
        OutgoingTransferListStore.Complete(Row(TransferState.Completed, 100));
        await UntilEmptyAsync();

        OutgoingTransferListStore.Upsert(Row(TransferState.Transferring, 60));

        Assert.AreEqual(0, OutgoingTransferListStore.Rows.Count, "收口会话的迟到进度帧不得复活行。");
    }

    [TestMethod]
    public void NonCompletedTerminalRowsCollapseImmediately()
    {
        OutgoingTransferListStore.Upsert(Row(TransferState.Transferring, 60));
        OutgoingTransferListStore.Remove(Row(TransferState.Completed, 100).TransferId);

        Assert.AreEqual(0, OutgoingTransferListStore.Rows.Count, "非完成终态即时移除。");
    }

    private static OutgoingTransferRow Row(TransferState state, long bytes) => new(
        Guid.Parse("00000000-0000-0000-0000-0000000000a1"),
        "Mac",
        "clipboard.png",
        state,
        bytes,
        100,
        IsQueued: false,
        Cancel: static () => { });

    private static async Task UntilEmptyAsync()
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (OutgoingTransferListStore.Rows.Count > 0)
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the completed row to collapse.");
            await Task.Delay(10);
        }
    }
}
