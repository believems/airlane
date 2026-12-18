using System.Text.Json;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using AirLane.Services.Automation;
using AirLane.Services.Settings;

namespace AirLane.App.WinUI.Tests;

/// <summary>截图监视发送（0.2b 第 2 项）：目录监听、种子、稳定性、目标校验、设置往返。</summary>
[TestClass]
public sealed class ScreenshotSyncTests
{
    private static LocalSendDevice Device(string alias, string fingerprint) => new(
        alias,
        "2.2",
        Environment.MachineName,
        LocalSendDeviceType.Desktop,
        fingerprint,
        true,
        (DeviceEndpoint[])[new DeviceEndpoint(System.Net.IPAddress.Loopback, 53317, LocalSendProtocol.Https)],
        DateTimeOffset.UtcNow);

    [TestMethod]
    public async Task NewScreenshotInWatchedDirectoryTriggersAfterStableWrite()
    {
        await using var directory = new TemporaryDirectory();
        using var watcher = new ScreenshotDirectoryWatcher(
            debounceDelay: TimeSpan.FromMilliseconds(20),
            stabilityDelay: TimeSpan.FromMilliseconds(50));
        var completion = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        watcher.OnScreenshot = path => { completion.TrySetResult(path); return Task.CompletedTask; };

        Assert.IsTrue(watcher.Start(directory.Path));
        var screenshot = Path.Combine(directory.Path, "Screenshot 2026-12-09 101010.png");
        await File.WriteAllTextAsync(screenshot, "fake png payload");

        // 真实 watcher 事件链：写入事件 → 防抖（20ms）→ 扫描 → 稳定性窗口（50ms）→ 回调。
        var triggered = await Task.WhenAny(completion.Task, Task.Delay(TimeSpan.FromSeconds(10)));
        Assert.AreSame(completion.Task, triggered, "A stable new screenshot file must trigger delivery.");
        Assert.AreEqual(screenshot, Path.GetFullPath(completion.Task.Result));
    }

    [TestMethod]
    public async Task ExistingFilesAreSeededAndNeverTrigger()
    {
        await using var directory = new TemporaryDirectory();
        // 种子时间基准：种子文件最后写入时间早于 Start。
        var old = Path.Combine(directory.Path, "old screenshot.png");
        await File.WriteAllTextAsync(old, "old payload");
        File.SetLastWriteTimeUtc(old, DateTime.UtcNow.AddMinutes(-10));

        using var watcher = new ScreenshotDirectoryWatcher(
            debounceDelay: TimeSpan.FromMilliseconds(20),
            stabilityDelay: TimeSpan.FromMilliseconds(50));
        var triggered = 0;
        watcher.OnScreenshot = _ => { triggered++; return Task.CompletedTask; };

        Assert.IsTrue(watcher.Start(directory.Path));
        await watcher.ScanOnceAsync(directory.Path);

        Assert.AreEqual(0, triggered, "Files present before watching are seeded, not re-sent.");
    }

    [TestMethod]
    public async Task NonImageFilesDoNotTrigger()
    {
        await using var directory = new TemporaryDirectory();
        using var watcher = new ScreenshotDirectoryWatcher(
            debounceDelay: TimeSpan.FromMilliseconds(20),
            stabilityDelay: TimeSpan.FromMilliseconds(50));
        var triggered = 0;
        watcher.OnScreenshot = _ => { triggered++; return Task.CompletedTask; };
        Assert.IsTrue(watcher.Start(directory.Path));

        await File.WriteAllTextAsync(Path.Combine(directory.Path, "notes.txt"), "text");
        await File.WriteAllTextAsync(Path.Combine(directory.Path, "data.zip"), "zip");
        await watcher.ScanOnceAsync(directory.Path);
        await Task.Delay(100);

        Assert.AreEqual(0, triggered, "Only image files count as screenshots.");
    }

    [TestMethod]
    public async Task GrowingFileIsNotDeliveredWhileUnstable()
    {
        // 截图工具写盘是渐进过程：稳定性窗口内大小仍变化的文件不发送。
        await using var directory = new TemporaryDirectory();
        using var watcher = new ScreenshotDirectoryWatcher(
            debounceDelay: TimeSpan.FromMilliseconds(20),
            stabilityDelay: TimeSpan.FromMilliseconds(400));
        var triggered = 0;
        watcher.OnScreenshot = _ => { triggered++; return Task.CompletedTask; };
        Assert.IsTrue(watcher.Start(directory.Path));

        var path = Path.Combine(directory.Path, "growing.png");
        await File.WriteAllTextAsync(path, "123456");
        // 扫描后立即追加：稳定窗口（400ms）内大小变化 → 不触发。
        var scan = watcher.ScanOnceAsync(directory.Path);
        await File.WriteAllTextAsync(path, "1234567890123");
        await scan;
        await Task.Delay(700);

        Assert.AreEqual(0, triggered, "Files still growing inside the stability window are not sent.");
    }

    [TestMethod]
    public void ScreenshotTargetRequiresSingleOnlineTrustedDevice()
    {
        var trusted = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "AA11" };
        var coordinator = new AutoScreenshotSync(isTrustedFingerprint: trusted.Contains);
        var devices = (LocalSendDevice[])[Device("Desktop A", "AA11"), Device("Laptop B", "BB22")];

        var disabled = coordinator.ResolveTarget(
            AppSettings.Default with { ScreenshotSyncEnabled = false, ScreenshotSyncTargetFingerprint = "AA11" },
            devices);
        Assert.AreEqual(AutoScreenshotSync.ScreenshotTargetDecision.Disabled, disabled.Decision);

        var unconfigured = coordinator.ResolveTarget(AppSettings.Default with { ScreenshotSyncEnabled = true }, devices);
        Assert.AreEqual(AutoScreenshotSync.ScreenshotTargetDecision.NoTargetConfigured, unconfigured.Decision);

        var offline = coordinator.ResolveTarget(
            AppSettings.Default with { ScreenshotSyncEnabled = true, ScreenshotSyncTargetFingerprint = "CC33" },
            devices);
        Assert.AreEqual(AutoScreenshotSync.ScreenshotTargetDecision.TargetOffline, offline.Decision);

        // 必须受信任（对齐 macOS handleNewScreenshot 的 isTrustedFingerprint 校验）。
        var untrusted = coordinator.ResolveTarget(
            AppSettings.Default with { ScreenshotSyncEnabled = true, ScreenshotSyncTargetFingerprint = "bb22" },
            devices);
        Assert.AreEqual(AutoScreenshotSync.ScreenshotTargetDecision.TargetNotTrusted, untrusted.Decision);

        var ready = coordinator.ResolveTarget(
            AppSettings.Default with { ScreenshotSyncEnabled = true, ScreenshotSyncTargetFingerprint = "aa11" },
            devices);
        Assert.AreEqual(AutoScreenshotSync.ScreenshotTargetDecision.Ready, ready.Decision);
        Assert.AreEqual("Desktop A", ready.Device?.Alias);
    }

    [TestMethod]
    public void ScreenshotSyncSettingsRoundTripThroughJsonWithDefaultsOff()
    {
        var legacy = JsonSerializer.Deserialize("{}", AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.IsFalse(legacy.ScreenshotSyncEnabled, "Screenshot sync stays off by default.");
        Assert.IsNull(legacy.ScreenshotSyncTargetFingerprint);

        var settings = AppSettings.Default with
        {
            ScreenshotSyncEnabled = true,
            ScreenshotSyncTargetFingerprint = "aa11",
        };
        var json = JsonSerializer.Serialize(
            AppSettingsFile.FromSettings(settings), AppSettingsJsonContext.Default.AppSettingsFile);
        var restored = JsonSerializer.Deserialize(json, AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();

        Assert.IsTrue(restored.ScreenshotSyncEnabled);
        Assert.AreEqual("AA11", restored.ScreenshotSyncTargetFingerprint,
            "The stored target fingerprint is trimmed and upper-cased.");
    }

}
