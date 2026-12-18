namespace AirLane.Services.Activation;

/// <summary>
/// 系统通知四分类（覆盖全部发送点）：接收请求（ask 档裁决前的请求提示）、
/// 传输结果（完成+失败，收发两个方向含进度卡）、剪贴板同步（设备间与 Web
/// 来源的剪贴板写回送达＋截图同步链路的提示）、Web 分享（Web 上传完成）。
/// </summary>
enum NotificationCategory
{
    Incoming,
    Transfers,
    ClipboardSync,
    WebShare,
}

/// <summary>
/// 母闸与分类子开关的集中门控（纯函数）：母闸关=全关（子开关置灰但取值
/// 保留），母闸开按分类取子开关。逐发送点调用并注明分类依据；托盘气泡
/// 回退路径经同一入口前置拦截，不走第二套判据。
/// </summary>
static class NotificationGate
{
    public static bool CanShow(AppSettings settings, NotificationCategory category) =>
        settings.NotificationsEnabled
        && category switch
        {
            NotificationCategory.Incoming => settings.NotificationsIncomingEnabled,
            NotificationCategory.Transfers => settings.NotificationsTransfersEnabled,
            NotificationCategory.ClipboardSync => settings.NotificationsClipboardSyncEnabled,
            NotificationCategory.WebShare => settings.NotificationsWebShareEnabled,
            _ => false,
        };

    /// <summary>
    /// 委托注入流（剪贴板/Web 剪贴板接收编排）的通知出口：命中分类返回
    /// <see cref="AppNotificationService.Show"/>，未命中返回无操作——流本身
    /// 保持零设置依赖，写回动作不受通知门控影响。
    /// </summary>
    public static Action<string, string, string> ShowOrIgnore(
        AppSettings settings,
        NotificationCategory category) =>
        CanShow(settings, category) ? AppNotificationService.Show : Ignore;

    private static void Ignore(string title, string message, string kind)
    {
    }
}
