using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 通知动作钮 Accept 的 overlay 分派判据：文本（含剪贴板文本形态，保留
/// 正文展示）与剪贴板图片形态（写回＋剪贴板同步单发与确认卡同源）经
/// overlay 统一路由——通知入口与确认卡入口同一分派，不出现经通知接受
/// 绕开剪贴板路由的同族残留；普通文件无写回语义，维持后台接受。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class NotificationAcceptRoutingTests
{
    private static IncomingItem Item(
        string fileName,
        string contentType,
        long size = 1024) => new(
        "item-1",
        fileName,
        size,
        contentType,
        Sha256: null,
        Preview: null,
        Modified: null,
        Accessed: null);

    [TestMethod]
    public void TextAndClipboardFormsRouteThroughTheOverlay()
    {
        Assert.IsTrue(IncomingTransferCoordinator.RoutesAcceptThroughOverlay(new[] { Item("note.txt", "text/plain") }), "普通文本经 overlay 接受（保留正文展示）。");
        Assert.IsTrue(IncomingTransferCoordinator.RoutesAcceptThroughOverlay(new[] { Item("clipboard.txt", "text/plain") }), "剪贴板文本形态经 overlay 接受。");
        Assert.IsTrue(IncomingTransferCoordinator.RoutesAcceptThroughOverlay(new[] { Item("clipboard.png", "image/png") }), "剪贴板图片形态经 overlay 统一路由（写回＋剪贴板同步单发）。");
        Assert.IsTrue(IncomingTransferCoordinator.RoutesAcceptThroughOverlay(new[] { Item("Clipboard-Image.JPG", "Image/JPEG") }), "jpeg 图片形态同路（判据大小写不敏感）。");
    }

    [TestMethod]
    public void PlainFilesKeepTheBackgroundAcceptPath()
    {
        Assert.IsFalse(IncomingTransferCoordinator.RoutesAcceptThroughOverlay(new[] { Item("report.pdf", "application/pdf") }), "普通文件无写回语义，维持后台 AcceptAsync。");
        Assert.IsFalse(IncomingTransferCoordinator.RoutesAcceptThroughOverlay(new[] { Item("clipboard.png", "image/png"), Item("note.txt", "text/plain") }), "多文件会话非剪贴板形态。");
    }
}
