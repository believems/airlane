using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Controls.SettingsCardElement;
using static AirLane.Controls.SettingsExpanderElement;
using static AirLane.Pages.Settings.SettingsSectionVisuals;

namespace AirLane.Pages.Settings;

sealed record AutomationSettingsSectionProps(
    AppSettings Settings,
    IReadOnlyList<LocalSendDotNet.LocalSendDevice> Devices,
    Action<Func<AppSettings, AppSettings>> UpdateSettings);

/// <summary>自动化区（0.2b）：截图监视发送开关与唯一目标设备。</summary>
sealed class AutomationSettingsSection : Component<AutomationSettingsSectionProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        return SettingsGroup(
            t.Message(new("App", "SettingsAutomation")),
            SettingsCard(
                header: t.Message(new("App", "SettingsScreenshotSync")),
                description: t.Message(new("App", "SettingsScreenshotSyncDescription")),
                headerIcon: HeaderGlyph(AppIcons.Camera),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.ScreenshotSyncEnabled, value =>
                        Props.UpdateSettings(settings => settings with { ScreenshotSyncEnabled = value }))
                    .AutomationName(t.Message(new("App", "SettingsScreenshotSync")))
                    .AutomationId("Settings.Automation.ScreenshotSync")
                    .HelpText(t.Message(new("App", "SettingsScreenshotSyncDescription")))),
            ScreenshotTargetExpander(t));
    }

    /// <summary>
    /// 目标设备单选：勾选即替换唯一目标（对齐 macOS 截图单设备+trusted 约束；
    /// 单选形态天然不提供 broadcast 入口）。已保存但离线的目标静默保留。
    /// </summary>
    private Element ScreenshotTargetExpander(IntlAccessor t)
    {
        var selected = Props.Settings.ScreenshotSyncTargetFingerprint;
        Element[] items = Props.Devices.Count == 0
            ? [SettingsCard(
                    header: t.Message(new("App", "SettingsScreenshotSyncTargetEmpty")),
                    isClickEnabled: false,
                    isActionIconVisible: false,
                    content: null)
                .HAlign(HorizontalAlignment.Stretch)]
            : [.. Props.Devices
                .OrderBy(static device => device.Alias, StringComparer.CurrentCulture)
                .Select(device => SettingsCard(
                        header: device.Alias,
                        description: device.Fingerprint.Length > 12
                            ? device.Fingerprint[..12]
                            : device.Fingerprint,
                        headerIcon: HeaderGlyph(AppIcons.Contact),
                        isClickEnabled: false,
                        isActionIconVisible: false,
                        content:
                        CheckBox((bool?)selected?.Equals(device.Fingerprint, StringComparison.OrdinalIgnoreCase) == true,
                                value => Props.UpdateSettings(settings => settings with
                                {
                                    ScreenshotSyncTargetFingerprint = value == true
                                        ? device.Fingerprint.Trim().ToUpperInvariant()
                                        : selected?.Equals(device.Fingerprint, StringComparison.OrdinalIgnoreCase) == true
                                            ? null
                                            : settings.ScreenshotSyncTargetFingerprint,
                                }))
                            .AutomationName(t.Message(
                                new("App", "SettingsScreenshotSyncTargetDevice"),
                                ("device", device.Alias))))
                    .HAlign(HorizontalAlignment.Stretch))];
        return SettingsExpander(
                content: null,
                headerIcon: HeaderGlyph(AppIcons.Send),
                items: items)
            .AutomationId("Settings.Automation.ScreenshotTarget") with
        {
            Header = t.Message(new("App", "SettingsScreenshotSyncTarget")),
            Description = t.Message(new("App", "SettingsScreenshotSyncTargetDescription")),
        };
    }
}
