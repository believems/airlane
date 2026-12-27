using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using AirLane.Components.Dialogs;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.App.WinUI.Tests;

/// <summary>移除设备确认对话框：文案键、确认/取消回调语义。</summary>
[TestClass]
[TestCategory("UI")]
public sealed class RemoveDeviceConfirmDialogTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [UITestMethod]
    public async Task PrimaryButtonInvokesConfirmAndClose()
    {
        var confirmed = 0;
        var closed = 0;
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context => LocaleProvider(
                "en-US",
                Component<RemoveDeviceConfirmDialog, RemoveDeviceConfirmDialogProps>(new(
                    "Alpha",
                    true,
                    () => confirmed++,
                    () => closed++)),
                global::AirLane.AppShell.Resources,
                defaultLocale: "en-US"));
            await UntilAsync(() => Dialog(host) is not null);
            var dialog = Dialog(host)!;
            Assert.AreEqual(English.Message(new("App", "RemoveDeviceConfirmTitle")), dialog.Title);
            Assert.Contains(
                English.Message(new("App", "RemoveDeviceConfirmBody"), ("device", "Alpha")),
                Descendants<TextBlock>(dialog).Select(block => block.Text).ToList());
            await ClickDialogButtonAsync(dialog, "PrimaryButton");
            await UntilAsync(() => confirmed == 1 && closed == 1);
            Assert.AreEqual(0, closed - 1, "关闭回调与确认回调各触发一次。");
        }
        finally
        {
            host.Dispose();
            TestApplication.TestWindow.Content = new Grid();
        }
    }

    [UITestMethod]
    public async Task SecondaryButtonClosesWithoutConfirm()
    {
        var confirmed = 0;
        var closed = 0;
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context => LocaleProvider(
                "en-US",
                Component<RemoveDeviceConfirmDialog, RemoveDeviceConfirmDialogProps>(new(
                    "Alpha",
                    true,
                    () => confirmed++,
                    () => closed++)),
                global::AirLane.AppShell.Resources,
                defaultLocale: "en-US"));
            await UntilAsync(() => Dialog(host) is not null);
            await ClickDialogButtonAsync(Dialog(host)!, "SecondaryButton");
            await UntilAsync(() => closed == 1);
            Assert.AreEqual(0, confirmed, "取消不得触发移除回调。");
        }
        finally
        {
            host.Dispose();
            TestApplication.TestWindow.Content = new Grid();
        }
    }

    private static ContentDialog? Dialog(ReactorHostControl host)
    {
        if (host.XamlRoot is not { } root)
            return null;
        return Microsoft.UI.Xaml.Media.VisualTreeHelper.GetOpenPopupsForXamlRoot(root)
            .Where(popup => popup.Child is not null)
            .SelectMany(popup => Descendants<ContentDialog>(popup.Child))
            .FirstOrDefault();
    }

    private static async Task ClickDialogButtonAsync(ContentDialog dialog, string name)
    {
        await UntilAsync(() => Descendants<Button>(dialog).Any(button => button.Name == name));
        Invoke(Descendants<Button>(dialog).Single(button => button.Name == name));
    }

    private static void Invoke(Button button)
    {
        var provider = new ButtonAutomationPeer(button).GetPattern(PatternInterface.Invoke) as IInvokeProvider;
        Assert.IsNotNull(provider);
        provider.Invoke();
    }

    private static IEnumerable<T> Descendants<T>(DependencyObject root) where T : DependencyObject
    {
        if (root is T match) yield return match;
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
            foreach (var child in Descendants<T>(VisualTreeHelper.GetChild(root, index))) yield return child;
    }

    private static async Task UntilAsync(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline) Assert.Fail("Timed out waiting for the remove-device dialog.");
            await Task.Delay(25);
        }
    }
}
