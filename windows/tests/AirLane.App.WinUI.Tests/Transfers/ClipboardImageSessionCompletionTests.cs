using AirLane.Services.Activation;
using AirLane.Services.History;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 单文件剪贴板图片会话终态（写回＋删源＋零落盘零入史零计数）两入口同源
/// 口径：Allow 档后台收口（完成浮层计数取落盘口径零项——完成正文走剪贴板
/// 口径文案）与 ask 档 overlay 交付（删源与写回成败解耦）；overlay 改名项
/// 经改名复核不属剪贴板形态——按文件落盘保留＋入史＋通用完成面。写回经
/// 委托注入（fake），设置与历史文件重定向落临时文件，通知门控关死不触
/// 真实 toast。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class ClipboardImageSessionCompletionTests
{
    // 1x1 PNG：写回路径经 WIC 归一须为合法位图。
    private static readonly byte[] Png =
    [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
    ];

    private TemporaryDirectory? _directory;

    [TestInitialize]
    public void SetUp()
    {
        _directory = new TemporaryDirectory();
        AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
        AppSettingsStore.FilePathOverride = Path.Combine(_directory.Path, "settings.json");
        File.WriteAllText(
            AppSettingsStore.FilePathOverride,
            "{\"saveReceiveHistory\": true, \"notificationsEnabled\": false}");
        ReceiveHistoryStore.FilePathOverride = Path.Combine(_directory.Path, "receive-history.json");
        ReceiveHistoryStore.Clear();
        IncomingReceptionStore.Reset();
    }

    [TestCleanup]
    public void TearDown()
    {
        AppSettingsStore.FilePathOverride = null;
        ReceiveHistoryStore.FilePathOverride = null;
        AppDiagnostics.LogDirectoryOverride = null;
        IncomingReceptionStore.Reset();
        _directory?.Dispose();
    }

    private static IntlAccessor Intl() =>
        new("zh-CN", global::AirLane.AppShell.Resources, new MessageCache());

    /// <summary>Allow 档后台收口：写回恰一次＋删源＋零入史＋完成浮层计数零项（完成正文走剪贴板口径）。</summary>
    [TestMethod]
    public async Task AllowBackgroundCompletionWritesBackDeletesSourceAndKeepsZeroCount()
    {
        var path = Path.Combine(_directory!.Path, "clipboard.png");
        await File.WriteAllBytesAsync(path, Png);
        var items = (TransferredContentItem[])[new TransferredContentItem("a", "clipboard.png", Png.Length, path)];
        var written = new List<byte[]>();

        await Services.Transfers.IncomingTransferCoordinator.CompleteClipboardImageSessionAsync(
            Guid.NewGuid(),
            "Desktop A",
            items,
            Intl,
            writeImage: image => { written.Add(image); return Task.FromResult(true); }).ConfigureAwait(false);

        Assert.AreEqual(1, written.Count, "写回恰一次（归一 PNG）。");
        Assert.IsFalse(File.Exists(path), "写回后删源（零落盘）。");
        Assert.IsEmpty(ReceiveHistoryStore.Entries, "剪贴板图片零入史（落盘视图零项）。");
        var banner = IncomingReceptionStore.Current;
        Assert.IsNotNull(banner, "完成浮层照常发布（完成短窗）。");
        Assert.IsTrue(banner.IsCompleted, "完成浮层为完成态。");
        Assert.AreEqual(0, banner.ItemCount, "完成浮层计数取落盘口径零项（完成正文走剪贴板口径）。");
        Assert.AreEqual("Desktop A", banner.SenderAlias);
    }

    /// <summary>ask 档 overlay 交付（与 Allow 档同源）：写回失败仍删源——删源与写回成败解耦。</summary>
    [TestMethod]
    public async Task OverlayDeliveryDeletesSourceEvenWhenWriteBackFails()
    {
        var path = Path.Combine(_directory!.Path, "clipboard.png");
        await File.WriteAllBytesAsync(path, Png);
        var items = (TransferredContentItem[])[new TransferredContentItem("a", "clipboard.png", Png.Length, path)];
        var written = new List<byte[]>();

        await Services.Transfers.IncomingTransferCoordinator.DeliverClipboardImageAsync(
            items,
            "Desktop A",
            Intl,
            writeImage: image => { written.Add(image); return Task.FromResult(false); }).ConfigureAwait(false);

        Assert.AreEqual(1, written.Count, "写回尝试恰一次。");
        Assert.IsFalse(File.Exists(path), "写回失败仍删源（删源与写回成败解耦，零落盘）。");
    }

    /// <summary>
    /// overlay 改名单文件图片（与多文件 MatchForms 改名复核同族判据）：改名项
    /// （targetFileNames 命中）不属剪贴板形态——交付门不入（零写回零删源，
    /// 按文件落盘保留），落盘视图取全量项（入史＋通用完成面计数 1）；未改名
    /// 项照常命中剪贴板形态。按 overlay 接受流的真实决策缝与下游函数组合
    /// 验证。
    /// </summary>
    [TestMethod]
    public void RenamedSingleClipboardImageIsKeptAsFileWithHistoryAndGenericFaceCount()
    {
        var path = Path.Combine(_directory!.Path, "photo.png");
        File.WriteAllBytes(path, Png);
        var items = (IncomingItem[])[new IncomingItem("a", "clipboard.png", Png.Length, "image/png", null, null, null, null)];
        var completed = new IncomingTransferResult.Completed(
            Guid.NewGuid(),
            (TransferredContentItem[])[new TransferredContentItem("a", "photo.png", Png.Length, path)]);

        // 交付门与取空条件共用改名复核：改名项不属剪贴板形态，未改名项照常命中。
        var renamed = new Dictionary<string, string>(StringComparer.Ordinal) { ["a"] = "photo.png" };
        Assert.IsFalse(TransferPresentation.IsClipboardFormAfterRename(items, renamed), "改名项不属剪贴板形态（改名=按文件落盘保留）。");
        Assert.IsTrue(
            TransferPresentation.IsClipboardFormAfterRename(items, new Dictionary<string, string>(StringComparer.Ordinal)),
            "未改名项照常命中剪贴板形态。");

        // 路由与落盘视图（overlay 取空条件不走改名项分支）：通用完成面不抑制，
        // 计数取全量项。
        var clipboardForm = TransferPresentation.IsClipboardFormAfterRename(items, renamed);
        var (category, suppressGeneric) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: false, clipboardForm);
        Assert.AreEqual(NotificationCategory.Transfers, category, "改名项走传输结果分类的通用完成面。");
        Assert.IsFalse(suppressGeneric, "通用完成面不抑制（对照：未改名剪贴板形态抑制）。");
        IReadOnlyList<TransferredContentItem> persistedItems = clipboardForm
            ? []
            : MultiFileClipboardReceiveFlow.PersistedView(completed.Items, matches: []);
        Assert.AreEqual(1, persistedItems.Count, "通用完成面计数取落盘视图（改名项保留，计数 1）。");

        // 入史：改名项按文件落盘入史。
        ReceiveHistoryStore.TryRecord(
            "Desktop A",
            new IncomingTransferResult.Completed(completed.TransferId, persistedItems),
            TransferPresentation.TextPreview(items));
        var entry = Assert.ContainsSingle(ReceiveHistoryStore.Entries, "改名项按文件入史。");
        Assert.AreEqual("photo.png", entry.FileName);
        Assert.AreEqual(path, entry.Path);

        // 零删源：交付门不入（改名项零写回零删源），文件保留。
        Assert.IsTrue(File.Exists(path), "改名项按文件落盘保留（零删源）。");
    }
}
