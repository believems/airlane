using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Pages.Settings;

sealed class SettingsPage : Component<SettingsPageProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var (navigationRevision, refreshCachedPage) = UseReducer(0);
        // Refresh only once NavigationHost has committed the restored page.
        // Rendering in the destination guard can re-enter cache restoration before
        // CurrentChildControl/LastRenderedRoute are committed, mounting a second page.
        UseNavigationLifecycle(onNavigatedTo: _ =>
            refreshCachedPage(value => value + 1));
        // 非导航性重挂载（语言切换经 LocaleProvider 重建子树）不会触发导航回调：
        // 挂载后一帧补齐全节，任何重建形态自愈；首帧仍先渲染 General 节保住入场过渡。
        UseEffect(() =>
        {
            if (navigationRevision == 0)
                refreshCachedPage(value => value + 1);
        }, navigationRevision);

        var (statusMessage, setStatusMessage) = UseState<string?>(null);
        var floatingInfo = UseContext(FloatingInfoBarHost.Slot);
        floatingInfo.Owner = AppRoute.Settings;
        floatingInfo.Build = statusMessage is null
                             && Props.Runtime.Error is null
                             && Props.Runtime.DiscoveryWarning is null
            ? null
            : () => VStack(4,
                statusMessage is null
                    ? null
                    : Component<FloatingInfoBarItem, FloatingInfoBarItemProps>(new(
                            (InfoBar(t.Message(new("App", "SettingsTitle")), statusMessage) with
                            {
                                IsOpen = true,
                                IsClosable = true,
                                OnClosed = () => setStatusMessage(null),
                            }).Severity(InfoBarSeverity.Error)))
                        .WithKey("settings-status"),
                Props.Runtime.Error is null
                    ? null
                    : Component<FloatingInfoBarItem, FloatingInfoBarItemProps>(new(
                            (InfoBar(t.Message(new("App", "NetworkStartFailed")), Props.Runtime.Error) with
                            {
                                IsOpen = true,
                                IsClosable = false,
                                // 处置指引（端口终态排障）：关占用进程/重启/防火墙，含 Defender
                                // 首次监听授权弹窗「属预期」指引——正文下方内容区承载。
                                Content = TextBlock(t.Message(new("App", "NetworkStartFailedGuidance")))
                                    .TextWrapping(TextWrapping.Wrap),
                            }).Severity(InfoBarSeverity.Error)))
                        .WithKey("settings-runtime-error"),
                Props.Runtime.DiscoveryWarning is null
                    ? null
                    : Component<FloatingInfoBarItem, FloatingInfoBarItemProps>(new(
                            (InfoBar(
                                    t.Message(new("App", "NodeDiscoveryLimited")),
                                    Props.Runtime.DiscoveryWarning) with
                                {
                                    IsOpen = true,
                                    IsClosable = false,
                                }).Severity(InfoBarSeverity.Warning)))
                        .WithKey("settings-discovery-warning"));
        UseEffect(
            () => floatingInfo.Invalidate(),
            statusMessage,
            Props.Runtime.Error,
            Props.Runtime.DiscoveryWarning);
        var savedInputs = SettingsInputDraft.FromSettings(Props.Settings);
        var (draft, setDraft) = UseState(savedInputs);
        var draftRef = UseRef(draft);
        draftRef.Current = draft;
        var savedInputsRef = UseRef(savedInputs);
        UseEffect(() =>
        {
            var rebased = draftRef.Current.Rebase(savedInputsRef.Current, savedInputs);
            savedInputsRef.Current = savedInputs;
            if (rebased != draftRef.Current)
                UpdateDraft(_ => rebased);
        }, savedInputs);
        // Render general settings first so the remaining controls, templates and
        // animations don't block the entrance transition. Navigation completion
        // fills in the rest; cached visits keep every section mounted.
        var includeAllSections = navigationRevision > 0;
        return ScrollView(
                VStack(24,
                        Component<GeneralSettingsSection, GeneralSettingsSectionProps>(new(
                            Props.Settings, Props.UpdateSettings, setStatusMessage)),
                        includeAllSections ? Component<ReceiveSettingsSection, ReceiveSettingsSectionProps>(new(
                            Props.Settings, Props.Runtime.Devices, draft, Props.UpdateSettings, UpdateDraft, setStatusMessage)) : null,
                        includeAllSections ? Component<SendSettingsSection, SendSettingsSectionProps>(new(
                            Props.Settings, Props.Runtime.Devices, Props.UpdateSettings)) : null,
                        includeAllSections ? Component<AutomationSettingsSection, AutomationSettingsSectionProps>(new(
                            Props.Settings, Props.Runtime.Devices, Props.UpdateSettings)) : null,
                        includeAllSections ? Component<NetworkSettingsSection, NetworkSettingsSectionProps>(new(
                            Props.Settings, Props.Runtime, draft, Props.UpdateSettings, UpdateDraft,
                            ApplyAndRestart, Props.StopServer, Props.Node)) : null,
                        includeAllSections ? Component<ExperimentalSettingsSection, ExperimentalSettingsSectionProps>(new(
                            Props.Settings, Props.UpdateSettings, setStatusMessage)) : null,
                        includeAllSections ? Component<AboutSettingsSection, AboutSettingsSectionProps>(new(
                            Props.Runtime, Props.Settings, Props.UpdateSettings, setStatusMessage)) : null)
                    .Padding(AppLayout.PagePadding))
            .HorizontalContentAlignment(HorizontalAlignment.Stretch)
            .AutomationName(t.Message(new("App", "SettingsTitle")))
            .AutomationId("Settings.Page")
            .Landmark(AutomationLandmarkType.Main);

        void UpdateDraft(Func<SettingsInputDraft, SettingsInputDraft> update)
        {
            var next = update(draftRef.Current);
            draftRef.Current = next;
            setDraft(next);
        }

        void ApplyAndRestart()
        {
            var pending = draftRef.Current;
            if (!pending.TryValidate(Props.Settings.ReceivePinEnabled, out var errorKey))
            {
                setStatusMessage(t.Message(new("App", errorKey!)));
                return;
            }

            try
            {
                Props.ApplyAndRestartServer(pending.ApplyTo);
                UpdateDraft(_ => SettingsInputDraft.FromSettings(pending.ApplyTo(Props.Settings)));
                setStatusMessage(null);
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not apply server settings", exception);
                setStatusMessage(t.Message(new("App", "SettingsApplyFailed"), ("error", exception.Message)));
            }
        }
    }
}
