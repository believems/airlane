using AirLane.Services.Activation;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 剪贴板形态接收完成通知的路由契约（对齐 macOS 会话级剪贴板短路无来源
/// 判别＋确认管线无 Web 分流）：剪贴板形态（文本/图片，含 Web 来源的确认
/// 管线）归剪贴板同步分类且抑制通用 receive-complete（单发专用一条）；
/// 非剪贴板形态的 Web 走 Web 分享分类的通用完成面（Web 剪贴板形态的
/// auto-accept 主路径由负载事件经剪贴板同步单发承载，不经此路由）；其余
/// 走传输结果分类。门控联动：关 ClipboardSync（母闸开）时剪贴板形态（含
/// Web 来源）零通知；关 Transfers 不影响剪贴板通知通道。
/// </summary>
[TestClass]
public sealed class ReceiveCompleteRoutingTests
{
    [TestMethod]
    public void DeviceToDeviceClipboardFormRoutesToClipboardSyncAndSuppressesTheGenericComplete()
    {
        var (category, suppressGeneric) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: false, clipboardForm: true);

        Assert.AreEqual(NotificationCategory.ClipboardSync, category, "设备间剪贴板形态的完成通知归剪贴板同步分类。");
        Assert.IsTrue(suppressGeneric, "设备间剪贴板形态抑制通用 receive-complete（单发专用一条）。");
    }

    /// <summary>ask 档确认管线的 Web 剪贴板形态与设备来源同路（Mac 会话级短路无来源判别）。</summary>
    [TestMethod]
    public void WebClipboardFormRoutesToClipboardSyncAndSuppressesTheGenericComplete()
    {
        var (category, suppressGeneric) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: true, clipboardForm: true);

        Assert.AreEqual(NotificationCategory.ClipboardSync, category, "Web 剪贴板形态（ask 档确认管线）的完成通知归剪贴板同步分类。");
        Assert.IsTrue(suppressGeneric, "Web 剪贴板形态抑制通用 receive-complete（写回编排单发专用一条）。");
    }

    /// <summary>恰一条：剪贴板形态路由为单通道——通用面抑制＋专用通知归同一分类开关，不出现双发（Web 来源同路）。</summary>
    [TestMethod]
    public void ClipboardFormCompletesThroughExactlyOneChannel()
    {
        var (category, suppressGeneric) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: true, clipboardForm: true);

        var genericChannelOpen = !suppressGeneric && NotificationGate.CanShow(
            AppSettings.Default with { NotificationsTransfersEnabled = false },
            NotificationCategory.Transfers);
        var webChannelOpen = !suppressGeneric && NotificationGate.CanShow(
            AppSettings.Default with { NotificationsTransfersEnabled = false },
            NotificationCategory.WebShare);
        var specializedChannelOpen = NotificationGate.CanShow(
            AppSettings.Default with { NotificationsTransfersEnabled = false },
            category);
        Assert.IsFalse(genericChannelOpen, "通用完成通道须被抑制。");
        Assert.IsFalse(webChannelOpen, "Web 分享通用完成通道同样被抑制——ask 档 Web 剪贴板不走 WebShare 单发。");
        Assert.IsTrue(specializedChannelOpen, "剪贴板专用通道独立于传输结果分类开关。");
    }

    /// <summary>非剪贴板形态的 Web（普通 Web 文件/文本上传）维持 Web 分享分类的通用完成面单发。</summary>
    [TestMethod]
    public void PlainWebTransfersKeepTheWebShareGenericComplete()
    {
        var (webCategory, webSuppress) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: true, clipboardForm: false);

        Assert.AreEqual(NotificationCategory.WebShare, webCategory);
        Assert.IsFalse(webSuppress);
    }

    [TestMethod]
    public void PlainDeviceTransfersKeepTheTransfersCategory()
    {
        var (category, suppressGeneric) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: false, clipboardForm: false);

        Assert.AreEqual(NotificationCategory.Transfers, category);
        Assert.IsFalse(suppressGeneric);
    }

    /// <summary>关 ClipboardSync（母闸开）＋剪贴板形态（含 Web 来源确认管线）：通用面已抑制、专用通道被分类闸关闭＝零通知。</summary>
    [TestMethod]
    public void ClipboardSyncOffWithMasterOnYieldsZeroNotificationsForClipboardForms()
    {
        var settings = AppSettings.Default with { NotificationsEnabled = true, NotificationsClipboardSyncEnabled = false };

        var (deviceCategory, deviceSuppress) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: false, clipboardForm: true);
        var (webCategory, webSuppress) = IncomingTransferCoordinator.RouteReceiveComplete(fromWeb: true, clipboardForm: true);

        Assert.IsTrue(deviceSuppress, "通用完成面抑制成立的前提。");
        Assert.IsFalse(NotificationGate.CanShow(settings, deviceCategory), "专用通道随分类关闭——两通道合计零通知。");
        Assert.IsTrue(webSuppress, "Web 剪贴板形态同走抑制路由。");
        Assert.IsFalse(NotificationGate.CanShow(settings, webCategory), "Web 剪贴板形态的专用通道同样随分类关闭。");
    }

    /// <summary>关 Transfers 不影响剪贴板形态的专用通知通道。</summary>
    [TestMethod]
    public void TransfersOffDoesNotAffectTheClipboardNotificationChannel()
    {
        var settings = AppSettings.Default with { NotificationsEnabled = true, NotificationsTransfersEnabled = false };

        Assert.IsFalse(NotificationGate.CanShow(settings, NotificationCategory.Transfers), "前置：传输结果分类已关。");
        Assert.IsTrue(NotificationGate.CanShow(settings, NotificationCategory.ClipboardSync),
            "剪贴板同步分类独立于传输结果分类开关。");
    }
}
