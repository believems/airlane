using AirLane.Models;
using AirLane.Services.Activation;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

/// <summary>
/// TrustedOnly 档拒收非信任设备的可见提示：每设备每会话一次（进程内存
/// 指纹去重，重启清零）——同设备反复重试不重复打扰；取消信任后同会话
/// 再拒仍静默（会话记忆不清除，重提示既知拒收是纯打扰）。走 Transfers
/// 通知分类门控（NotificationGate.CanShow），关闭即静默且不占用会话
/// 记忆——开启后下一次拒收可提示。通知经应用通知中心呈现（系统不支持
/// 时自动降级托盘气泡）；投递失败不回滚会话记忆（诊断留痕，拒收必然
/// 再来），返回值语义＝本次是否占用会话提示机会。
/// </summary>
static class TrustedOnlyRejectionNotifier
{
    private static readonly Lock Gate = new();
    // 与 TrustedDeviceStore.Contains 的归一化口径对齐，防变体指纹绕过会话节流。
    private static readonly HashSet<string> Notified = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>
    /// 拒收判据纯函数：门卫 Reject 且访问模式为 TrustedOnly（off 档是用户
    /// 明确全关，保持静默）。coordinator 接线与单测共用。
    /// </summary>
    public static bool IsTrustedOnlyRejection(ReceiveAccessDecision decision, ReceiveAccessMode mode) =>
        decision == ReceiveAccessDecision.Reject && mode == ReceiveAccessMode.TrustedOnly;

    /// <summary>
    /// 会话内该指纹首次拒收发通知，后续静默。getIntl 缺席（宿主未装配）时
    /// 会话记忆照常占用、只留诊断不弹通知。
    /// </summary>
    public static bool NotifyOnce(
        Func<IntlAccessor>? getIntl,
        AppSettings settings,
        string fingerprint,
        string deviceAlias)
    {
        if (!NotificationGate.CanShow(settings, NotificationCategory.Transfers))
            return false;

        lock (Gate)
        {
            if (!Notified.Add(fingerprint))
                return false;
        }

        if (getIntl is not { } resolve)
        {
            AppNotificationService.WriteDiagnostic(
                $"Trusted-only rejection notice for {deviceAlias} ({fingerprint}) skipped: intl accessor unavailable.");
            return true;
        }

        try
        {
            var t = resolve();
            if (!AppNotificationService.TryShow(
                    t.Message(new("App", "TrustedOnlyRejectionTitle")),
                    t.Message(new("App", "TrustedOnlyRejectionMessage"), ("device", deviceAlias)),
                    "trusted-only-rejection"))
            {
                AppNotificationService.WriteDiagnostic(
                    $"Could not deliver the trusted-only rejection notice for {deviceAlias} ({fingerprint}).");
            }

            return true;
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not show the trusted-only rejection notice", exception);
            return true;
        }
    }
}
