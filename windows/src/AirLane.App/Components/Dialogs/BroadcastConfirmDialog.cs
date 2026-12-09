using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Dialogs;

sealed record BroadcastConfirmDialogProps(
    bool IsOpen,
    int DeviceCount,
    int ItemCount,
    Action Confirm,
    Action Close);

/// <summary>「发送到全部设备」的 Windows 形态确认框（广播逐台尝试前的批量确认）。</summary>
sealed class BroadcastConfirmDialog : Component<BroadcastConfirmDialogProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        return (ContentDialog(
                t.Message(new("App", "SendToAllDevices")),
                TextBlock(t.Message(
                        new("App", "BroadcastConfirmMessage"),
                        ("devices", Props.DeviceCount),
                        ("items", Props.ItemCount)))
                    .TextWrapping(TextWrapping.WrapWholeWords),
                primaryButtonText: t.Message(new("App", "Send"))) with
        {
            IsOpen = Props.IsOpen,
            SecondaryButtonText = t.Message(new("App", "Cancel")),
            DefaultButton = ContentDialogButton.Primary,
            OnClosed = result =>
            {
                if (result == ContentDialogResult.Primary)
                    Props.Confirm();

                Props.Close();
            },
        });
    }
}
