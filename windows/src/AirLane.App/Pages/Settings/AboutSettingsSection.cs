using CommunityToolkit.WinUI.Controls;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Controls.SettingsCardElement;
using static AirLane.Controls.SettingsExpanderElement;
using AirLane.Services.Platform;

namespace AirLane.Pages.Settings;

sealed record AboutSettingsSectionProps(
    AppRuntimeState Runtime,
    AppSettings Settings,
    Action<Func<AppSettings, AppSettings>> UpdateSettings,
    Action<string?> ReportStatus);

sealed class AboutSettingsSection : Component<AboutSettingsSectionProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var (diagnostics, setDiagnostics) = UseState<IReadOnlyList<DiagnosticCheck>>(Array.Empty<DiagnosticCheck>());
        var (showDiagnostics, setShowDiagnostics) = UseState(false);
        var (showClearLogs, setShowClearLogs) = UseState(false);
        var version = typeof(SettingsPage).Assembly.GetName().Version is { } assemblyVersion
            ? $"{assemblyVersion.Major}.{assemblyVersion.Minor}.{assemblyVersion.Build}"
            : "dev";
        var iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico");
        var aboutLinks = VStack(12,
            TextBlock(t.Message(new("App", "SettingsAboutRelationship")))
                .Foreground(Theme.SecondaryText)
                .TextWrapping(TextWrapping.WrapWholeWords),
            VStack(0,
                HyperlinkButton(
                    t.Message(new("App", "SettingsAboutGitHub")),
                    AppIdentity.RepositoryUri),
                HyperlinkButton(
                    t.Message(new("App", "SettingsAboutLocalSend")),
                    new Uri("https://localsend.org")),
                HyperlinkButton(
                    t.Message(new("App", "SettingsAboutIssues")),
                    AppIdentity.IssuesUri),
                HyperlinkButton(
                    t.Message(new("App", "SettingsAboutThirdPartyLicenses")),
                    AppIdentity.NoticesUri)));
        return VStack(4,
            Subtitle(t.Message(new("App", "SettingsAbout")))
                .HeadingLevel(AutomationHeadingLevel.Level2)
                .Margin(bottom: 8),
            SettingsCard(
                header: t.Message(new("App", "SettingsOperationLog")),
                description: t.Message(new("App", "SettingsOperationLogDescription")),
                isClickEnabled: false,
                isActionIconVisible: false,
                content:
                ToggleSwitch(Props.Settings.OperationLogEnabled, value =>
                        Props.UpdateSettings(settings => settings with { OperationLogEnabled = value }))
                    .AutomationName(t.Message(new("App", "SettingsOperationLog")))
                    .AutomationId("Settings.OperationLog.Enabled")
                    .HelpText(t.Message(new("App", "SettingsOperationLogDescription")))),
            SettingsExpander(
                    header: AppPlatform.DisplayName,
                    description: t.Message(
                        new("App", "SettingsAboutCopyright"),
                        ("year", DateTime.Now.Year)),
                    headerIcon: Icon(ImageIcon(new Uri(iconPath, UriKind.Absolute))).AccessibilityHidden(),
                    items:
                    [
                        SettingsCard(
                                contentAlignment: ContentAlignment.Left,
                                isClickEnabled: false,
                                isActionIconVisible: false,
                                content: aboutLinks)
                            .HAlign(HorizontalAlignment.Stretch),
                    ])
                .AutomationId("Settings.About.Expander")
                .Set(expander =>
                {
                    expander.Content = t.Message(
                        new("App", "SettingsAboutVersion"),
                        ("version", version));
                })
                .HAlign(HorizontalAlignment.Stretch),
            HStack(8,
                    HyperlinkButton(
                        t.Message(new("App", "SettingsAboutFeedback")),
                        AppIdentity.IssuesUri),
                    HyperlinkButton(
                        t.Message(new("App", "SettingsAboutViewLogs")),
                        onClick: () =>
                        {
                            AppDiagnostics.EnsureLogFile();
                            ShellLauncher.Reveal(AppDiagnostics.LogFilePath);
                        }))
                .HAlign(HorizontalAlignment.Left)
                .Margin(top: 8),
            DiagnosticsActions(t, () => RunDiagnostics(), () => _ = ExportLogsAsync(), () => setShowClearLogs(true)),
            Component<DiagnosticsDialog, DiagnosticsDialogProps>(new(
                showDiagnostics,
                diagnostics,
                () => setShowDiagnostics(false))),
            Component<ClearLogsDialog, ClearLogsDialogProps>(new(
                showClearLogs,
                () =>
                {
                    AppDiagnostics.ClearLogs();
                    AppDiagnostics.LogOperation("Diagnostic logs cleared.");
                    setShowClearLogs(false);
                    Props.ReportStatus(null);
                },
                () => setShowClearLogs(false))));

        void RunDiagnostics()
        {
            var checks = DiagnosticsService.RunChecks(Props.Runtime, Props.Settings, t);
            setDiagnostics(checks);
            setShowDiagnostics(true);
            AppDiagnostics.LogOperation("Diagnostics run from settings.");
        }

        async Task ExportLogsAsync()
        {
            var checks = DiagnosticsService.RunChecks(Props.Runtime, Props.Settings, t);
            try
            {
                var file = await PickSaveFileAsync(new(
                    FileTypeChoices: (FileTypeChoice[])[new("Log", (string[])[".log"])],
                    SuggestedFileName: $"AirLane-Diagnostics-{DateTime.Now:yyyy-MM-dd}"));
                if (file is null)
                    return;

                var report = BuildReport(t, checks);
                File.WriteAllText(file.Path, report);
                ShellLauncher.Reveal(file.Path);
                AppDiagnostics.LogOperation("Diagnostics exported.");
                Props.ReportStatus(null);
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not export diagnostics", exception);
                Props.ReportStatus(t.Message(
                    new("App", "SettingsDiagnosticsExportFailed"),
                    ("error", exception.Message)));
            }
        }
    }

    /// <summary>诊断动作排布：三动作独立卡化，与 About 链接行并列。</summary>
    private static Element DiagnosticsActions(
        Microsoft.UI.Reactor.Localization.IntlAccessor t,
        Action runDiagnostics,
        Action exportLogs,
        Action clearLogs) =>
        HStack(8,
                Button(
                        HStack(8,
                            Icon(AppIcons.Verify).AccessibilityHidden(),
                            TextBlock(t.Message(new("App", "SettingsDiagnosticsRun")))),
                        runDiagnostics)
                    .AutomationName(t.Message(new("App", "SettingsDiagnosticsRun")))
                    .MinWidth(120),
                Button(
                        HStack(8,
                            Icon(AppIcons.OpenFolder).AccessibilityHidden(),
                            TextBlock(t.Message(new("App", "SettingsDiagnosticsExport")))),
                        exportLogs)
                    .AutomationName(t.Message(new("App", "SettingsDiagnosticsExport")))
                    .MinWidth(120),
                Button(
                        HStack(8,
                            Icon(AppIcons.Delete).AccessibilityHidden(),
                            TextBlock(t.Message(new("App", "SettingsDiagnosticsClear")))),
                        clearLogs)
                    .AutomationName(t.Message(new("App", "SettingsDiagnosticsClear")))
                    .MinWidth(120))
            .HAlign(HorizontalAlignment.Left)
            .Margin(top: 8);

    /// <summary>导出报告 = 诊断摘要 + 应用日志全文，供支持排障。</summary>
    internal static string BuildReport(
        Microsoft.UI.Reactor.Localization.IntlAccessor t,
        IReadOnlyList<DiagnosticCheck> checks)
    {
        var lines = new List<string>
        {
            $"AirLane diagnostics · {DateTimeOffset.Now:O}",
        };
        foreach (var check in checks)
        {
            var value = check.ValueArguments is { Count: > 0 } arguments
                ? t.Message(new("App", check.ValueKey), arguments)
                : t.Message(new("App", check.ValueKey));
            lines.Add($"[{check.Status}] {t.Message(new("App", check.TitleKey))}: {value}"
                      + (string.IsNullOrEmpty(check.Detail) ? string.Empty : $" ({check.Detail})"));
        }

        lines.Add(string.Empty);
        lines.Add("---- application log ----");
        lines.Add(AppDiagnostics.ReadLog());
        return string.Join(Environment.NewLine, lines);
    }
}

sealed record ClearLogsDialogProps(
    bool IsOpen,
    Action Confirm,
    Action Close);

/// <summary>清理日志前的破坏性确认（与 macOS clearLogs 的确认语义一致）。</summary>
sealed class ClearLogsDialog : Component<ClearLogsDialogProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        return (ContentDialog(
                t.Message(new("App", "SettingsDiagnosticsClear")),
                TextBlock(t.Message(new("App", "SettingsDiagnosticsClearConfirm")))
                    .TextWrapping(TextWrapping.WrapWholeWords),
                primaryButtonText: t.Message(new("App", "SettingsDiagnosticsClear"))) with
        {
            IsOpen = Props.IsOpen,
            SecondaryButtonText = t.Message(new("App", "Cancel")),
            DefaultButton = ContentDialogButton.Secondary,
            OnClosed = result =>
            {
                if (result == ContentDialogResult.Primary)
                    Props.Confirm();

                Props.Close();
            },
        });
    }
}
