using AirLane.Models;
using AirLane.Services.History;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// Web 上传 auto-accept 直收多文件会话的完成面入口（与设备间入口同源的逐
/// 文件剪贴板判据）：混带会话判据项写回删源、历史与通用完成面按落盘视图
/// 取项（计数剔除判据项）；全判据会话零落盘项——通用完成面抑制（不出现
/// 零项完成面）。单文件剪贴板形态经负载事件承载不经此入口（ClipboardCapture
/// files.Count==1 门，无双写回）；单文件剪贴板文本带 preview 形态经 prepare
/// 剪贴板文本短路完成（零负载事件），旁路处补读 Preview 写回＋剪贴板同步
/// 分类单发。测试经设置与历史文件重定向落临时文件，写回经委托注入（fake），
/// 通知门控关死不触真实 toast。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class WebSessionCompletionTests
{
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
    }

    [TestCleanup]
    public void TearDown()
    {
        AppSettingsStore.FilePathOverride = null;
        ReceiveHistoryStore.FilePathOverride = null;
        AppDiagnostics.LogDirectoryOverride = null;
        _directory?.Dispose();
    }

    private static IntlAccessor Intl() =>
        new("zh-CN", global::AirLane.AppShell.Resources, new MessageCache());

    private static IncomingItem Offer(string id, string fileName, string contentType, long size) =>
        new(id, fileName, size, contentType, null, null, null, null);

    // 1x1 PNG：图片形态判据对照（无 Preview 载体语义，零写回）。
    private static readonly byte[] Png =
    [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
    ];

    /// <summary>混带会话（clipboard.txt+普通文件）：判据项写回删源、历史仅入普通文件、通用完成面计数取落盘视图。</summary>
    [TestMethod]
    public async Task MixedSessionExcludesClipboardMatchesFromHistoryAndCountsPersistedItemsOnly()
    {
        var clipboardPath = Path.Combine(_directory!.Path, "clipboard.txt");
        await File.WriteAllTextAsync(clipboardPath, "shared snippet");
        var savedPath = Path.Combine(_directory.Path, "web-upload.pdf");
        await File.WriteAllBytesAsync(savedPath, [0x25, 0x50, 0x44, 0x46]);
        var request = WebRequest(
            Offer("b", "clipboard.txt", "text/plain", "shared snippet".Length),
            Offer("a", "web-upload.pdf", "application/pdf", 4));
        var completed = new IncomingTransferResult.Completed(
            Guid.NewGuid(),
            (TransferredContentItem[])
            [
                new TransferredContentItem("b", "clipboard.txt", "shared snippet".Length, clipboardPath),
                new TransferredContentItem("a", "web-upload.pdf", 4, savedPath),
            ]);

        var written = new List<string>();
        var persistedItems = await Services.Transfers.IncomingTransferCoordinator.CompleteWebSessionAsync(
            request,
            completed,
            Intl,
            text => { written.Add(text); return Task.CompletedTask; }).ConfigureAwait(false);

        Assert.AreEqual("shared snippet", Assert.ContainsSingle(written), "判据项在入口写回恰一次。");
        Assert.IsFalse(File.Exists(clipboardPath), "判据项写回后删源（不落盘）。");
        Assert.IsTrue(File.Exists(savedPath), "普通文件照常落盘。");
        var entry = Assert.ContainsSingle(ReceiveHistoryStore.Entries, "历史仅入普通文件（判据项剔除）。");
        Assert.AreEqual("web-upload.pdf", entry.FileName);
        Assert.AreEqual(savedPath, entry.Path);
        Assert.AreEqual(1, persistedItems.Count, "通用完成面计数取落盘视图（判据项剔除）。");
        Assert.AreEqual("a", persistedItems[0].ItemId, "落盘视图仅普通文件。");
    }

    /// <summary>全判据会话：逐项写回（后写覆盖前写）删源，历史零入账，落盘视图为空——通用完成面零项抑制。</summary>
    [TestMethod]
    public async Task AllClipboardSessionSuppressesTheGenericCompletionFaceWithZeroPersistedItems()
    {
        var firstPath = Path.Combine(_directory!.Path, "clipboard.txt");
        await File.WriteAllTextAsync(firstPath, "first payload");
        var secondPath = Path.Combine(_directory.Path, "1736822400000.txt");
        await File.WriteAllTextAsync(secondPath, "second payload");
        var request = WebRequest(
            Offer("z", "clipboard.txt", "text/plain", "first payload".Length),
            Offer("a", "1736822400000.txt", "text/plain", "second payload".Length));
        var completed = new IncomingTransferResult.Completed(
            Guid.NewGuid(),
            (TransferredContentItem[])
            [
                new TransferredContentItem("z", "clipboard.txt", "first payload".Length, firstPath),
                new TransferredContentItem("a", "1736822400000.txt", "second payload".Length, secondPath),
            ]);

        var written = new List<string>();
        var persistedItems = await Services.Transfers.IncomingTransferCoordinator.CompleteWebSessionAsync(
            request,
            completed,
            Intl,
            text => { written.Add(text); return Task.CompletedTask; }).ConfigureAwait(false);

        Assert.AreEqual(2, written.Count, "逐判据项各写回一次。");
        Assert.AreEqual("second payload", written[0], "排序首位先写。");
        Assert.AreEqual("first payload", written[1], "排序末位后写（末次胜出）。");
        Assert.IsFalse(File.Exists(firstPath), "判据项写回后删源。");
        Assert.IsFalse(File.Exists(secondPath), "判据项写回后删源。");
        Assert.IsEmpty(ReceiveHistoryStore.Entries, "全判据会话历史零入账。");
        Assert.IsEmpty(persistedItems, "落盘视图为空——通用完成面零项抑制（剪贴板同步单发承载）。");
    }

    /// <summary>单文件剪贴板文本带 preview（prepare 剪贴板文本短路完成、零负载事件——内容仅存 Preview）：旁路处补读写回恰一次，无落盘副本不入史。</summary>
    [TestMethod]
    public async Task PreviewClipboardTextIsDeliveredOnceWithoutHistory()
    {
        var written = new List<string>();
        var withPreview = (IncomingItem[])
            [new IncomingItem("a", "clipboard.txt", 18, "text/plain", null, "web clipboard snippet", null, null)];
        await Services.Transfers.IncomingTransferCoordinator.DeliverWebPreviewClipboardTextAsync(
            withPreview, "Web browser", Intl, text => { written.Add(text); return Task.CompletedTask; }).ConfigureAwait(false);
        Assert.AreEqual("web clipboard snippet", Assert.ContainsSingle(written), "prepare 短路形态内容仅存 Preview：补读写回恰一次。");

        // 形态判据精确性：无 preview 文本三元组与图片形态零写回（负载事件承载）。
        var withoutPreview = (IncomingItem[])
            [new IncomingItem("b", "clipboard.txt", 18, "text/plain", null, null, null, null)];
        await Services.Transfers.IncomingTransferCoordinator.DeliverWebPreviewClipboardTextAsync(
            withoutPreview, "Web browser", Intl, text => { written.Add(text); return Task.CompletedTask; }).ConfigureAwait(false);
        var imageForm = (IncomingItem[])
            [new IncomingItem("c", "clipboard.png", Png.Length, "image/png", null, "not text", null, null)];
        await Services.Transfers.IncomingTransferCoordinator.DeliverWebPreviewClipboardTextAsync(
            imageForm, "Web browser", Intl, text => { written.Add(text); return Task.CompletedTask; }).ConfigureAwait(false);
        Assert.AreEqual(1, written.Count, "无 preview 文本与图片形态零写回。");

        Assert.IsEmpty(ReceiveHistoryStore.Entries, "无落盘副本不入史。");
    }

    private static IncomingTransferRequest WebRequest(params IncomingItem[] items) => new(
        Guid.NewGuid(),
        Guid.NewGuid(),
        "session",
        new LocalSendDevice(
            "Web browser",
            "2.2",
            null,
            LocalSendDeviceType.Web,
            "FINGERPRINT",
            false,
            (DeviceEndpoint[])[],
            DateTimeOffset.UtcNow),
        items,
        DateTimeOffset.UtcNow);
}
