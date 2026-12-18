using AirLane.Services.Devices;
using AirLane.TestSupport;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 「已记住 PIN 的设备」expander 呈现契约（存储不可用红语义＋空态计数
/// 口径）：存储不可用状态行在
/// SettingsCard 内以 SystemCritical 前景强制可见（红色语义随包卡不丢，行内
/// 「需重记」红字同源比对）；空列表时 expander Description 不带计数
/// （空态卡独立承载引导语义，非空时计数照常）。挂载生产
/// ReceiveSettingsSection 组件经 FilePathOverride 重定向数据源；视觉树
/// TextBlock 比对锁定。
/// </summary>
[TestClass]
[TestCategory("UI")]
[DoNotParallelize]
public sealed class RememberedPinExpanderTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());
    private TemporaryDirectory? _directory;
    private string? _path;

    [TestInitialize]
    public void RedirectStore()
    {
        _directory = new TemporaryDirectory();
        _path = Path.Combine(_directory.Path, "trusted-devices.json");
        TrustedDeviceStore.FilePathOverride = _path;
        AirLane.Services.Platform.AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
    }

    [TestCleanup]
    public void RestoreStore()
    {
        TrustedDeviceStore.FilePathOverride = null;
        AirLane.Services.Platform.AppDiagnostics.LogDirectoryOverride = null;
        _directory?.Dispose();
    }

    private void WriteUnreadableFixture(string fingerprint)
    {
        File.WriteAllText(
            _path!,
            $$"""
            {
              "{{fingerprint.ToUpperInvariant()}}": {
                "Fingerprint": "{{fingerprint.ToUpperInvariant()}}",
                "Alias": "Broken peer",
                "Pin": "dpapi:v1:!!!"
              }
            }
            """);
    }

    private static async Task<ReactorHostControl> MountSectionAsync()
    {
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        host.Mount(context => LocaleProvider(
            "en-US",
            Component<AirLane.Pages.Settings.ReceiveSettingsSection, AirLane.Pages.Settings.ReceiveSettingsSectionProps>(new(
                AppSettings.Default,
                [],
                AirLane.Pages.Settings.SettingsInputDraft.FromSettings(AppSettings.Default),
                static _ => { },
                static _ => { },
                static _ => { })),
            global::AirLane.AppShell.Resources,
            defaultLocale: "en-US"));
        await UntilAsync(() => RememberedPinsExpander(host) is not null);
        return host;
    }

    private static async Task ExpandRememberedPinsAsync(ReactorHostControl host)
    {
        var expander = RememberedPinsExpander(host)!;
        if (!expander.IsExpanded)
            expander.IsExpanded = true;
        // 展开完成判据：expander 子树内出现行卡（空态卡或状态行/行卡均可）。
        await UntilAsync(() => Descendants<CommunityToolkit.WinUI.Controls.SettingsCard>(expander).Any(),
            () => "expanded=" + expander.IsExpanded);
    }

    private static CommunityToolkit.WinUI.Controls.SettingsExpander? RememberedPinsExpander(ReactorHostControl host) =>
        Descendants<CommunityToolkit.WinUI.Controls.SettingsExpander>(host)
            .SingleOrDefault(control => AutomationProperties.GetAutomationId(control) == "Settings.RememberedPins.Expander");

    private static TextBlock? Text(ReactorHostControl host, string text) =>
        Descendants<TextBlock>(host).SingleOrDefault(block => block.Text == text);

    /// <summary>画刷字面键：SolidColorBrush 以颜色为准（ToString 只回类型名零区分度），其余画刷回退类型名。</summary>
    private static string BrushKey(Microsoft.UI.Xaml.Media.Brush? brush) =>
        brush is Microsoft.UI.Xaml.Media.SolidColorBrush solid
            ? "Solid:" + solid.Color.ToString()
            : brush?.ToString() ?? "null";

    /// <summary>存储不可用红语义：状态行经 SettingsCard 的 header slot 挂 SystemCritical（SystemFillColorCriticalBrush）前景 TextBlock，卡片内边距与强制可见红语义并存；行内「需重记」红字现状保留（同源比对）。</summary>
    [UITestMethod]
    public async Task StorageUnavailableStatusLineRendersCriticalRedInsideTheCard()
    {
        WriteUnreadableFixture($"TEST-{Guid.NewGuid():N}");
        var host = await MountSectionAsync();
        try
        {
            await ExpandRememberedPinsAsync(host);

            var statusLine = await UntilTextAsync(host, "PIN storage unavailable; some devices need re-entry");
            var reenter = await UntilTextAsync(host, "Re-enter required");
            Assert.IsNotNull(statusLine, "解密失败 ⇒ 列表顶部存储不可用状态行呈现。");
            Assert.IsNotNull(reenter, "解密失败行内「需重记」红字呈现。");

            var critical = BrushKey((Microsoft.UI.Xaml.Media.Brush)Microsoft.UI.Xaml.Application.Current.Resources
                ["SystemFillColorCriticalBrush"]);
            Assert.AreEqual(
                critical,
                BrushKey(statusLine!.Foreground),
                "状态行前景为 SystemCritical 红画刷（slot 化 TextBlock，非默认前景）。");
            Assert.AreEqual(
                critical,
                BrushKey(reenter!.Foreground),
                "行内「需重记」红字现状保留（同源 SystemCritical）。");

            // 卡片形态：状态行文字在 SettingsCard 的 header 区（内边距保留），非裸 TextBlock。
            var card = Descendants<CommunityToolkit.WinUI.Controls.SettingsCard>(host)
                .SingleOrDefault(card => Descendants<TextBlock>(card).Any(block => block.Text == statusLine.Text));
            Assert.IsNotNull(card, "状态行包在 SettingsCard 内（保卡片内边距）。");
        }
        finally
        {
            try { host.Dispose(); }
            finally { TestApplication.TestWindow.Content = new Grid(); }
            await Task.Yield();
        }
    }

    /// <summary>count=0 时 expander Description 不带计数（空态卡独立承载），非空时计数照常。</summary>
    [UITestMethod]
    public async Task EmptyRememberedPinsDropTheCountDescriptionAndKeepTheEmptyStateCard()
    {
        // 空列表：空态卡承载引导语义，Description 计数（=0 分支文案）不再呈现。
        var host = await MountSectionAsync();
        try
        {
            await ExpandRememberedPinsAsync(host);

            var emptyCard = await UntilTextAsync(
                host,
                "Send with a PIN and check \"Remember this device\" to add one");
            Assert.IsNotNull(emptyCard, "空态卡引导文案独立承载（勾选记住引导）。");
            Assert.IsNull(
                Text(host, "No remembered PIN"),
                "count=0 时 expander Description 不带计数（空态卡独立承载，不重复呈现）。");

            // 非空对照：一条 PIN-only 记忆 ⇒ 计数 Description 照常呈现。
            var fingerprint = $"TEST-{Guid.NewGuid():N}";
            TrustedDeviceStore.SetPin(fingerprint, "1234");
            var counted = await UntilTextAsync(host, "1 remembered PIN");
            Assert.IsNotNull(counted, "非空时计数 Description 照常（对照口径不回退）。");
        }
        finally
        {
            try { host.Dispose(); }
            finally { TestApplication.TestWindow.Content = new Grid(); }
            await Task.Yield();
        }
    }

    private static async Task<TextBlock?> UntilTextAsync(ReactorHostControl host, string text)
    {
        await UntilAsync(() => Text(host, text) is not null);
        return Text(host, text);
    }

    private static IEnumerable<T> Descendants<T>(DependencyObject root)
        where T : DependencyObject
    {
        if (root is T found) yield return found;
        for (var index = 0; index < Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChildrenCount(root); index++)
            foreach (var child in Descendants<T>(Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(root, index)))
                yield return child;
    }

    private static async Task UntilAsync(Func<bool> condition, Func<string>? diagnostic = null)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the remembered PIN expander visual tree. " + diagnostic?.Invoke());
            await Task.Delay(25);
        }
    }
}
