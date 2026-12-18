using AirLane.Services.Activation;
using AirLane.Services.Platform;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Automation;

/// <summary>
/// 自动链路（剪贴板/截图同步）遇对端 PIN 拒收的可见提示（D7 兜底）：同一
/// 目标指纹在窗口内只提示一次——剪贴板高频变化不得触发通知风暴；该设备
/// 任一发送成功后经 <see cref="Reset"/> 清除去抖键，下次被拒可再提醒（I3）。
/// 通知经应用通知中心呈现（后台动作不依赖前台窗口），拒绝详情进诊断日志。
/// </summary>
static class PeerPinNotice
{
    private static readonly TimeSpan Interval = TimeSpan.FromMinutes(10);
    private static readonly Lock Gate = new();
    private static readonly Dictionary<string, DateTime> LastNotified = [];

    /// <summary>
    /// 窗口内首次调用弹应用通知，后续静默。savedPinRejected＝true 表示已携带
    /// 保存的设备级 PIN 但被拒（引导更新）；false 表示未配置（引导配置）。
    /// getIntl 缺席（宿主未装配）时只留日志不弹通知。分类门控（剪贴板同步
    /// 分类）在剪贴板/截图同步的调用点，此处不重复判据。
    /// </summary>
    public static bool NotifyOnce(
        Func<IntlAccessor>? getIntl,
        string fingerprint,
        string deviceAlias,
        bool savedPinRejected)
    {
        var now = DateTime.UtcNow;
        var key = Normalize(fingerprint);
        lock (Gate)
        {
            if (LastNotified.TryGetValue(key, out var last) && now - last < Interval)
                return false;
            LastNotified[key] = now;
        }

        AppDiagnostics.Write(
            Microsoft.Extensions.Logging.LogLevel.Warning,
            "auto-sync",
            $"Auto sync to {deviceAlias} ({fingerprint}) blocked by the peer PIN ({(savedPinRejected ? "saved PIN rejected" : "no device PIN configured")}).");

        if (getIntl is not { } resolve)
            return false;

        try
        {
            var t = resolve();
            AppNotificationService.Show(
                t.Message(new("App", "AutoSyncPinNoticeTitle")),
                t.Message(
                    new("App", savedPinRejected ? "AutoSyncPinRejected" : "AutoSyncPinNotConfigured"),
                    ("device", deviceAlias)),
                "auto-sync-pin-blocked");
            return true;
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not show the auto-sync PIN notice", exception);
            return false;
        }
    }

    /// <summary>
    /// 该设备任一发送成功后调用（I3）：清除其去抖键，下次被拒可再提醒。
    /// 键与 <see cref="NotifyOnce"/> 同一归一化口径（Trim＋ToUpperInvariant，
    /// 与 TrustedDeviceStore.Normalize 同族——指纹大小写/空白形态不影响判定）。
    /// </summary>
    public static void Reset(string fingerprint)
    {
        lock (Gate)
            LastNotified.Remove(Normalize(fingerprint));
    }

    /// <summary>键归一化：与 TrustedDeviceStore.Normalize 同式同族（Trim＋ToUpperInvariant）。</summary>
    private static string Normalize(string fingerprint) => fingerprint.Trim().ToUpperInvariant();
}
