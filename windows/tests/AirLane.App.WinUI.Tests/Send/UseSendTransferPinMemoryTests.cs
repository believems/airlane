using System.Collections.Concurrent;
using System.Linq;
using AirLane.Components.Dialogs;
using AirLane.Components.Transfers;
using AirLane.Pages.Send;
using AirLane.Services.Devices;
using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml.Controls;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 对端 PIN 记忆 401 链（I1 作废前置＋D1 成功才存＋记住勾选契约）：保存 PIN
/// 被拒先作废（GetPin 转空）当次弹窗重记（重记态提示 PinReplaceRemembered）；
/// 勾「记住此设备」的输入仅在重试 2xx 成功终态落库，重试仍 401 不落库且当次
/// 会话立即重弹；取消弹窗记忆保持空。主链经真 LocalSendNode 对假对端
/// （HttpListener 按 pin 返回 401/204）驱动 UseSendTransfer 全链；「保存值
/// 被拒」引导判据（作废后 GetPin 已空，改判作废前捕获的 hadSavedPin）与
/// 弹窗记住勾选默认值经判据函数＋组件渲染冒烟覆盖。共享静态 store 的
/// redirect 互斥，类内串行。
/// </summary>
[TestClass]
[TestCategory("UI")]
[DoNotParallelize]
public sealed class UseSendTransferPinMemoryTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [UITestMethod]
    public async Task SavedPinRejectionInvalidatesMemoryBeforeThePromptAndCancellingKeepsItEmpty()
    {
        // 预存必须在 fixture 重定向之后：进程首测试的 override 尚为 null，
        // 先写会落真实用户数据路径。
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        await using var fixture = await PinMemoryFixture.CreateAsync(TextItems());
        TrustedDeviceStore.SetPin(fingerprint, "1111");
        fixture.RespondToPin = static _ => 401;

        var sendTask = fixture.StartSendAsync(fixture.Device(fingerprint));
        var prompt = await fixture.NextPromptAsync();
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "401 弹窗守卫之前先作废保存值（GetPin 转空）。");
        Assert.AreEqual(
            English.Message(new("App", "PinReplaceRemembered")),
            prompt.Error,
            "重记态弹窗提示为 PinReplaceRemembered（替换语义）。");

        prompt.Cancel();
        await sendTask.WaitAsync(TimeSpan.FromSeconds(30));
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "取消重记后记忆保持空（不落库）。");
    }

    [UITestMethod]
    public async Task RememberedRetryPersistsThePinOnlyAfterASuccessfulOutcome()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        await using var fixture = await PinMemoryFixture.CreateAsync(TextItems());
        TrustedDeviceStore.SetPin(fingerprint, "1111");
        fixture.RespondToPin = static _ => 401;

        var sendTask = fixture.StartSendAsync(fixture.Device(fingerprint));
        var prompt = await fixture.NextPromptAsync();

        // 对端转为接受：提交后的重试将 2xx 成功终态。
        fixture.RespondToPin = static _ => 204;
        prompt.Submit("2222", true);
        await sendTask.WaitAsync(TimeSpan.FromSeconds(30));
        Assert.AreEqual(
            "2222",
            TrustedDeviceStore.GetPin(fingerprint),
            "重试 2xx 成功且勾「记住此设备」⇒ SetPin 落库。");
    }

    [UITestMethod]
    public async Task UnrememberedRetryDoesNotPersistThePinEvenAfterASuccessfulOutcome()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        await using var fixture = await PinMemoryFixture.CreateAsync(TextItems());
        TrustedDeviceStore.SetPin(fingerprint, "1111");
        fixture.RespondToPin = static _ => 401;

        var sendTask = fixture.StartSendAsync(fixture.Device(fingerprint));
        var prompt = await fixture.NextPromptAsync();

        // 对端转为接受且不勾「记住此设备」：重试 2xx 成功也无记忆意图。
        fixture.RespondToPin = static _ => 204;
        prompt.Submit("2222", false);
        await sendTask.WaitAsync(TimeSpan.FromSeconds(30));
        Assert.IsNull(
            TrustedDeviceStore.GetPin(fingerprint),
            "不勾「记住此设备」⇒ 重试 2xx 成功也不落库（记忆意图只在勾选时成立）。");
    }

    [UITestMethod]
    public async Task RejectedRetryDoesNotPersistAndRePromptsWithinTheSameSession()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        await using var fixture = await PinMemoryFixture.CreateAsync(TextItems());
        TrustedDeviceStore.SetPin(fingerprint, "1111");
        fixture.RespondToPin = static _ => 401;

        var sendTask = fixture.StartSendAsync(fixture.Device(fingerprint));
        var prompt = await fixture.NextPromptAsync();

        prompt.Submit("2222", true);
        var secondPrompt = await fixture.NextPromptAsync(previous: prompt);
        Assert.IsNull(
            TrustedDeviceStore.GetPin(fingerprint),
            "重试仍 401 ⇒ 不 SetPin（记忆不被错值覆盖）。");
        Assert.AreEqual(
            English.Message(new("App", "PinIncorrect")),
            secondPrompt.Error,
            "非重记态的错误提示为 PinIncorrect（无保存值被作废）。");

        secondPrompt.Cancel();
        await sendTask.WaitAsync(TimeSpan.FromSeconds(30));
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "取消后记忆保持空。");
    }

    [UITestMethod]
    public async Task CancellingThePromptForAPeerWithoutSavedPinKeepsMemoryEmpty()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        await using var fixture = await PinMemoryFixture.CreateAsync(TextItems());
        fixture.RespondToPin = static _ => 401;

        var sendTask = fixture.StartSendAsync(fixture.Device(fingerprint));
        var prompt = await fixture.NextPromptAsync();
        Assert.IsNull(prompt.Error, "无保存值的首弹无错误文案（非 InvalidPin 形态）。");

        prompt.Cancel();
        await sendTask.WaitAsync(TimeSpan.FromSeconds(30));
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "取消弹窗记忆保持空。");
    }

    /// <summary>
    /// 记住勾选渲染冒烟：PIN 弹窗渲染记住勾选框，勾选态映射 Remember、文案
    /// 为 PinRememberDevice。overlay 层的默认勾（UseState(true) 初始值）由
    /// 发送链 remember 契约测试＋人工冒烟覆盖（OutgoingOverlayNavigator 的
    /// 转场链在无头测试宿主不触发 onNavigatedTo，ContentDialog 无法经其打开）。
    /// </summary>
    [UITestMethod]
    public async Task PinPromptRendersTheRememberCheckboxCheckedByDefault()
    {
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context => LocaleProvider(
                "en-US",
                Component<TransferPinDialog, TransferPinDialogProps>(new(
                    true,
                    "Pin peer",
                    string.Empty,
                    _ => { },
                    null,
                    Remember: true,
                    UpdateRemember: _ => { },
                    _ => { })),
                global::AirLane.AppShell.Resources,
                defaultLocale: "en-US"));
            // ContentDialog 走 XamlRoot 的 popup 层（Host 视觉树外），从打开的
            // popup 深搜勾选框（HistoryPageTests 的 OpenDialog 同式）。
            await UntilAsync(
                () => DialogCheckboxes(host).Count() == 1,
                () => $"popups={PopupCount(host)} dialogs={DialogCount(host)} checkboxes={DialogCheckboxes(host).Count()}");
            var checkbox = DialogCheckboxes(host).Single();
            Assert.AreEqual(true, checkbox.IsChecked, "勾选态映射 Remember。");
            Assert.AreEqual(
                English.Message(new("App", "PinRememberDevice")),
                checkbox.Content,
                "勾选文案为 PinRememberDevice。");
        }
        finally
        {
            host.Dispose();
            TestApplication.TestWindow.Content = new Microsoft.UI.Xaml.Controls.Grid();
        }
    }

    private static IEnumerable<CheckBox> DialogCheckboxes(ReactorHostControl host)
    {
        if (host.XamlRoot is not { } root)
            return [];
        return Microsoft.UI.Xaml.Media.VisualTreeHelper.GetOpenPopupsForXamlRoot(root)
            .Where(popup => popup.Child is not null)
            .SelectMany(popup => Descendants<CheckBox>(popup.Child));
    }

    private static int PopupCount(ReactorHostControl host) =>
        host.XamlRoot is { } root
            ? Microsoft.UI.Xaml.Media.VisualTreeHelper.GetOpenPopupsForXamlRoot(root).Count
            : -1;

    private static int DialogCount(ReactorHostControl host)
    {
        if (host.XamlRoot is not { } root)
            return -1;
        return Microsoft.UI.Xaml.Media.VisualTreeHelper.GetOpenPopupsForXamlRoot(root)
            .Where(popup => popup.Child is not null)
            .Count(popup => Descendants<ContentDialog>(popup.Child).Any());
    }

    /// <summary>单发「保存值被拒」引导判据：判作废前捕获的 hadSavedPin，非作废后的 GetPin（原判据会静默消失）。</summary>
    [TestMethod]
    public void RejectedPinGuideJudgementUsesTheCapturedFlagNotTheStore()
    {
        var invalidPin = new OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: true);
        Assert.IsTrue(
            SendTransferHooks.ShouldGuideRejectedPin(invalidPin, hadSavedPin: true),
            "作废前捕获过保存值 ⇒ 引导（作废后 GetPin 空不再可见）。");
        Assert.IsFalse(
            SendTransferHooks.ShouldGuideRejectedPin(invalidPin, hadSavedPin: false),
            "作废后 GetPin 空的旧判据形态 ⇒ 不引导。");
        Assert.IsFalse(
            SendTransferHooks.ShouldGuideRejectedPin(
                new OutgoingTransferResult.Completed(Guid.NewGuid(), []), hadSavedPin: true),
            "成功终态不引导。");
    }

    /// <summary>批汇总「保存值被拒」引导判据：作废前置的指纹记录（rejectedSavedPin）扛住 GetPin 转空。</summary>
    [TestMethod]
    public void BatchRejectedPinGuideJudgementSurvivesTheStoreInvalidation()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var rejected = new ConcurrentDictionary<string, bool>(StringComparer.OrdinalIgnoreCase)
        {
            [fingerprint] = true,
        };
        Assert.IsTrue(
            SendTransferHooks.ShouldGuideRejectedPinBatch("pin-rejected", fingerprint, rejected),
            "首因 pin-rejected 且作废前置捕获过保存值 ⇒ 批汇总引导。");
        Assert.IsFalse(
            SendTransferHooks.ShouldGuideRejectedPinBatch("pin-rejected", fingerprint, new ConcurrentDictionary<string, bool>()),
            "无作废记录（作废后 GetPin 空的旧判据形态） ⇒ 不引导。");
        Assert.IsFalse(
            SendTransferHooks.ShouldGuideRejectedPinBatch("failed", fingerprint, rejected),
            "非 pin-rejected 首因不引导。");
        Assert.IsFalse(
            SendTransferHooks.ShouldGuideRejectedPinBatch("pin-rejected", null, rejected),
            "缺指纹不引导。");
    }

    private static IReadOnlyList<SelectedSendItem> TextItems()
    {
        const string payload = "pin memory test payload";
        var item = new SendTextItem(payload);
        return (SelectedSendItem[])[new SelectedSendItem(
            Guid.NewGuid(), item, "message.txt", System.Text.Encoding.UTF8.GetByteCount(payload), SelectedSendItemKind.Text)];
    }

    private static async Task UntilAsync(Func<bool> condition, Func<string>? diagnostic = null)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the PIN memory test condition. " + diagnostic?.Invoke());
            await Task.Delay(25);
        }
    }

    private static IEnumerable<T> Descendants<T>(Microsoft.UI.Xaml.DependencyObject root)
        where T : Microsoft.UI.Xaml.DependencyObject
    {
        if (root is T found) yield return found;
        for (var index = 0; index < Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChildrenCount(root); index++)
            foreach (var child in Descendants<T>(Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(root, index)))
                yield return child;
    }
}
