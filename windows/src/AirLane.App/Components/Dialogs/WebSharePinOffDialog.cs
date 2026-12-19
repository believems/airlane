using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Dialogs;

sealed record WebSharePinOffDialogProps(
    bool IsOpen,
    Action Confirm,
    Action Close);

/// <summary>
/// 关闭 Web 分享口令的二次确认（警示回裸奔：链接不再要求口令）：
/// 主按钮「关闭口令」，默认不聚焦主按钮（破坏性动作防回车误触）。
/// </summary>
sealed class WebSharePinOffDialog : Component<WebSharePinOffDialogProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        return (ContentDialog(
                t.Message(new("App", "WebSharePinOffTitle")),
                TextBlock(t.Message(new("App", "WebSharePinOffBody")))
                    .TextWrapping(TextWrapping.WrapWholeWords),
                primaryButtonText: t.Message(new("App", "WebSharePinOffAction"))) with
        {
            IsOpen = Props.IsOpen,
            SecondaryButtonText = t.Message(new("App", "Cancel")),
            DefaultButton = ContentDialogButton.None,
            OnClosed = result =>
            {
                if (result == ContentDialogResult.Primary)
                    Props.Confirm();
                Props.Close();
            },
        });
    }
}
