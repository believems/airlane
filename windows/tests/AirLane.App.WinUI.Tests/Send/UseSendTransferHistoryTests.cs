using AirLane.Models;
using AirLane.Services.History;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 发送历史记录点下沉（SubmitSessionAsync 终态统一处理）：单发主路径不经
/// OutgoingBatchRunner 也入史（真 node＋假对端 204 成功短路/500 失败两条
/// 终态），批次路径逐台入史；流式选入形态（文件对话框 → SendStreamItem＋
/// 选择层 LocalPath）的源路径捕获同测；取消不测（BuildEntry 纯函数已钉）。
/// 历史文件重定向临时目录。
/// </summary>
[TestClass]
[TestCategory("UI")]
[DoNotParallelize]
public sealed class UseSendTransferHistoryTests
{
    [UITestMethod]
    public async Task SingleSendRecordsTheSessionInOutgoingHistory()
    {
        var directory = new TemporaryDirectory();
        var source = Path.Combine(directory.Path, "single.txt");
        File.WriteAllText(source, "single send payload");
        OutgoingHistoryStore.FilePathOverride = Path.Combine(directory.Path, "outgoing-history.json");
        OutgoingHistoryStore.Clear();
        try
        {
            await using var fixture = await PinMemoryFixture.CreateAsync(Items(source));
            fixture.RespondToPin = static _ => 204;
            var device = fixture.Device("FP-SINGLE");

            await fixture.StartSendAsync(device);

            await UntilHistoryAsync(entry => entry.PeerFingerprint == device.Fingerprint);
            var entry = Assert.ContainsSingle(OutgoingHistoryStore.Entries);
            Assert.IsNull(entry.FailureCode, "204 短路=成功终态入史。");
            Assert.AreEqual(device.Alias, entry.PeerAlias);
            Assert.ContainsSingle(entry.Files);
            Assert.AreEqual("single.txt", entry.Files[0].FileName);
            Assert.AreEqual(source, entry.Files[0].SourcePath, "文件集带源路径（重发输入）。");
        }
        finally
        {
            OutgoingHistoryStore.FilePathOverride = null;
            await directory.DisposeAsync();
        }
    }

    [UITestMethod]
    public async Task FailedSingleSendRecordsTheFailureCode()
    {
        var directory = new TemporaryDirectory();
        var source = Path.Combine(directory.Path, "failed.txt");
        File.WriteAllText(source, "failed send payload");
        OutgoingHistoryStore.FilePathOverride = Path.Combine(directory.Path, "outgoing-history.json");
        OutgoingHistoryStore.Clear();
        try
        {
            await using var fixture = await PinMemoryFixture.CreateAsync(Items(source));
            fixture.RespondToPin = static _ => 500;
            var device = fixture.Device("FP-FAILED");

            await fixture.StartSendAsync(device);

            await UntilHistoryAsync(entry => entry.PeerFingerprint == device.Fingerprint);
            var entry = Assert.ContainsSingle(OutgoingHistoryStore.Entries);
            Assert.AreEqual("failed", entry.FailureCode);
            Assert.IsFalse(string.IsNullOrWhiteSpace(entry.FailureMessage), "failed 携带消息正文。");
        }
        finally
        {
            OutgoingHistoryStore.FilePathOverride = null;
            await directory.DisposeAsync();
        }
    }

    [UITestMethod]
    public async Task BroadcastRecordsOneSessionPerTargetDevice()
    {
        var directory = new TemporaryDirectory();
        var source = Path.Combine(directory.Path, "batch.txt");
        File.WriteAllText(source, "batch send payload");
        OutgoingHistoryStore.FilePathOverride = Path.Combine(directory.Path, "outgoing-history.json");
        OutgoingHistoryStore.Clear();
        try
        {
            await using var fixture = await PinMemoryFixture.CreateAsync(Items(source));
            var good = fixture.Device("FP-GOOD");
            var bad = fixture.Device("FP-BAD");

            // 假对端单端口单应答档：两台先后各起一批（每台独立会话），完成侧
            // 与失败侧各得一条会话级记录——「批次每目标一记录」的逐台口径。
            fixture.RespondToPin = static _ => 204;
            await fixture.StartBroadcastAsync((LocalSendDevice[])[good]);
            await UntilHistoryAsync(entry => entry.PeerFingerprint == good.Fingerprint);

            fixture.RespondToPin = static _ => 500;
            await fixture.StartBroadcastAsync((LocalSendDevice[])[bad]);
            await UntilHistoryAsync(entry => entry.PeerFingerprint == bad.Fingerprint && entry.FailureCode == "failed");

            Assert.AreEqual(2, OutgoingHistoryStore.Entries.Count, "批次每目标一条会话级记录。");
        }
        finally
        {
            OutgoingHistoryStore.FilePathOverride = null;
            await directory.DisposeAsync();
        }
    }

    [UITestMethod]
    public async Task StreamSelectionSendsRecordTheSelectionLayerSourcePath()
    {
        // 文件对话框选入形态（SendStreamItem＋选择层 LocalPath）：单发入史
        // 的文件集带源路径——捕获点不只认 SendFileItem。
        var directory = new TemporaryDirectory();
        var source = Path.Combine(directory.Path, "streamed.txt");
        File.WriteAllText(source, "streamed payload");
        OutgoingHistoryStore.FilePathOverride = Path.Combine(directory.Path, "outgoing-history.json");
        OutgoingHistoryStore.Clear();
        try
        {
            await using var fixture = await PinMemoryFixture.CreateAsync(StreamItems(source));
            fixture.RespondToPin = static _ => 204;
            var device = fixture.Device("FP-STREAM");

            await fixture.StartSendAsync(device);

            await UntilHistoryAsync(entry => entry.PeerFingerprint == device.Fingerprint);
            var file = Assert.ContainsSingle(Assert.ContainsSingle(OutgoingHistoryStore.Entries).Files);
            Assert.AreEqual("streamed.txt", file.FileName);
            Assert.AreEqual(source, file.SourcePath, "流式项源路径=选择层 LocalPath。");
        }
        finally
        {
            OutgoingHistoryStore.FilePathOverride = null;
            await directory.DisposeAsync();
        }
    }

    [UITestMethod]
    public async Task FailedBatchSummaryCarriesSelectionLayerSourcePaths()
    {
        // 失败批汇总（共享重发输入）：源路径取选择层 LocalPath——流式项的
        // 批次失败行也可重发。
        var directory = new TemporaryDirectory();
        var source = Path.Combine(directory.Path, "retry.bin");
        File.WriteAllText(source, "retry payload");
        OutgoingHistoryStore.FilePathOverride = Path.Combine(directory.Path, "outgoing-history.json");
        OutgoingHistoryStore.Clear();
        OutgoingBatchSummaryStore.Dismiss();
        try
        {
            await using var fixture = await PinMemoryFixture.CreateAsync(StreamItems(source));
            fixture.RespondToPin = static _ => 500;
            var device = fixture.Device("FP-RETRY");

            await fixture.StartBroadcastAsync((LocalSendDevice[])[device]);

            await UntilHistoryAsync(entry => entry.PeerFingerprint == device.Fingerprint && entry.FailureCode == "failed");
            var deadline = DateTime.UtcNow.AddSeconds(10);
            while (OutgoingBatchSummaryStore.Current is null)
            {
                if (DateTime.UtcNow >= deadline)
                    Assert.Fail("Timed out waiting for the batch failure summary.");
                await Task.Delay(25);
            }

            Assert.AreEqual(source, Assert.ContainsSingle(OutgoingBatchSummaryStore.Current.SourcePaths),
                "批汇总源路径=选择层 LocalPath（重发输入）。");
        }
        finally
        {
            OutgoingBatchSummaryStore.Dismiss();
            OutgoingHistoryStore.FilePathOverride = null;
            await directory.DisposeAsync();
        }
    }

    private static IReadOnlyList<SelectedSendItem> Items(string source) =>
        (SelectedSendItem[])[new SelectedSendItem(
            Guid.NewGuid(),
            new SendFileItem(source),
            Path.GetFileName(source),
            new FileInfo(source).Length,
            SelectedSendItemKind.File,
            LocalPath: source)];

    /// <summary>文件对话框选入形态：流式项＋选择层源路径（FromStorageFileAsync 同构）。</summary>
    private static IReadOnlyList<SelectedSendItem> StreamItems(string source) =>
        (SelectedSendItem[])[new SelectedSendItem(
            Guid.NewGuid(),
            new SendStreamItem(
                Path.GetFileName(source),
                new FileInfo(source).Length,
                async token =>
                {
                    token.ThrowIfCancellationRequested();
                    return new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.Read);
                }),
            Path.GetFileName(source),
            new FileInfo(source).Length,
            SelectedSendItemKind.File,
            LocalPath: source)];

    private static async Task UntilHistoryAsync(Func<OutgoingHistoryEntry, bool> condition)
    {
        var deadline = DateTime.UtcNow.AddSeconds(20);
        while (!OutgoingHistoryStore.Entries.Any(condition))
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the outgoing history record.");
            await Task.Delay(25);
        }
    }
}
