using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Dialogs;

sealed record RemoveTrustConfirmDialogProps(
    string DeviceName,
    bool IsOpen,
    Action Confirm,
    Action Close);

/// <summary>取消信任确认对话框：正文说明 PIN 记忆保留与管理入口，
/// 主按钮「取消信任」，默认不聚焦主按钮（破坏性动作防回车误触）。</summary>
sealed class RemoveTrustConfirmDialog : Component<RemoveTrustConfirmDialogProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        return (ContentDialog(
                t.Message(new("App", "RemoveTrustConfirmTitle")),
                TextBlock(t.Message(
                        new("App", "RemoveTrustConfirmBody"),
                        ("device", Props.DeviceName)))
                    .TextWrapping(TextWrapping.WrapWholeWords),
                primaryButtonText: t.Message(new("App", "RemoveTrustAction"))) with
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
