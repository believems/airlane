using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;
using AirLane.Services.Platform;

namespace AirLane.Components.Dialogs;

sealed record DiagnosticsDialogProps(
    bool IsOpen,
    IReadOnlyList<DiagnosticCheck> Checks,
    Action Close);

/// <summary>「运行诊断」的结果摘要框：七项健康检查的本地化只读列表。</summary>
sealed class DiagnosticsDialog : Component<DiagnosticsDialogProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        return (ContentDialog(
                t.Message(new("App", "SettingsDiagnostics")),
                VStack(8, [.. Props.Checks.Select(check => CheckRow(t, check))])
                    .MaxWidth(460)) with
        {
            IsOpen = Props.IsOpen,
            PrimaryButtonText = t.Message(new("App", "Close")),
            DefaultButton = ContentDialogButton.Primary,
            OnClosed = _ => Props.Close(),
        });
    }

    private static Element CheckRow(
        Microsoft.UI.Reactor.Localization.IntlAccessor t,
        DiagnosticCheck check) =>
        VStack(2,
                Grid(
                    columns: [GridSize.Star(), GridSize.Auto],
                    rows: [GridSize.Auto],
                    BodyStrong(t.Message(new("App", check.TitleKey)))
                        .Grid(row: 0, column: 0)
                        .VAlign(VerticalAlignment.Center),
                    StatusGlyph(check.Status)
                        .Grid(row: 0, column: 1))
                    .VAlign(VerticalAlignment.Center),
                TextBlock(RenderValue(t, check))
                    .Foreground(check.Status == DiagnosticStatus.Warning
                        ? Theme.SystemCritical
                        : Theme.SecondaryText)
                    .TextWrapping(TextWrapping.WrapWholeWords),
                string.IsNullOrEmpty(check.Detail)
                    ? null
                    : Caption(check.Detail)
                        .Foreground(Theme.TertiaryText)
                        .TextWrapping(TextWrapping.WrapWholeWords))
            .VAlign(VerticalAlignment.Top);

    private static string RenderValue(
        Microsoft.UI.Reactor.Localization.IntlAccessor t,
        DiagnosticCheck check) =>
        check.ValueArguments is { Count: > 0 } arguments
            ? t.Message(new("App", check.ValueKey), arguments)
            : t.Message(new("App", check.ValueKey));

    private static Element StatusGlyph(DiagnosticStatus status) =>
        // TextBlock（而非 IconElement）才能承载 Foreground 语义色。
        status switch
        {
            DiagnosticStatus.Good => TextBlock(AppIcons.Success)
                .Foreground(Theme.SystemSuccess)
                .FontFamily(AppFonts.Symbols)
                .AccessibilityHidden(),
            DiagnosticStatus.Warning => TextBlock(AppIcons.Error)
                .Foreground(Theme.SystemCritical)
                .FontFamily(AppFonts.Symbols)
                .AccessibilityHidden(),
            _ => TextBlock(AppIcons.Network)
                .Foreground(Theme.SecondaryText)
                .FontFamily(AppFonts.Symbols)
                .AccessibilityHidden(),
        };
}
