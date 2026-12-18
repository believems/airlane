using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Controls.SettingsCardElement;
using static AirLane.Controls.SettingsExpanderElement;
using static AirLane.Pages.Settings.SettingsSectionVisuals;

namespace AirLane.Pages.Settings;

sealed record SendSettingsSectionProps(
    AppSettings Settings,
    IReadOnlyList<LocalSendDotNet.LocalSendDevice> Devices,
    Action<Func<AppSettings, AppSettings>> UpdateSettings);

sealed class SendSettingsSection : Component<SendSettingsSectionProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var cards = new List<Element>
        {
            SettingsCard(
                header: t.Message(new("App", "SettingsExpandDragDrop")),
                description: t.Message(new("App", "SettingsExpandDragDropDescription")),
                headerIcon: AnimatedButtons.SettingsDragDropIcon(Props.Settings.ExpandDragDropToEntireApp)
                    .WithKey("settings-drag-drop-icon"),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.ExpandDragDropToEntireApp, value =>
                        Props.UpdateSettings(settings => settings with { ExpandDragDropToEntireApp = value }))
                    .AutomationName(t.Message(new("App", "SettingsExpandDragDrop")))
                    .HelpText(t.Message(new("App", "SettingsExpandDragDropDescription")))),
        };
        // UAC 关闭环境 WinUI XAML drag-drop 管线失效（上游
        // microsoft-ui-xaml #10119）：与发送页同口径的通道差异引导提示
        // （拖拽改走 WM_DROPFILES 原生兜底，仅本地文件/文件夹）。
        if (UacPolicy.Disabled)
        {
            cards.Add(InfoBar(
                    t.Message(new("App", "SettingsExpandDragDrop")),
                    t.Message(new("App", "DragDropUacOffGuidance"))) with
                {
                    Severity = InfoBarSeverity.Warning,
                    IsOpen = true,
                    IsClosable = false,
                });
        }

        cards.Add(SettingsCard(
                header: t.Message(new("App", "SettingsVerifyChecksumsOnSend")),
                description: t.Message(new("App", "SettingsVerifyChecksumsOnSendDescription")),
                headerIcon: AnimatedButtons.SettingsChecksumIcon(Props.Settings.VerifyChecksumsOnSend)
                    .WithKey("settings-send-checksum-icon"),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.VerifyChecksumsOnSend, value =>
                        Props.UpdateSettings(settings => settings with { VerifyChecksumsOnSend = value }))
                    .AutomationName(t.Message(new("App", "SettingsVerifyChecksumsOnSend")))
                    .HelpText(t.Message(new("App", "SettingsVerifyChecksumsOnSendDescription")))));
        cards.Add(SettingsCard(
                header: t.Message(new("App", "SettingsClipboardSync")),
                description: t.Message(new("App", "SettingsClipboardSyncDescription")),
                headerIcon: HeaderGlyph(AppIcons.Copy),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.ClipboardSyncEnabled, value =>
                        Props.UpdateSettings(settings => settings with { ClipboardSyncEnabled = value }))
                    .AutomationName(t.Message(new("App", "SettingsClipboardSync")))
                    .AutomationId("Settings.Send.ClipboardSync")
                    .HelpText(t.Message(new("App", "SettingsClipboardSyncDescription")))));
        cards.Add(SettingsCard(
                header: t.Message(new("App", "SettingsClipboardImageSync")),
                description: t.Message(new("App", "SettingsClipboardImageSyncDescription")),
                headerIcon: HeaderGlyph(AppIcons.Copy),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.ClipboardImageSyncEnabled, value =>
                        Props.UpdateSettings(settings => settings with { ClipboardImageSyncEnabled = value }))
                    .AutomationName(t.Message(new("App", "SettingsClipboardImageSync")))
                    .AutomationId("Settings.Send.ClipboardImageSync")
                    .HelpText(t.Message(new("App", "SettingsClipboardImageSyncDescription")))));
        cards.Add(ClipboardSyncTargetsExpander(t));
        return SettingsGroup(t.Message(new("App", "SettingsSend")), [.. cards]);
    }

    /// <summary>目标设备多选（在线设备列表勾选）；已保存但离线的目标静默保留，发送时解析不到即静默跳过。</summary>
    private Element ClipboardSyncTargetsExpander(IntlAccessor t)
    {
        var selected = Props.Settings.ClipboardSyncTargetFingerprints.ToHashSet(StringComparer.OrdinalIgnoreCase);
        Element[] items = Props.Devices.Count == 0
            ? [SettingsCard(
                    header: t.Message(new("App", "SettingsClipboardSyncTargetsEmpty")),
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
                        CheckBox((bool?)selected.Contains(device.Fingerprint), value =>
                                Props.UpdateSettings(settings => settings with
                                {
                                    ClipboardSyncTargetFingerprints = ToggleFingerprint(
                                        settings.ClipboardSyncTargetFingerprints, device.Fingerprint, value == true),
                                }))
                            .AutomationName(t.Message(
                                new("App", "SettingsClipboardSyncTargetDevice"),
                                ("device", device.Alias))))
                    .HAlign(HorizontalAlignment.Stretch))];
        return SettingsExpander(
                content: null,
                headerIcon: HeaderGlyph(AppIcons.Send),
                items: items)
            .AutomationId("Settings.Send.ClipboardSyncTargets") with
        {
            Header = t.Message(new("App", "SettingsClipboardSyncTargets")),
            Description = t.Message(new("App", "SettingsClipboardSyncTargetsDescription")),
        };
    }

    private static IReadOnlyList<string> ToggleFingerprint(
        IReadOnlyList<string> fingerprints,
        string fingerprint,
        bool include)
    {
        var exists = fingerprints.Any(stored => stored.Equals(fingerprint, StringComparison.OrdinalIgnoreCase));
        if (include == exists)
            return fingerprints;

        if (!include)
            return fingerprints
                .Where(stored => !stored.Equals(fingerprint, StringComparison.OrdinalIgnoreCase))
                .ToArray();

        var updated = fingerprints.Append(fingerprint.Trim().ToUpperInvariant()).ToArray();
        return updated.Distinct(StringComparer.Ordinal).ToArray();
    }
}
