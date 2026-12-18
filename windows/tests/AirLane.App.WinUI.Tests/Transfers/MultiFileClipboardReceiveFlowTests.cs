using AirLane.Models;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 多文件会话逐文件剪贴板文本判据交付（对齐 macOS finalizeReceiverSession
/// 逐文件短路）：混带会话判据项写回＋剪贴板同步单发恰一条（末次命中承载，
/// 后写覆盖前写），判据项不落盘（源文件删除、落盘视图剔除）；图片判据项
/// 不命中不写回（Mac 无图片短路，按普通文件落盘入史）；改名项以最终文件
/// 名复核不入判据（按文件落盘保留）；纯普通文件会话零命中零动作（落盘视图
/// 恒等）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class MultiFileClipboardReceiveFlowTests
{
    private static readonly byte[] Pdf = [0x25, 0x50, 0x44, 0x46];

    private static IntlAccessor Intl() =>
        new("zh-CN", global::AirLane.AppShell.Resources, new MessageCache());

    private static IncomingItem Offer(string id, string fileName, string contentType, long size) =>
        new(id, fileName, size, contentType, null, null, null, null);

    private static TransferredContentItem Received(string id, string fileName, long bytes, string? path) =>
        new(id, fileName, bytes, path);

    /// <summary>混带 clipboard.txt+普通文件：写回恰一次、通知恰一条、判据源文件删除、普通文件保留且独占落盘视图。</summary>
    [TestMethod]
    public async Task MixedSessionWritesBackClipboardTextAndKeepsNormalFilesPersisted()
    {
        await using var directory = new TemporaryDirectory();
        var clipboardPath = Path.Combine(directory.Path, "clipboard.txt");
        await File.WriteAllTextAsync(clipboardPath, "shared snippet");
        var normalPath = Path.Combine(directory.Path, "report.pdf");
        await File.WriteAllBytesAsync(normalPath, Pdf);

        var offered = new[]
        {
            Offer("b", "clipboard.txt", "text/plain", "shared snippet".Length),
            Offer("a", "report.pdf", "application/pdf", Pdf.Length),
        };
        var completed = new[]
        {
            Received("b", "clipboard.txt", "shared snippet".Length, clipboardPath),
            Received("a", "report.pdf", Pdf.Length, normalPath),
        };

        var matches = MultiFileClipboardReceiveFlow.MatchForms(offered, completed);
        var written = new List<string>();
        var notified = new List<(string Title, string Body, string Kind)>();
        await MultiFileClipboardReceiveFlow.DeliverAsync(
            matches,
            "MacBook",
            Intl,
            (title, body, kind) => notified.Add((title, body, kind)),
            text => { written.Add(text); return Task.CompletedTask; });
        var persisted = MultiFileClipboardReceiveFlow.PersistedView(completed, matches);

        Assert.AreEqual("shared snippet", Assert.ContainsSingle(written), "剪贴板写回恰一次。");
        Assert.AreEqual("clipboard-received", Assert.ContainsSingle(notified).Kind, "剪贴板同步单发恰一条。");
        Assert.IsTrue(notified[0].Body.Contains("shared snippet"), "单发通知正文为剪贴板内容预览。");
        Assert.IsFalse(File.Exists(clipboardPath), "判据项不落盘（源文件删除）。");
        Assert.IsTrue(File.Exists(normalPath), "普通文件照常落盘。");
        Assert.AreEqual(1, persisted.Count, "落盘视图仅普通文件。");
        Assert.AreEqual("a", persisted[0].ItemId, "普通文件条目原样保留。");
    }

    /// <summary>多判据文件：逐命中项各写回一次（后写覆盖前写，遍历序按 ItemId 排序），通知仍恰一条且由末次命中承载。</summary>
    [TestMethod]
    public async Task MultipleClipboardTextFilesEachWriteBackWithTheLastMatchCarryingTheSingleNotification()
    {
        await using var directory = new TemporaryDirectory();
        var firstPath = Path.Combine(directory.Path, "clipboard.txt");
        await File.WriteAllTextAsync(firstPath, "first payload");
        var secondPath = Path.Combine(directory.Path, "1736822400000.txt");
        await File.WriteAllTextAsync(secondPath, "second payload");

        var offered = new[]
        {
            Offer("z", "clipboard.txt", "text/plain", "first payload".Length),
            Offer("a", "1736822400000.txt", "text/plain", "second payload".Length),
        };
        var completed = new[]
        {
            Received("z", "clipboard.txt", "first payload".Length, firstPath),
            Received("a", "1736822400000.txt", "second payload".Length, secondPath),
        };

        var matches = MultiFileClipboardReceiveFlow.MatchForms(offered, completed);
        Assert.AreEqual("a", matches[0].ItemId, "遍历序按 ItemId 排序（Mac session.files.keys.sorted() 同口径）。");
        Assert.AreEqual("z", matches[1].ItemId, "末位命中为排序末位。");

        var written = new List<string>();
        var notified = new List<(string Title, string Body, string Kind)>();
        await MultiFileClipboardReceiveFlow.DeliverAsync(
            matches,
            "MacBook",
            Intl,
            (title, body, kind) => notified.Add((title, body, kind)),
            text => { written.Add(text); return Task.CompletedTask; });
        var persisted = MultiFileClipboardReceiveFlow.PersistedView(completed, matches);

        Assert.AreEqual(2, written.Count, "逐命中项各写回一次。");
        Assert.AreEqual("second payload", written[0], "排序首位先写。");
        Assert.AreEqual("first payload", written[1], "排序末位后写（覆盖前写）。");
        Assert.AreEqual("clipboard-received", Assert.ContainsSingle(notified).Kind, "通知仍恰一条。");
        Assert.IsTrue(notified[0].Body.Contains("first payload"), "末次命中承载单发内容。");
        Assert.IsFalse(File.Exists(firstPath), "判据项不落盘。");
        Assert.IsFalse(File.Exists(secondPath), "判据项不落盘。");
        Assert.AreEqual(0, persisted.Count, "全判据会话落盘视图为空。");
    }

    /// <summary>图片判据项（多文件会话）：不命中（Mac 无图片短路）、零写回零通知，按普通文件落盘保留在落盘视图。</summary>
    [TestMethod]
    public async Task ClipboardImageCriteriaStayPlainFilesWithoutWriteBackInMultiFileSessions()
    {
        await using var directory = new TemporaryDirectory();
        var imagePath = Path.Combine(directory.Path, "clipboard.png");
        await File.WriteAllBytesAsync(imagePath, [1, 2, 3]);
        var normalPath = Path.Combine(directory.Path, "report.pdf");
        await File.WriteAllBytesAsync(normalPath, Pdf);

        var offered = new[]
        {
            Offer("a", "clipboard.png", "image/png", 3),
            Offer("b", "report.pdf", "application/pdf", Pdf.Length),
        };
        var completed = new[]
        {
            Received("a", "clipboard.png", 3, imagePath),
            Received("b", "report.pdf", Pdf.Length, normalPath),
        };

        var matches = MultiFileClipboardReceiveFlow.MatchForms(offered, completed);
        Assert.AreEqual(0, matches.Count, "图片判据项不命中（Mac 无图片短路，按普通文件落盘入史）。");

        var written = new List<string>();
        var notified = new List<string>();
        await MultiFileClipboardReceiveFlow.DeliverAsync(
            matches,
            "MacBook",
            Intl,
            (title, body, kind) => notified.Add(kind),
            text => { written.Add(text); return Task.CompletedTask; });
        var persisted = MultiFileClipboardReceiveFlow.PersistedView(completed, matches);

        Assert.AreEqual(0, written.Count, "零写回。");
        Assert.IsEmpty(notified, "零剪贴板通知（仅文本命中时单发）。");
        Assert.IsTrue(File.Exists(imagePath), "图片判据项维持落盘。");
        Assert.IsTrue(File.Exists(normalPath), "普通文件照常落盘。");
        Assert.AreSame(completed, persisted, "落盘视图恒等（零命中）。");
    }

    /// <summary>文本+图片判据并存（混带会话）：文本判据项写回＋单发承载，图片判据项不写回维持落盘。</summary>
    [TestMethod]
    public async Task MixedTextAndImageSessionsWriteBackOnlyTheTextAndPersistTheImage()
    {
        await using var directory = new TemporaryDirectory();
        var textPath = Path.Combine(directory.Path, "clipboard.txt");
        await File.WriteAllTextAsync(textPath, "text payload");
        var imagePath = Path.Combine(directory.Path, "clipboard.png");
        await File.WriteAllBytesAsync(imagePath, [1, 2, 3]);

        var offered = new[]
        {
            Offer("a", "clipboard.txt", "text/plain", "text payload".Length),
            Offer("z", "clipboard.png", "image/png", 3),
        };
        var completed = new[]
        {
            Received("a", "clipboard.txt", "text payload".Length, textPath),
            Received("z", "clipboard.png", 3, imagePath),
        };

        var matches = MultiFileClipboardReceiveFlow.MatchForms(offered, completed);
        var written = new List<string>();
        var notified = new List<string>();
        await MultiFileClipboardReceiveFlow.DeliverAsync(
            matches,
            "MacBook",
            Intl,
            (title, body, kind) => notified.Add(kind),
            text => { written.Add(text); return Task.CompletedTask; });
        var persisted = MultiFileClipboardReceiveFlow.PersistedView(completed, matches);

        Assert.AreEqual("text payload", Assert.ContainsSingle(written), "文本判据项写回一次。");
        Assert.AreEqual("clipboard-received", Assert.ContainsSingle(notified), "单发由文本命中承载（末次命中为文本）。");
        Assert.IsFalse(File.Exists(textPath), "文本判据项不落盘。");
        Assert.IsTrue(File.Exists(imagePath), "图片判据项维持落盘。");
        Assert.AreEqual(1, persisted.Count, "落盘视图仅图片判据项。");
        Assert.AreEqual("z", persisted[0].ItemId, "图片判据项按普通文件保留。");
    }

    /// <summary>改名项以最终文件名复核不入判据（targetFileNames 命中）：按文件落盘保留，落盘视图恒等。</summary>
    [TestMethod]
    public async Task RenamedItemsAreExcludedByTheFinalFileNameRecheck()
    {
        await using var directory = new TemporaryDirectory();
        var renamedPath = Path.Combine(directory.Path, "notes.txt");
        await File.WriteAllTextAsync(renamedPath, "renamed payload");
        var clipboardPath = Path.Combine(directory.Path, "clipboard.txt");
        await File.WriteAllTextAsync(clipboardPath, "plain payload");

        var offered = new[]
        {
            Offer("a", "clipboard.txt", "text/plain", "renamed payload".Length),
            Offer("b", "clipboard.txt", "text/plain", "plain payload".Length),
        };
        var completed = new[]
        {
            Received("a", "clipboard.txt", "renamed payload".Length, renamedPath),
            Received("b", "clipboard.txt", "plain payload".Length, clipboardPath),
        };
        var targetFileNames = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["a"] = "notes.txt",
        };

        var matches = MultiFileClipboardReceiveFlow.MatchForms(offered, completed, targetFileNames);

        Assert.AreEqual(1, matches.Count, "改名项不入判据，未改名项照常命中。");
        Assert.AreEqual("b", matches[0].ItemId, "命中集仅未改名项。");
        var persisted = MultiFileClipboardReceiveFlow.PersistedView(completed, matches);
        Assert.AreEqual(1, persisted.Count, "落盘视图仅保留改名项。");
        Assert.AreEqual("a", persisted[0].ItemId, "改名项按文件落盘保留（与单文件改名行为一致）。");
    }

    /// <summary>纯普通文件会话：零命中（未传输项不参与判据），落盘视图恒等。</summary>
    [TestMethod]
    public void PlainFileSessionsKeepTheCompletedItemsUnchanged()
    {
        var offered = new[]
        {
            Offer("a", "report.pdf", "application/pdf", Pdf.Length),
            Offer("b", "note.txt", "text/plain", 10),
            Offer("c", "clipboard.txt", "text/plain", 5),
        };
        var completed = new[]
        {
            Received("a", "report.pdf", Pdf.Length, "report.pdf"),
            Received("b", "note.txt", 10, "note.txt"),
        };

        var matches = MultiFileClipboardReceiveFlow.MatchForms(offered, completed);

        Assert.AreEqual(0, matches.Count, "普通文件零命中；未传输项（卡片勾选剔除）不参与判据。");
        Assert.AreSame(completed, MultiFileClipboardReceiveFlow.PersistedView(completed, matches), "落盘视图恒等。");
    }
}
