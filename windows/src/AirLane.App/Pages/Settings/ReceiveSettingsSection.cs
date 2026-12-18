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
    IReadOnlyList<LocalSendDotNet.LocalSendDevice> Devices,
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
        var (_, refreshDeviceLists) = UseReducer(0);
        // 幂等订阅：render 间退订重订，监听信任列表变化。PIN 记忆的写入/清除
        // 同样触发 Changed（SetPin/RemovePin 与 Trust/Remove 同口径）——管理面
        // （含记忆面板数据源）随作废/落库/清除即时刷新，无需各调用点本地刷新。
        UseEffect(() =>
        {
            void onChanged() => refreshDeviceLists(value => value + 1);

            TrustedDeviceStore.Changed += onChanged;
            return () => TrustedDeviceStore.Changed -= onChanged;
        });
        // 信任列表只显受信任设备：PIN-only 记忆记录（IsTrusted=false）不进
        // 列表（无信任语义，别名是指纹形态的占位）。
        var trustedDevices = TrustedDeviceStore.Entries
            .Where(static pair => pair.Value.IsTrusted)
            .ToDictionary(static pair => pair.Key, static pair => pair.Value, StringComparer.Ordinal);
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
                    .AutomationName(t.Message(new("App", "SettingsReceiveAccess")))
                    .AutomationId("Settings.Receive.Access")
                    .MinWidth(320)),
            TrustedDevicesExpander(t, trustedDevices),
            RememberedPinsExpander(t),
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
                                VStack(8,
                                    [
                                        // PIN 存储不可读的内联状态（解密失败 fail-open
                                        // 的强制可见底线：设置页必见，不经任何通知门控）。
                                        AppSettingsStore.ReceivePinUnreadable
                                            ? TextBlock(t.Message(new("App", "SettingsPinStorageUnavailable")))
                                                .Foreground(Theme.SystemCritical)
                                                .TextWrapping(TextWrapping.WrapWholeWords)
                                            : null,
                                        PasswordBox(
                                                draft.ReceivePin,
                                                value => updateDraft(current => current with { ReceivePin = value }),
                                                placeholderText: t.Message(new("App", "PinPlaceholder")))
                                            .MaxLength(32)
                                            .Required()
                                            .AutomationName(t.Message(new("App", "SettingsReceivePin")))
                                            .MinWidth(180)
                                            .IsEnabled(Props.Settings.ReceivePinEnabled),
                                    ])),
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
                            // 信任行仅移除信任动作：设备级 PIN 设值唯一入口＝
                            // 401 弹窗记住勾选，行内不设任何值显示/编辑面。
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

        // 「已记住 PIN 的设备」清除-only 管理面（数据源独立于信任列表）：
        // 行＝别名＋12 位指纹短缀＋仅「清除」（行卡构建见 RememberedPinRowCard，
        // PIN 值永不显示——行模型不承载值）。空列表呈现引导空态；expander
        // Description 携带计数；解密失败时列表顶部状态行呈现存储不可用
        // （强制可见，不经通知门控）；清除经 RemovePin 触发 Changed 即时刷新。
        Element RememberedPinsExpander(Microsoft.UI.Reactor.Localization.IntlAccessor t)
        {
            var rows = RememberedPinPanel.BuildRows(
                TrustedDeviceStore.Entries,
                TrustedDeviceStore.IsPinUnreadable,
                Props.Devices.Select(static device => device.Fingerprint).ToList());
            var items = new List<Element>();
            if (rows.Count == 0)
            {
                items.Add(SettingsCard(
                        header: t.Message(new("App", "SettingsRememberedPinsEmpty")),
                        isClickEnabled: false,
                        isActionIconVisible: false,
                        content: null)
                    .HAlign(HorizontalAlignment.Stretch));
            }
            if (RememberedPinPanel.ShowStorageUnavailable(rows))
                // 存储不可用状态行（header slot 挂红字）：SettingsCard 内经
                // SystemCritical 前景的 TextBlock——保卡片内边距＋强制可见红
                // 语义（解密失败 fail-open 的设置页必见底线，与行内「需重记」
                // 红字同源）。Header 经 with 一次性置红字 TextBlock（构造不传，
                // 同 RememberedPinRowCard 式，避免构造死值被覆盖）。
                items.Add((SettingsCard(
                        isClickEnabled: false,
                        isActionIconVisible: false,
                        content: null)
                    .HAlign(HorizontalAlignment.Stretch))
                    with
                {
                    Header = TextBlock(t.Message(new("App", "SettingsRememberedPinStorageUnavailable")))
                        .Foreground(Theme.SystemCritical),
                });
            items.AddRange(rows.Select(row => RememberedPinRowCard.Create(t, row)));

            return SettingsExpander(
                    content: null,
                    headerIcon: HeaderGlyph(AppIcons.PinCode),
                    items: [.. items])
                .AutomationId("Settings.RememberedPins.Expander") with
                {
                    Header = t.Message(new("App", "SettingsRememberedPins")),
                    // 空列表时 Description 置未设：空态卡独立承载引导语义，
                    // 计数（=0 分支文案）不再与空态卡重复呈现；非空计数照常。
                    Description = rows.Count == 0
                        ? Optional<object>.Unset
                        : t.Message(
                            new("App", "SettingsRememberedPinsCount"),
                            ("count", rows.Count)),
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
