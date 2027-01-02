using AirLane.Models;
using AirLane.Services.History;
using AirLane.Utilities;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 发送历史存储（会话级 JSON）：终态→条目映射矩阵（取消不入史、失败短码
/// 族、文件集源路径——SendFileItem 权威/流式项选择层按位补位/文本预览）、
/// 持久化读写、上限 500 固定。文件重定向落临时目录，不触真实用户数据。
/// </summary>
[TestClass]
[TestCategory("Unit")]
[DoNotParallelize]
public sealed class OutgoingHistoryStoreTests
{
    private string? _directory;

    [TestInitialize]
    public void SetUp()
    {
        _directory = Path.Combine(Path.GetTempPath(), $"airlane-outgoing-history-{Guid.NewGuid():N}");
        Directory.CreateDirectory(_directory);
        OutgoingHistoryStore.FilePathOverride = Path.Combine(_directory, "outgoing-history.json");
        OutgoingHistoryStore.Clear();
    }

    [TestCleanup]
    public void TearDown()
    {
        OutgoingHistoryStore.FilePathOverride = null;
        if (_directory is not null)
            Directory.Delete(_directory, recursive: true);
    }

    [TestMethod]
    public void CompletedSessionRecordsFilesWithSourcePaths()
    {
        var source = Path.Combine(_directory!, "photo.png");
        File.WriteAllText(source, "png-bytes");
        var device = Device("A3:AA");

        var recorded = OutgoingHistoryStore.TryRecord(
            device,
            (SendItem[])[new SendFileItem(source)],
            9,
            new OutgoingTransferResult.Completed(Guid.NewGuid(), []));

        Assert.IsTrue(recorded);
        var entry = Assert.ContainsSingle(OutgoingHistoryStore.Entries);
        Assert.AreEqual(device.Alias, entry.PeerAlias);
        Assert.AreEqual(device.Fingerprint, entry.PeerFingerprint);
        Assert.IsNull(entry.FailureCode);
        Assert.IsTrue(entry.Succeeded);
        Assert.AreEqual(9L, entry.TotalBytes);
        Assert.ContainsSingle(entry.Files);
        Assert.AreEqual("photo.png", entry.Files[0].FileName);
        Assert.AreEqual(source, entry.Files[0].SourcePath);
    }

    [TestMethod]
    public void StreamItemsTakeSourcePathsFromTheSelectionLayer()
    {
        // 文件对话框选入形态（FromStorageFileAsync → SendStreamItem——协议项
        // 层无源路径）：源路径由选择层按位表补位（与 items 同序），流式项也
        // 带源路径入史（重发输入）。
        var source = Path.Combine(_directory!, "picked.bin");
        var items = (SendItem[])[
            new SendTextItem("note"),
            new SendStreamItem(
                "picked.bin",
                4,
                static _ => ValueTask.FromException<Stream>(
                    new InvalidOperationException("History must not open send streams.")))];

        OutgoingHistoryStore.TryRecord(
            Device("F6"),
            items,
            4,
            new OutgoingTransferResult.Completed(Guid.NewGuid(), []),
            (string?[])[null, source]);

        var file = Assert.ContainsSingle(Assert.ContainsSingle(OutgoingHistoryStore.Entries).Files);
        Assert.AreEqual("picked.bin", file.FileName);
        Assert.AreEqual(source, file.SourcePath, "流式项源路径=选择层按位补位。");
    }

    [TestMethod]
    public void FileItemsStayAuthoritativeAndUnbackedStreamsKeepNullPaths()
    {
        // SendFileItem 的路径权威（按位表不覆写）；无按位源路径的流式项维持
        // null——可辨认不可重发，不虚造路径。
        var source = Path.Combine(_directory!, "kept.txt");
        File.WriteAllText(source, "x");
        var items = (SendItem[])[
            new SendFileItem(source),
            new SendStreamItem(
                "no-path.bin",
                3,
                static _ => ValueTask.FromException<Stream>(
                    new InvalidOperationException("History must not open send streams.")))];

        OutgoingHistoryStore.TryRecord(
            Device("F7"),
            items,
            4,
            new OutgoingTransferResult.Completed(Guid.NewGuid(), []),
            (string?[])["wrong-path-for-the-file-item"]);

        var entry = Assert.ContainsSingle(OutgoingHistoryStore.Entries);
        Assert.AreEqual(source, entry.Files[0].SourcePath, "SendFileItem 路径权威，按位表不覆写。");
        Assert.IsNull(entry.Files[1].SourcePath, "无按位源路径的流式项维持不可重发。");
    }

    [TestMethod]
    public void TerminalResultMapsToTheFailureCodeFamily()
    {
        var device = Device("F1");
        var items = (SendItem[])[new SendTextItem("hello")];
        var cases = new (OutgoingTransferResult Result, string ExpectedCode)[]
        {
            (new OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: true), "pin-rejected"),
            (new OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: false), "pin"),
            (new OutgoingTransferResult.RateLimited(Guid.NewGuid()), "rate-limited"),
            (new OutgoingTransferResult.PeerBusy(Guid.NewGuid()), "peer-busy"),
            (new OutgoingTransferResult.Declined(Guid.NewGuid(), TransferDeclineReason.Unspecified), "declined"),
            (new OutgoingTransferResult.Declined(Guid.NewGuid(), TransferDeclineReason.Untrusted), "declined-untrusted"),
            (new OutgoingTransferResult.Declined(Guid.NewGuid(), TransferDeclineReason.ReceivingOff), "declined-receiving-off"),
            (new OutgoingTransferResult.Failed(
                Guid.NewGuid(), [], new TransferFailureInfo("failed", "boom", null)), "failed"),
        };

        foreach (var (result, expectedCode) in cases)
        {
            OutgoingHistoryStore.Clear();
            OutgoingHistoryStore.TryRecord(device, items, 5, result);
            var entry = Assert.ContainsSingle(OutgoingHistoryStore.Entries);
            Assert.AreEqual(expectedCode, entry.FailureCode, $"短码映射：{result}");
            Assert.IsFalse(entry.Succeeded);
        }

        // failed 携带消息正文（行内失败线直出）。
        OutgoingHistoryStore.Clear();
        OutgoingHistoryStore.TryRecord(device, items, 5, cases[^1].Result);
        Assert.AreEqual("boom", Assert.ContainsSingle(OutgoingHistoryStore.Entries).FailureMessage);
    }

    [TestMethod]
    public void CancelledTerminalIsNotRecorded()
    {
        Assert.IsNull(OutgoingHistoryStore.BuildEntry(
            Device("F2"),
            (SendItem[])[new SendTextItem("bye")],
            3,
            new OutgoingTransferResult.Cancelled(Guid.NewGuid(), [])));

        var recorded = OutgoingHistoryStore.TryRecord(
            Device("F2"),
            (SendItem[])[new SendTextItem("bye")],
            3,
            new OutgoingTransferResult.Cancelled(Guid.NewGuid(), []));

        Assert.IsTrue(recorded, "取消是「无事可记」而非失败收账。");
        Assert.IsEmpty(OutgoingHistoryStore.Entries);
    }

    [TestMethod]
    public void TextSessionCarriesPreviewAndNoSourcePaths()
    {
        OutgoingHistoryStore.TryRecord(
            Device("F3"),
            (SendItem[])[new SendTextItem("hello world")],
            11,
            new OutgoingTransferResult.Completed(Guid.NewGuid(), []));

        var entry = Assert.ContainsSingle(OutgoingHistoryStore.Entries);
        Assert.IsTrue(entry.IsText);
        Assert.AreEqual("hello world", entry.PreviewText);
        Assert.IsEmpty(entry.Files);
        Assert.AreEqual("hello world", entry.DisplayTitle);
        Assert.AreEqual(FileTypeGlyphKind.TextMessage, entry.GlyphKind);
    }

    [TestMethod]
    public void EntriesSurviveReloadAndRespectTheFixedCap()
    {
        var device = Device("F4");
        var items = (SendItem[])[new SendTextItem("payload")];
        var first = Guid.NewGuid();
        OutgoingHistoryStore.TryRecord(
            device,
            items,
            7,
            new OutgoingTransferResult.Completed(first, []));
        for (var index = 0; index < 600; index++)
            OutgoingHistoryStore.TryRecord(
                device,
                items,
                7,
                new OutgoingTransferResult.Failed(Guid.NewGuid(), [], new TransferFailureInfo("failed", "x", null)));

        // 上限 500 固定（与接收侧同值）：最新条目保留、溢出截断。
        Assert.AreEqual(500, OutgoingHistoryStore.Entries.Count);
        Assert.AreEqual("failed", OutgoingHistoryStore.Entries[0].FailureCode);
        Assert.IsFalse(OutgoingHistoryStore.Entries.Any(entry => entry.PeerFingerprint == device.Fingerprint
            && entry.PreviewText == "payload" && entry.Succeeded));

        // 落盘重载（同路径重设 Override 失效缓存→重读盘档）：上限口径与序稳定。
        OutgoingHistoryStore.FilePathOverride = Path.Combine(_directory!, "outgoing-history.json");
        Assert.AreEqual(500, OutgoingHistoryStore.Entries.Count);
        Assert.AreEqual("failed", OutgoingHistoryStore.Entries[0].FailureCode);
        Assert.AreEqual("failed", OutgoingHistoryStore.Entries[^1].FailureCode);
    }

    [TestMethod]
    public void RemoveDeletesOnlyTheTargetEntry()
    {
        OutgoingHistoryStore.TryRecord(Device("F5"), (SendItem[])[new SendTextItem("a")], 1,
            new OutgoingTransferResult.Completed(Guid.NewGuid(), []));
        OutgoingHistoryStore.TryRecord(Device("F5"), (SendItem[])[new SendTextItem("b")], 1,
            new OutgoingTransferResult.Completed(Guid.NewGuid(), []));

        // 条目 Id 由存储侧签发（会话 transferId 不入史）——按条目 Id 删。
        var removed = OutgoingHistoryStore.Entries[0].Id;
        OutgoingHistoryStore.Remove(removed);

        var entry = Assert.ContainsSingle(OutgoingHistoryStore.Entries);
        Assert.AreNotEqual(removed, entry.Id);
    }

    private static LocalSendDevice Device(string fingerprint) => new(
        "Mac peer",
        "2.2",
        null,
        LocalSendDeviceType.Desktop,
        fingerprint,
        SupportsDownload: false,
        (DeviceEndpoint[])[new DeviceEndpoint(System.Net.IPAddress.Loopback, 53318, LocalSendProtocol.Https)],
        DateTimeOffset.Now);
}
