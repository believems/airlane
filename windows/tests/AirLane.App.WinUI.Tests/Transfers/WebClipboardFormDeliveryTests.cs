using AirLane.Services.Activation;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// Web 剪贴板形态两档交付口径：ask 档（确认管线）路由抑制通用完成面、
/// 专用通知经剪贴板同步分类门控；auto 档（auto-accept 主路径）由负载
/// 事件与 preview 补读路经同一剪贴板同步分类门控（与设备间剪贴板同门
/// 同文案——剪贴板写回通知≠Web 文件完成通知）。两档各写回
/// 一次＋专用通知恰一条；分类闸关＝零通知，写回照常。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class WebClipboardFormDeliveryTests
{
    // 1x1 PNG：图片路径经 WIC 归一须为合法位图。
    private static readonly byte[] Png =
    [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
    ];

    private static IntlAccessor Intl() =>
        new("zh-CN", global::AirLane.AppShell.Resources, new MessageCache());

    /// <summary>ask 档 Web 剪贴板文本：门控归剪贴板同步分类（关 WebShare 不影响），写回一次＋专用通知恰一条。</summary>
    [TestMethod]
    public async Task AskPipelineWebClipboardTextWritesBackAndNotifiesExactlyOnceThroughClipboardSync()
    {
        var (category, suppressGeneric) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: true, clipboardForm: true);
        Assert.AreEqual(NotificationCategory.ClipboardSync, category, "ask 档门控分类=剪贴板同步。");
        Assert.IsTrue(suppressGeneric, "通用完成面抑制＝单发前提。");
        var clipboardSyncOff = AppSettings.Default with { NotificationsEnabled = true, NotificationsClipboardSyncEnabled = false, NotificationsWebShareEnabled = true };
        var webShareOff = AppSettings.Default with { NotificationsEnabled = true, NotificationsClipboardSyncEnabled = true, NotificationsWebShareEnabled = false };
        Assert.IsFalse(NotificationGate.CanShow(clipboardSyncOff, category), "关 ClipboardSync＝ask 档 Web 剪贴板零通知。");
        Assert.IsTrue(NotificationGate.CanShow(webShareOff, category), "关 WebShare 不影响 ask 档 Web 剪贴板通知通道。");

        var written = new List<string>();
        var notified = new List<string>();
        var delivered = await ClipboardTextReceiveFlow.DeliverAsync(
            "web clipboard text",
            "Web 浏览器",
            Intl,
            (title, body, kind) => notified.Add(kind),
            text => { written.Add(text); return Task.CompletedTask; });

        Assert.IsTrue(delivered);
        Assert.AreEqual("web clipboard text", Assert.ContainsSingle(written), "写回恰一次（不受门控影响）。");
        Assert.AreEqual("clipboard-received", Assert.ContainsSingle(notified), "命中门控时专用通知恰一条。");
    }

    /// <summary>ask 档 Web 剪贴板图片：写回编排与设备间同源——写回一次＋图片专用通知恰一条。</summary>
    [TestMethod]
    public async Task AskPipelineWebClipboardImageWritesBackAndNotifiesExactlyOnce()
    {
        await using var directory = new TemporaryDirectory();
        var path = Path.Combine(directory.Path, "clipboard.png");
        await File.WriteAllBytesAsync(path, Png);

        var written = new List<byte[]>();
        var notified = new List<string>();
        var copied = await ClipboardImageReceiveFlow.WriteBackAsync(
            path,
            "Web 浏览器",
            Intl,
            writeBack: image => { written.Add(image); return Task.FromResult(true); },
            notify: (title, body, kind) => notified.Add(kind));

        Assert.IsTrue(copied);
        Assert.AreEqual(1, written.Count, "写回恰一次（归一 PNG）。");
        Assert.AreEqual("clipboard-image-received", Assert.ContainsSingle(notified), "图片专用通知恰一条。");
    }

    /// <summary>auto 档 Web 剪贴板文本（负载事件路径）：门控归剪贴板同步分类（关 WebShare 不影响），写回一次＋专用通知恰一条。</summary>
    [TestMethod]
    public async Task AutoAcceptWebClipboardTextUsesTheClipboardSyncGate()
    {
        var clipboardSyncOff = AppSettings.Default with { NotificationsEnabled = true, NotificationsClipboardSyncEnabled = false, NotificationsWebShareEnabled = true };
        var webShareOff = AppSettings.Default with { NotificationsEnabled = true, NotificationsClipboardSyncEnabled = true, NotificationsWebShareEnabled = false };
        Assert.IsFalse(NotificationGate.CanShow(clipboardSyncOff, NotificationCategory.ClipboardSync), "关 ClipboardSync＝auto 档 Web 剪贴板零通知。");
        Assert.IsTrue(NotificationGate.CanShow(webShareOff, NotificationCategory.ClipboardSync), "关 WebShare 不影响 auto 档 Web 剪贴板通知通道。");

        var written = new List<string>();
        var notified = new List<string>();
        var delivered = await WebClipboardReceiveFlow.DeliverAsync(
            new ClipboardDelivery(IsImage: false, "auto accept text"u8.ToArray()),
            "Web 浏览器",
            Intl,
            (title, body, kind) => notified.Add(kind),
            _ => Task.FromResult(true),
            text => { written.Add(text); return Task.CompletedTask; });

        Assert.IsTrue(delivered);
        Assert.AreEqual("auto accept text", Assert.ContainsSingle(written), "写回恰一次（不受门控影响）。");
        Assert.AreEqual("clipboard-received", Assert.ContainsSingle(notified), "命中门控时专用通知恰一条。");
    }

    /// <summary>auto 档 Web 剪贴板图片（负载事件路径，现状口径）：归一写回一次＋图片专用通知恰一条。</summary>
    [TestMethod]
    public async Task AutoAcceptWebClipboardImageWritesBackAndNotifiesExactlyOnce()
    {
        var written = new List<byte[]>();
        var notified = new List<string>();
        var delivered = await WebClipboardReceiveFlow.DeliverAsync(
            new ClipboardDelivery(IsImage: true, Png),
            "Web 浏览器",
            Intl,
            (title, body, kind) => notified.Add(kind),
            bytes => { written.Add(bytes); return Task.FromResult(true); },
            _ => Task.CompletedTask);

        Assert.IsTrue(delivered);
        Assert.AreEqual(1, written.Count, "写回恰一次（归一 PNG）。");
        Assert.AreEqual("clipboard-image-received", Assert.ContainsSingle(notified), "图片专用通知恰一条。");
    }
}
