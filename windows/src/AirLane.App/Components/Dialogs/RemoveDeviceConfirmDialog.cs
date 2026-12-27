using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Dialogs;

sealed record RemoveDeviceConfirmDialogProps(
    string DeviceName,
    bool IsOpen,
    Action Confirm,
    Action Close);

/// <summary>移除设备确认对话框：确认后移除设备注册表条目并清理收藏/信任/别名，
/// 主按钮「移除设备」，默认不聚焦主按钮（破坏性动作防回车误触）。</summary>
sealed class RemoveDeviceConfirmDialog : Component<RemoveDeviceConfirmDialogProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        return (ContentDialog(
                t.Message(new("App", "RemoveDeviceConfirmTitle")),
                TextBlock(t.Message(
                        new("App", "RemoveDeviceConfirmBody"),
                        ("device", Props.DeviceName)))
                    .TextWrapping(TextWrapping.WrapWholeWords),
                primaryButtonText: t.Message(new("App", "RemoveDeviceAction"))) with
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
