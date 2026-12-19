using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Controls.Validation.FormFieldDsl;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Dialogs;

sealed record DeviceAliasDialogProps(
    LocalSendDevice Device,
    string? CurrentAlias,
    Action<string> Save,
    Action Clear,
    Action Close);

/// <summary>
/// 设备别名编辑对话框（复用 <see cref="FavoriteDeviceDialog"/> 编辑形态的单
/// 字段形态）：保存非空别名（清除走次按钮，仅编辑既有别名时出现）。
/// </summary>
sealed class DeviceAliasDialog : Component<DeviceAliasDialogProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var editing = Props.CurrentAlias is not null;
        var (name, setName) = UseState(Props.CurrentAlias ?? Props.Device.Alias);
        var canSave = !string.IsNullOrWhiteSpace(name);

        return (ContentDialog(
                t.Message(new("App", "SetAliasTitle")),
                VStack(12,
                        FormField(
                            TextBox(name, setName)
                                .AutomationName(t.Message(new("App", "DeviceAliasName"))),
                            label: t.Message(new("App", "Name")),
                            required: true))
                    .MinWidth(340),
                primaryButtonText: t.Message(new("App", "Save"))) with
        {
            IsOpen = true,
            IsPrimaryButtonEnabled = canSave,
            // 编辑态次按钮=清除别名（回落对端 alias 显示）；新建态次按钮=取消。
            SecondaryButtonText = t.Message(new("App", editing ? "ClearAliasAction" : "Cancel")),
            DefaultButton = ContentDialogButton.Primary,
            OnClosed = result =>
            {
                if (result == ContentDialogResult.Primary)
                {
                    if (canSave)
                        Props.Save(name.Trim());
                }
                else if (result == ContentDialogResult.Secondary && editing)
                {
                    Props.Clear();
                }

                Props.Close();
            },
        });
    }
}
