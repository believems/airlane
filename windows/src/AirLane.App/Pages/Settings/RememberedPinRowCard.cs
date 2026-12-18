using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Controls.SettingsCardElement;
using static AirLane.Pages.Settings.SettingsSectionVisuals;

namespace AirLane.Pages.Settings;

/// <summary>
/// 「已记住 PIN 的设备」清除-only 管理面行卡：别名＋12 位指纹
/// 短缀＋offline 标注＋仅「清除」；PIN 值永不显示（行模型不承载值，见
/// <see cref="RememberedPinRow"/>）。孤儿 dim 只作用于信息区文字（别名＋
/// 短缀＋offline——清除按钮保持正常观感可点）；解密失败行内标「需重记」。
/// 静态构建出口（FilePreviewProviderContent 同模式）：行卡的 dim 边界契约
/// 经无头 UI 测试渲染锁定。
/// </summary>
internal static class RememberedPinRowCard
{
    /// <summary>孤儿 dim 透明度（沿用禁用态 0.36 惯例）：仅作用信息区文字。</summary>
    internal const double OrphanDimOpacity = 0.36;

    internal static SettingsCardElement Create(IntlAccessor t, RememberedPinRow row)
    {
        var clear = t.Message(new("App", "SettingsRememberedPinClear"));
        // 在线行保持纯字符串信息区（与信任列表行完全同构）；孤儿行的信息区
        // 经属性 setter 传 dim TextBlock（object 属性收 Element——NavigationView
        // Header 同式）——Opacity 不落在整卡，清除按钮不被连带置灰。
        return (SettingsCard(
                headerIcon: HeaderGlyph(AppIcons.Contact),
                isClickEnabled: false,
                isActionIconVisible: false,
                content: HStack(8,
                    row.NeedsReenter
                        ? TextBlock(t.Message(new("App", "RememberedPinNeedsReenter")))
                            .Foreground(Theme.SystemCritical)
                        : null,
                    Button(
                            HStack(8,
                                Icon(AppIcons.Delete).AccessibilityHidden(),
                                TextBlock(clear)),
                            () => TrustedDeviceStore.RemovePin(row.Fingerprint))
                        .AutomationName($"{clear}, {row.Alias}")))
            with
        {
            // 信息区 TextBlock 与字符串呈现同字面（header=Body 14、description=
            // Caption 12，视觉零漂移；Typography 测试锁定）——dim 走 Opacity
            // 不动前景色。
            Header = row.IsOffline ? Body(row.Alias).Opacity(OrphanDimOpacity) : row.Alias,
            Description = row.IsOffline
                ? Caption($"{row.FingerprintPrefix} · {t.Message(new("App", "RememberedPinOffline"))}")
                    .Opacity(OrphanDimOpacity)
                : row.FingerprintPrefix,
        }).HAlign(HorizontalAlignment.Stretch);
    }
}
