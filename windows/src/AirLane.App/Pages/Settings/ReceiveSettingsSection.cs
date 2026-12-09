using CommunityToolkit.WinUI.Controls;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.Windows.Storage.Pickers;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Controls.SettingsCardElement;
using static AirLane.Controls.SettingsExpanderElement;
using static AirLane.Controls.SegmentedElement;
using static AirLane.Pages.Settings.SettingsSectionVisuals;

namespace AirLane.Pages.Settings;

sealed record ReceiveSettingsSectionProps(
    AppSettings Settings,
    SettingsInputDraft Draft,
    Action<Func<AppSettings, AppSettings>> UpdateSettings,
    Action<Func<SettingsInputDraft, SettingsInputDraft>> UpdateDraft,
    Action<string?> ReportError);

sealed class ReceiveSettingsSection : Component<ReceiveSettingsSectionProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var setStatusMessage = Props.ReportError;
        var draft = Props.Draft;
        var updateDraft = Props.UpdateDraft;
        var (_, refreshTrustedDevices) = UseReducer(0);
        // 幂等订阅：render 间退订重订，只为监听信任列表变化。
        UseEffect(() =>
        {
            void onChanged() => refreshTrustedDevices(value => value + 1);

            TrustedDeviceStore.Changed += onChanged;
            return () => TrustedDeviceStore.Changed -= onChanged;
        });
        var trustedDevices = TrustedDeviceStore.Entries;
        var accessItems = UseMemo(() => new object[]
        {
            new SegmentedItem { Content = t.Message(new("App", "ReceiveAccessOff")) },
            new SegmentedItem { Content = t.Message(new("App", "ReceiveAccessTrustedOnly")) },
            new SegmentedItem { Content = t.Message(new("App", "ReceiveAccessAsk")) },
            new SegmentedItem { Content = t.Message(new("App", "ReceiveAccessFullAccess")) },
        }, t.Locale);
        return SettingsGroup(
            t.Message(new("App", "SettingsReceive")),
            SettingsCard(
                header: t.Message(new("App", "SettingsReceiveAccess")),
                description: t.Message(new("App", "SettingsReceiveAccessDescription")),
                headerIcon: HeaderGlyph(AppIcons.Receive),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                Segmented(
                        selectedIndex: (int)Props.Settings.ReceiveAccess,
                        onSelectedIndexChanged: index =>
                        {
                            // Segmented reapplies its template by clearing and
                            // restoring selection. Those events aren't user edits.
                            if (!Enum.IsDefined((ReceiveAccessMode)index)
                                || index == (int)Props.Settings.ReceiveAccess)
                                return;

                            Props.UpdateSettings(settings => settings with
                            {
                                ReceiveAccess = (ReceiveAccessMode)index,
                            });
                        },
                        items: accessItems)
                    .MinWidth(320)),
            TrustedDevicesExpander(t, trustedDevices),
            SettingsCard(
                header: t.Message(new("App", "SettingsSaveLocation")),
                description: Props.Settings.DownloadDirectory,
                headerIcon: HeaderGlyph(AppIcons.Folder),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                AnimatedButtons.OpenFolder(
                    t.Message(new("App", "ChangeSaveLocation")),
                    () => _ = PickDownloadDirectoryAsync(),
                    label: t.Message(new("App", "Change")))),
            SettingsCard(
                header: t.Message(new("App", "SettingsAutoReturnAfterReceive")),
                description: t.Message(new("App", "SettingsAutoReturnAfterReceiveDescription")),
                headerIcon: AnimatedButtons.SettingsAutoReturnIcon(Props.Settings.AutoReturnAfterReceive)
                    .WithKey("settings-auto-return-icon"),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.AutoReturnAfterReceive, value =>
                        Props.UpdateSettings(settings => settings with { AutoReturnAfterReceive = value }))
                    .AutomationName(t.Message(new("App", "SettingsAutoReturnAfterReceive")))
                    .AutomationId("Settings.Receive.AutoReturn")
                    .HelpText(t.Message(new("App", "SettingsAutoReturnAfterReceiveDescription")))),
            SettingsCard(
                header: t.Message(new("App", "SettingsShowReceiveBadge")),
                description: t.Message(new("App", "SettingsShowReceiveBadgeDescription")),
                headerIcon: AnimatedButtons.SettingsReceiveBadgeIcon(Props.Settings.ShowReceiveBadge)
                    .WithKey("settings-receive-badge-icon"),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.ShowReceiveBadge, value =>
                        Props.UpdateSettings(settings => settings with { ShowReceiveBadge = value }))
                    .AutomationName(t.Message(new("App", "SettingsShowReceiveBadge")))
                    .AutomationId("Settings.Receive.Badge")
                    .HelpText(t.Message(new("App", "SettingsShowReceiveBadgeDescription")))
                    .IsEnabled(AppPlatform.HasPackageIdentity())),
            SettingsCard(
                header: t.Message(new("App", "SettingsSaveReceiveHistory")),
                description: t.Message(new("App", "SettingsSaveReceiveHistoryDescription")),
                headerIcon: AnimatedButtons.SettingsHistoryIcon(Props.Settings.SaveReceiveHistory)
                    .WithKey("settings-history-icon"),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.SaveReceiveHistory, value =>
                        Props.UpdateSettings(settings => settings with { SaveReceiveHistory = value }))
                    .AutomationName(t.Message(new("App", "SettingsSaveReceiveHistory")))
                    .HelpText(t.Message(new("App", "SettingsSaveReceiveHistoryDescription")))),
            SettingsCard(
                header: t.Message(new("App", "SettingsVerifyChecksumsOnReceive")),
                description: t.Message(new("App", "SettingsVerifyChecksumsOnReceiveDescription")),
                headerIcon: AnimatedButtons.SettingsChecksumIcon(Props.Settings.VerifyChecksumsOnReceive)
                    .WithKey("settings-receive-checksum-icon"),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.VerifyChecksumsOnReceive, value =>
                        Props.UpdateSettings(settings => settings with { VerifyChecksumsOnReceive = value }))
                    .AutomationName(t.Message(new("App", "SettingsVerifyChecksumsOnReceive")))
                    .HelpText(t.Message(new("App", "SettingsVerifyChecksumsOnReceiveDescription")))),
            SettingsExpander(
                        content:
                        ToggleSwitch(
                                Props.Settings.ReceivePinEnabled,
                                value => Props.UpdateSettings(settings => settings with { ReceivePinEnabled = value }))
                            .AutomationName(t.Message(new("App", "SettingsReceivePinEnabled")))
                            .HelpText(t.Message(new("App", "SettingsReceivePinEnabledDescription"))),
                        headerIcon: AnimatedButtons.SettingsPinIcon(Props.Settings.ReceivePinEnabled)
                            .WithKey("settings-pin-icon"),
                        items:
                        [
                            SettingsCard(
                                header: t.Message(new("App", "SettingsReceivePin")),
                                description: t.Message(new("App", "SettingsReceivePinDescription")),
                                isClickEnabled: false,
                                isActionIconVisible: false,
                                content:
                                PasswordBox(
                                        draft.ReceivePin,
                                        value => updateDraft(current => current with { ReceivePin = value }),
                                        placeholderText: t.Message(new("App", "PinPlaceholder")))
                                    .MaxLength(32)
                                    .Required()
                                    .AutomationName(t.Message(new("App", "SettingsReceivePin")))
                                    .MinWidth(180)
                                    .IsEnabled(Props.Settings.ReceivePinEnabled)),
                        ])
                    .AutomationId("Settings.Pin.Expander") with
                {
                    Header = t.Message(new("App", "SettingsReceivePinProtection")),
                    Description = t.Message(new("App", "SettingsReceivePinProtectionDescription")),
                });

        Element TrustedDevicesExpander(
            Microsoft.UI.Reactor.Localization.IntlAccessor t,
            IReadOnlyDictionary<string, TrustedDevice> trustedDevices)
        {
            Element[] items = trustedDevices.Count == 0
                ? [SettingsCard(
                        header: t.Message(new("App", "SettingsTrustedDevicesEmpty")),
                        isClickEnabled: false,
                        isActionIconVisible: false,
                        content: null)
                    .HAlign(HorizontalAlignment.Stretch)]
                : [.. trustedDevices.Values
                    .OrderBy(static device => device.Alias, StringComparer.CurrentCulture)
                    .Select(device => SettingsCard(
                            header: device.Alias,
                            description: device.Fingerprint.Length > 12
                                ? device.Fingerprint[..12]
                                : device.Fingerprint,
                            headerIcon: HeaderGlyph(AppIcons.Contact),
                            isClickEnabled: false,
                            isActionIconVisible: false,
                            content: Button(
                                    HStack(8,
                                        Icon(AppIcons.Delete).AccessibilityHidden(),
                                        TextBlock(t.Message(new("App", "Remove")))),
                                    () => TrustedDeviceStore.Remove(device.Fingerprint))
                                .AutomationName(t.Message(
                                    new("App", "SettingsRemoveTrustedDevice"),
                                    ("device", device.Alias))))
                        .HAlign(HorizontalAlignment.Stretch))];
            return SettingsExpander(
                    content: null,
                    headerIcon: HeaderGlyph(AppIcons.Contact),
                    items: items)
                .AutomationId("Settings.TrustedDevices.Expander") with
                {
                    Header = t.Message(new("App", "SettingsTrustedDevices")),
                    Description = t.Message(
                        new("App", "SettingsTrustedDevicesCount"),
                        ("count", trustedDevices.Count)),
                };
        }

        async Task PickDownloadDirectoryAsync()
        {
            try
            {
                var folder = await PickFolderAsync(new(
                    SuggestedStartLocation: PickerLocationId.Downloads,
                    CommitButtonText: t.Message(new("App", "Change"))));
                if (folder is null)
                    return;

                Props.UpdateSettings(settings => settings with { DownloadDirectory = folder.Path });
                setStatusMessage(null);
            }
            catch (Exception exception)
            {
                setStatusMessage(t.Message(
                    new("App", "PickFolderFailed"),
                    ("error", exception.Message)));
            }
        }
    }
}
