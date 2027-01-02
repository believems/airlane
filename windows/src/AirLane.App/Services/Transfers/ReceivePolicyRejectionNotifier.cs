using AirLane.Models;
using AirLane.Services.Activation;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

/// <summary>
/// 策略拒收提示器（TrustedOnly/Off 两档自动拒收的可见提示）：每（归一化指纹,
/// 原因）10 分钟窗一次——同键窗内反复重试折叠为一次提示，跨窗可再提示（用户
/// 关错过唯一提示后仍可被告知）；不同原因独立计数。指纹 Trim＋大小写折叠
/// 归一（TrustedDeviceStore.Normalize 同口径），空指纹用固定哨兵键（不可区分
/// 的未知发送方共享一窗）。窗记录有界：访问时惰性清理过窗键，键数上限 256
/// （超限淘汰最旧键——淘汰只影响该键「跨窗再提示」的时点，不影响在窗键的
/// 节流）。走 Transfers 通知分类门控（NotificationGate.CanShow），关闭即静默
/// 且不记账——开启后下一次拒收可提示。通知经应用通知中心呈现（系统不支持时
/// 降级托盘气泡；气泡无内联按钮，处置动作仍可在设置页完成）；投递失败不回滚
/// 窗记录（拒收必然再来，纯重试提示是打扰），返回值语义＝本次是否占用提示
/// 机会。
/// </summary>
static class ReceivePolicyRejectionNotifier
{
    /// <summary>同（指纹, 原因）两次提示的最小间隔；恰达窗口边界即放行再提示（半开窗语义）。</summary>
    internal static TimeSpan ThrottleWindow { get; set; } = TimeSpan.FromMinutes(10);

    /// <summary>时钟注入（测试收紧窗口与推进时间用；默认墙钟）。</summary>
    internal static Func<DateTimeOffset> Clock { get; set; } = static () => DateTimeOffset.UtcNow;

    /// <summary>空指纹请求的节流键哨兵（协议面 prepare 指纹恒非空，防御性兜底；非指纹值，仅作键与诊断占位）。</summary>
    internal const string MissingFingerprintKey = "(missing-fingerprint)";

    /// <summary>窗记录的键数上限：超限淘汰最旧键（无界增长防御）。</summary>
    internal const int MaxTrackedKeys = 256;

    private static readonly Lock Gate = new();
    // 键=（折叠指纹, 原因）→最近一次提示时刻；访问时惰性清理过窗键、超限
    // 淘汰最旧键后，窗内命中即静默。
    private static readonly Dictionary<(string Fingerprint, TransferDeclineReason Reason), DateTimeOffset> Notified = new();

    /// <summary>当前窗记录键数（测试观察面：惰性清理与上限淘汰的计数锚点）。</summary>
    internal static int TrackedKeyCount
    {
        get { lock (Gate) return Notified.Count; }
    }

    /// <summary>
    /// 拒收判据纯函数：门卫 Reject 且访问模式为 TrustedOnly 或 Off（off 档与
    /// trusted_only 档同样提示——双端统一口径：用户需知道「谁试图发送、为何
    /// 被拦」才能指导对端）。coordinator 接线与单测共用。
    /// </summary>
    public static bool IsPolicyRejection(ReceiveAccessDecision decision, ReceiveAccessMode mode) =>
        decision == ReceiveAccessDecision.Reject
            && mode is ReceiveAccessMode.TrustedOnly or ReceiveAccessMode.Off;

    /// <summary>
    /// 窗内该（指纹, 原因）首次拒收发通知（带处置动作钮），窗内后续静默；
    /// 门控关闭静默且不记账； getIntl 缺席（宿主未装配）时窗记录照常占用、
    /// 只留诊断不弹通知。
    /// </summary>
    public static bool NotifyOnce(
        Func<IntlAccessor>? getIntl,
        AppSettings settings,
        string? fingerprint,
        string deviceAlias,
        TransferDeclineReason reason)
    {
        // 原因未指明（非策略路径）不提示：判据已由 IsPolicyRejection 在调用侧
        // 收窄，此处防御性再收口。
        if (reason is not (TransferDeclineReason.Untrusted or TransferDeclineReason.ReceivingOff))
            return false;
        if (!NotificationGate.CanShow(settings, NotificationCategory.Transfers))
            return false;

        var key = (Fingerprint: Normalize(fingerprint), Reason: reason);
        lock (Gate)
        {
            var now = Clock();
            // 访问时惰性清理：过窗键（间隔 ≥ 窗长，与放行阈值同口径）已无节流
            // 意义，顺手剔除——窗记录不随时间无界累积。
            var expired = Notified.Where(pair => now - pair.Value >= ThrottleWindow)
                .Select(static pair => pair.Key)
                .ToArray();
            foreach (var stale in expired)
                Notified.Remove(stale);
            if (Notified.ContainsKey(key))
                return false;
            // 上限淘汰：记录前淘汰最旧键（提示时刻最早；最旧键大概率已过窗），
            // 键数恒 ≤ 上限。
            while (Notified.Count >= MaxTrackedKeys)
                Notified.Remove(Notified.MinBy(static pair => pair.Value).Key);
            Notified[key] = now;
        }

        if (getIntl is not { } resolve)
        {
            AppNotificationService.WriteDiagnostic(
                $"Policy rejection notice for {deviceAlias} ({key.Fingerprint}, reason {TransferPresentation.DeclineShortCode(reason)}) skipped: intl accessor unavailable.");
            return true;
        }

        try
        {
            var t = resolve();
            var (titleKey, messageKey) = reason == TransferDeclineReason.ReceivingOff
                ? ("ReceivingOffRejectionTitle", "ReceivingOffRejectionMessage")
                : ("TrustedOnlyRejectionTitle", "TrustedOnlyRejectionMessage");
            if (!AppNotificationService.ShowPolicyRejection(
                    t.Message(new("App", titleKey)),
                    t.Message(new("App", messageKey), ("device", deviceAlias)),
                    reason == TransferDeclineReason.Untrusted ? "policy-rejection-untrusted" : "policy-rejection-receiving-off",
                    reason,
                    fingerprint,
                    deviceAlias,
                    t.Message(new("App", "TrustAction")),
                    t.Message(new("App", "EnableReceivingAction")),
                    t.Message(new("App", "OpenSettingsAction"))))
            {
                AppNotificationService.WriteDiagnostic(
                    $"Could not deliver the policy rejection notice for {deviceAlias} ({key.Fingerprint}).");
            }

            return true;
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not show the policy rejection notice", exception);
            return true;
        }
    }

    // 与 TrustedDeviceStore.Normalize 的归一口径对齐（Trim＋大写折叠），防变体
    // 指纹绕过节流窗。
    private static string Normalize(string? fingerprint) =>
        string.IsNullOrWhiteSpace(fingerprint) ? MissingFingerprintKey : fingerprint.Trim().ToUpperInvariant();
}
