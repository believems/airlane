using AirLane.Services.Activation;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 通知动作钮路由契约：Accept 的 overlay 分派判据（文本（含剪贴板文本形态，
/// 保留正文展示）与剪贴板图片形态（写回＋剪贴板同步单发与确认卡同源）经
/// overlay 统一路由——通知入口与确认卡入口同一分派，不出现经通知接受绕开
/// 剪贴板路由的同族残留；普通文件无写回语义，维持后台接受）；策略拒收通知
/// 三个处置动作（信任该设备/开启接收/打开设置）的参数路由（ParseActivation）
/// 与信任钮形态判据（OffersTrustAction——空指纹不显示信任钮）。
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

    [TestMethod]
    public void TrustDeviceActionRoutesWithFingerprintAndAlias()
    {
        var activation = AppNotificationService.ParseActivation(new Dictionary<string, string>
        {
            ["action"] = "policy-trust-device",
            ["kind"] = "policy-rejection-untrusted",
            ["fingerprint"] = "ABC123",
            ["alias"] = "客厅 Mac",
        });

        Assert.AreEqual(new AppNotificationActivation.TrustDevice("ABC123", "客厅 Mac"), activation,
            "信任动作路由携带指纹与别名（信任写入的输入）。");
    }

    [TestMethod]
    public void TrustDeviceActionWithoutFingerprintFallsBackToOpen()
    {
        var activation = AppNotificationService.ParseActivation(new Dictionary<string, string>
        {
            ["action"] = "policy-trust-device",
            ["alias"] = "Unknown",
        });

        Assert.AreEqual(new AppNotificationActivation.Open(), activation,
            "缺指纹的信任动作无可信任对象，退化为还原主窗（不产生半吊生载荷）。");
    }

    [TestMethod]
    public void EnableReceivingAndOpenSettingsActionsRouteWithoutParameters()
    {
        Assert.AreEqual(new AppNotificationActivation.EnableReceiving(),
            AppNotificationService.ParseActivation(new Dictionary<string, string> { ["action"] = "policy-enable-receiving" }),
            "开启接收动作路由（处置为切回 Ask 档）。");
        Assert.AreEqual(new AppNotificationActivation.OpenSettings(),
            AppNotificationService.ParseActivation(new Dictionary<string, string> { ["action"] = "open-settings" }),
            "打开设置动作路由（处置为导航设置页）。");
        Assert.AreEqual(new AppNotificationActivation.Open(),
            AppNotificationService.ParseActivation(new Dictionary<string, string> { ["action"] = "unknown-action" }),
            "未知动作退化为还原主窗。");
    }

    [TestMethod]
    public void TrustButtonRequiresUntrustedReasonAndUsableFingerprint()
    {
        Assert.IsTrue(AppNotificationService.OffersTrustAction(TransferDeclineReason.Untrusted, "ABC123"),
            "untrusted 且携带指纹：给「信任该设备」钮。");
        Assert.IsFalse(AppNotificationService.OffersTrustAction(TransferDeclineReason.Untrusted, null),
            "空指纹无可信任对象：不显示信任钮。");
        Assert.IsFalse(AppNotificationService.OffersTrustAction(TransferDeclineReason.Untrusted, "  "),
            "空白指纹同空指纹口径。");
        Assert.IsFalse(AppNotificationService.OffersTrustAction(TransferDeclineReason.ReceivingOff, "ABC123"),
            "receiving-off 档无信任语义：不给信任钮。");
        Assert.IsFalse(AppNotificationService.OffersTrustAction(TransferDeclineReason.Unspecified, "ABC123"),
            "未指明原因不出现处置钮形态。");
    }
}
