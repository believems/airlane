using AirLane.Utilities;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 设备间剪贴板文本送达编排：写回一次＋剪贴板专用完成通知恰一条（标题=
/// 已收到来自来源的剪贴板、正文=折叠预览，与 Web 剪贴板文本同源口径）；
/// 长文本折叠截断与 Web 路径同行为。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class ClipboardTextReceiveFlowTests
{
    [TestMethod]
    public async Task TextDeliveryWritesBackAndNotifiesExactlyOnce()
    {
        var written = new List<string>();
        var notified = new List<(string Title, string Body, string Kind)>();

        var delivered = await Services.Transfers.ClipboardTextReceiveFlow.DeliverAsync(
            "hello device clipboard",
            "小Y 的 Mac",
            () => new IntlAccessor("zh-CN", global::AirLane.AppShell.Resources, new MessageCache()),
            (title, body, kind) => notified.Add((title, body, kind)),
            text => { written.Add(text); return Task.CompletedTask; });

        Assert.IsTrue(delivered);
        Assert.AreEqual("hello device clipboard", Assert.ContainsSingle(written));
        var notification = Assert.ContainsSingle(notified);
        Assert.AreEqual("已收到来自 小Y 的 Mac 的剪贴板", notification.Title);
        Assert.AreEqual("hello device clipboard", notification.Body);
        Assert.AreEqual("clipboard-received", notification.Kind);
    }

    /// <summary>通知出口为无操作（分类未命中时注入的出口）时写回照常执行——写回不受门控影响。</summary>
    [TestMethod]
    public async Task WriteBackProceedsWhenTheNotificationExitIsANoOp()
    {
        var written = new List<string>();

        var delivered = await Services.Transfers.ClipboardTextReceiveFlow.DeliverAsync(
            "text",
            "peer",
            () => new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache()),
            static (_, _, _) => { },
            text => { written.Add(text); return Task.CompletedTask; });

        Assert.IsTrue(delivered);
        Assert.AreEqual("text", Assert.ContainsSingle(written), "通知为无操作出口时写回照常执行。");
    }

    [TestMethod]
    public void LongTextPreviewIsFoldedAndTruncated()
    {
        var text = string.Join(" ", Enumerable.Repeat("word", 40)) + "\n\n tail";

        var preview = Services.Transfers.ClipboardTextReceiveFlow.PreviewText(text);

        Assert.AreEqual(80 + 1, preview.Length, "折叠预览取 80 字符+省略号（与 Web 剪贴板文本同源）。");
        Assert.IsTrue(preview.EndsWith('…'), "超长预览以省略号收尾。");
        Assert.IsFalse(preview.Contains('\n'), "预览折叠空白换行。");
    }
}
