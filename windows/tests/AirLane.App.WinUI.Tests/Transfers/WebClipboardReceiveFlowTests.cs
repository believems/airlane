using AirLane.Services.History;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// Web 剪贴板形态负载的交付分派：图片归一 PNG 写回+图片专用通知（与设备
/// 间 ClipboardImageReceiveFlow 同标题/正文口径）；文本解码写回+文本专用
/// 通知（与设备间 ClipboardTextReceiveFlow 同标题/正文口径——正文=折叠
/// 预览）。写回与通知经委托注入捕获。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class WebClipboardReceiveFlowTests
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

    [TestMethod]
    public async Task ImageDeliveryNormalizesAndNotifiesSameAsDeviceClipboardSync()
    {
        var written = new List<byte[]>();
        var notified = new List<(string Title, string Body, string Kind)>();

        var delivered = await Services.Transfers.WebClipboardReceiveFlow.DeliverAsync(
            new ClipboardDelivery(IsImage: true, Png),
            "Web browser",
            () => new IntlAccessor("zh-CN", global::AirLane.AppShell.Resources, new MessageCache()),
            (title, body, kind) => notified.Add((title, body, kind)),
            bytes => { written.Add(bytes); return Task.FromResult(true); },
            _ => Task.CompletedTask);

        Assert.IsTrue(delivered);
        var write = Assert.ContainsSingle(written);
        Assert.IsTrue(write.AsSpan(1, 3).SequenceEqual("PNG"u8), "写回负载须为归一后的 PNG。");
        var notification = Assert.ContainsSingle(notified);
        Assert.AreEqual("剪贴板图片", notification.Title, "标题与设备间剪贴板图片单发同源。");
        Assert.AreEqual("已接收来自 Web browser 的剪贴板图片", notification.Body, "正文含来源别名（设备间口径）。");
        Assert.AreEqual("clipboard-image-received", notification.Kind);
    }

    [TestMethod]
    public async Task TextDeliveryDecodesWritesAndNotifiesWithFoldedPreview()
    {
        var written = new List<string>();
        var notified = new List<(string Title, string Body, string Kind)>();
        var payload = "hello web clipboard"u8.ToArray();

        var delivered = await Services.Transfers.WebClipboardReceiveFlow.DeliverAsync(
            new ClipboardDelivery(IsImage: false, payload),
            "Web browser",
            () => new IntlAccessor("zh-CN", global::AirLane.AppShell.Resources, new MessageCache()),
            (title, body, kind) => notified.Add((title, body, kind)),
            _ => Task.FromResult(true),
            text => { written.Add(text); return Task.CompletedTask; });

        Assert.IsTrue(delivered);
        Assert.AreEqual("hello web clipboard", Assert.ContainsSingle(written));
        var notification = Assert.ContainsSingle(notified);
        Assert.AreEqual("已收到来自 Web browser 的剪贴板", notification.Title);
        Assert.AreEqual("hello web clipboard", notification.Body);
        Assert.AreEqual("clipboard-received", notification.Kind);
    }

    [TestMethod]
    public async Task LongTextPreviewIsFoldedAndTruncated()
    {
        var notified = new List<(string Title, string Body, string Kind)>();
        var text = string.Join(" ", Enumerable.Repeat("word", 40)) + "\n\n tail";
        var payload = System.Text.Encoding.UTF8.GetBytes(text);

        await Services.Transfers.WebClipboardReceiveFlow.DeliverAsync(
            new ClipboardDelivery(IsImage: false, payload),
            "Web browser",
            () => new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache()),
            (title, body, kind) => notified.Add((title, body, kind)),
            _ => Task.FromResult(true),
            _ => Task.CompletedTask);

        var body = Assert.ContainsSingle(notified).Body;
        Assert.AreEqual(80 + 1, body.Length, "折叠预览取 80 字符+省略号。");
        Assert.IsTrue(body.EndsWith('…'), "超长预览以省略号收尾。");
        Assert.IsFalse(body.Contains('\n'), "预览折叠空白换行。");
    }
}
