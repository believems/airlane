using System.Net;
using System.Text.Json;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using AirLane.Services.Automation;
using AirLane.Services.Settings;

namespace AirLane.App.WinUI.Tests;

/// <summary>剪贴板持续同步（0.2b 第 1 项）：回环抑制、去重门、目标解析、设置往返。</summary>
[TestClass]
public sealed class ClipboardSyncTests
{
    /// <summary>可编程剪贴板探测桩：序列号手动推进，文本/图片按需返回。</summary>
    private sealed class FakeClipboardProbe : IClipboardProbe
    {
        private uint _sequence;
        private string? _text;
        private byte[]? _image;

        public List<string> WrittenTexts { get; } = [];
        public List<byte[]> WrittenImages { get; } = [];

        public uint AdvanceSequence(string? text)
        {
            _sequence++;
            _text = text;
            _image = null;
            return _sequence;
        }

        public uint AdvanceSequenceWithImage(byte[] image)
        {
            _sequence++;
            _text = null;
            _image = image;
            return _sequence;
        }

        public uint GetSequenceNumber() => _sequence;

        public Task<string?> TryGetTextAsync() => Task.FromResult(_text);

        public Task<bool> TrySetTextAsync(string text)
        {
            WrittenTexts.Add(text);
            return Task.FromResult(true);
        }

        public Task<byte[]?> TryGetImageAsync() => Task.FromResult(_image);

        public Task<bool> TrySetImageAsync(byte[] png)
        {
            WrittenImages.Add(png);
            return Task.FromResult(true);
        }
    }

    private static AppSettings SettingsWith(Func<AppSettings, AppSettings> configure) =>
        configure(AppSettings.Default with { ClipboardSyncEnabled = true });

    private static LocalSendDevice Device(string alias, string fingerprint) => new(
        alias,
        "2.2",
        Environment.MachineName,
        LocalSendDeviceType.Desktop,
        fingerprint,
        true,
        (DeviceEndpoint[])[new DeviceEndpoint(IPAddress.Loopback, 53317, LocalSendProtocol.Https)],
        DateTimeOffset.UtcNow);

    [TestMethod]
    public async Task WriteBackSuppressesTheChangeSoBothSidesDoNotLoop()
    {
        // I1 裁定：接收文本写回剪贴板必须抑制本次变化——A↔B 双向开同步不回环。
        var probe = new FakeClipboardProbe();
        var watcher = new ClipboardWatcher(probe, TimeSpan.FromMilliseconds(10));
        var delivered = new List<string>();
        watcher.OnNewText = text => { delivered.Add(text); return Task.CompletedTask; };
        using var cancellation = new CancellationTokenSource();
        var polling = watcher.RunAsync(cancellation.Token);
        try
        {
            // A 收到 B 发来的文本：写回剪贴板（序列号推进），探测必须吞掉。
            await watcher.WriteBackAsync("hello from peer");
            await Task.Delay(50);
            CollectionAssert.AreEqual(new List<string>(), delivered, "Write-back must not re-send the received text.");
            Assert.AreEqual(1, probe.WrittenTexts.Count, "Write-back still copies the text to the clipboard.");

            // 写回后用户复制新文本：正常触发（抑制不吞掉后续真实变化）。
            probe.AdvanceSequence("typed by user");
            await Task.Delay(50);
            CollectionAssert.AreEqual(new List<string> { "typed by user" }, delivered,
                "A real copy after write-back must still be delivered.");
        }
        finally
        {
            // 轮询循环必须随测试结束退出，否则残留任务会搅动后续测试的时序。
            cancellation.Cancel();
            await polling;
        }
    }

    [TestMethod]
    public async Task IdenticalTextWithinTheDuplicateWindowIsDeliveredOnce()
    {
        // 去重门（对齐 macOS deliveryGate：2 秒窗口）：同签名短窗内只发一次，
        // 用户复制刚收到的文本再发时由对端去重吸收，不产生第二次写回。
        var probe = new FakeClipboardProbe();
        var watcher = new ClipboardWatcher(probe, TimeSpan.FromMilliseconds(10));
        var delivered = new List<string>();
        watcher.OnNewText = text => { delivered.Add(text); return Task.CompletedTask; };

        probe.AdvanceSequence("same text");
        await watcher.CheckOnceAsync();
        probe.AdvanceSequence("same text");
        var second = await watcher.CheckOnceAsync();

        Assert.IsFalse(second, "Identical text inside the duplicate window is not delivered twice.");
        CollectionAssert.AreEqual(new List<string> { "same text" }, delivered);
    }

    [TestMethod]
    public async Task WindowsClipboardProbeReadsAndWritesFromThreadPoolThreads()
    {
        // 生产轮询循环经 ConfigureAwait(false) 跑在线程池线程（MTA，无
        // DispatcherQueue），WinRT Clipboard 在该语境抛 RPC_E_WRONG_THREAD；Win32
        // 探针必须照常读写。MSTest 方法默认跑在 MTA 线程，即真实语境。
        var probe = new WindowsClipboardProbe();
        string? before = null;
        try
        {
            before = await probe.TryGetTextAsync().ConfigureAwait(false);

            var marker = $"airlane-probe-{Guid.NewGuid():N}";
            Assert.IsTrue(
                await probe.TrySetTextAsync(marker).ConfigureAwait(false),
                "Writing from a thread-pool thread must succeed (Win32 path, no COM apartment affinity).");
            Assert.AreEqual(
                marker,
                await probe.TryGetTextAsync().ConfigureAwait(false),
                "Reading back from a thread-pool thread must return the written text.");

            var sequenceAfterWrite = probe.GetSequenceNumber();
            Assert.AreNotEqual(0u, sequenceAfterWrite, "A write must bump the clipboard sequence number.");
        }
        finally
        {
            // 无条件还原：进入前为空则写入空文本（清除文本形态），
            // 不在开发机上留测试残留。
            await probe.TrySetTextAsync(before ?? string.Empty).ConfigureAwait(false);
        }
    }

    [TestMethod]
    public async Task WhitespaceOnlyAndMissingTextNeverTriggersDelivery()
    {
        var probe = new FakeClipboardProbe();
        var watcher = new ClipboardWatcher(probe, TimeSpan.FromMilliseconds(10));
        var delivered = 0;
        watcher.OnNewText = _ => { delivered++; return Task.CompletedTask; };

        probe.AdvanceSequence("   \r\n ");
        Assert.IsFalse(await watcher.CheckOnceAsync());

        probe.AdvanceSequence(null);
        Assert.IsFalse(await watcher.CheckOnceAsync());

        Assert.AreEqual(0, delivered);
    }

    // ——— 文本自动同步决策矩阵（与图片分支同形态驱动） ———

    [TestMethod]
    public async Task TextSyncSendsClipboardTxtPerTarget()
    {
        var sent = new List<(LocalSendDevice Device, IReadOnlyList<SendItem> Items)>();
        Task<bool> Sender(LocalSendDevice device, IReadOnlyList<SendItem> items, bool verify, CancellationToken token)
        {
            sent.Add((device, items));
            return Task.FromResult(true);
        }

        var targets = (LocalSendDevice[])[Device("Desktop A", "AA11"), Device("Laptop B", "BB22")];

        await AutoClipboardSync.SendTextAsync(Sender, targets, SettingsWith(s => s), "hello", CancellationToken.None);

        Assert.AreEqual(2, sent.Count, "Each configured target receives its own silent session.");
        foreach (var (device, items) in sent)
        {
            var item = Assert.ContainsSingle(items);
            var text = Assert.IsInstanceOfType<SendTextItem>(item);
            Assert.AreEqual("clipboard.txt", item.FileName, "The text payload uses the unified clipboard.txt name.");
            Assert.AreEqual("text/plain", item.ContentType, "The text payload uses the text/plain MIME type.");
            Assert.AreEqual("hello", text.Text);
        }
    }

    [TestMethod]
    public async Task TextSyncStaysSilentWhenTheToggleIsOff()
    {
        var sent = 0;

        await AutoClipboardSync.SendTextAsync(
            (_, _, _, _) => { sent++; return Task.FromResult(true); },
            (LocalSendDevice[])[Device("Desktop A", "AA11")],
            SettingsWith(s => s with { ClipboardSyncEnabled = false }),
            "hello",
            CancellationToken.None);

        Assert.AreEqual(0, sent, "The text branch is gated by ClipboardSyncEnabled.");
    }

    [TestMethod]
    public async Task TextSyncWithNoTargetsStaysSilent()
    {
        var sent = 0;

        await AutoClipboardSync.SendTextAsync(
            (_, _, _, _) => { sent++; return Task.FromResult(true); },
            [],
            SettingsWith(s => s),
            "hello",
            CancellationToken.None);

        Assert.AreEqual(0, sent, "No online target: nothing is sent (macOS silent semantics).");
    }

    // ——— 目标级退避闸（对齐 macOS dad7559：同目标连续失败 3 次暂停自动同步） ———
    // 键为测试内唯一指纹：闸是进程级静态，唯一键保证测试间零污染。

    private static LocalSendDevice BackoffDevice(string fingerprint) => Device("Backoff target", fingerprint);

    [TestMethod]
    public async Task TextSyncSkipsSuppressedTargetsWhileServingTheRest()
    {
        var suppressed = $"BK-{Guid.NewGuid():N}";
        var healthy = $"BK-{Guid.NewGuid():N}";
        for (var i = 0; i < 3; i++)
            AutoSyncBackoffGate.RecordFailure(suppressed);

        var sent = new List<string>();
        await AutoClipboardSync.SendTextAsync(
            (device, _, _, _) => { sent.Add(device.Fingerprint); return Task.FromResult(true); },
            (LocalSendDevice[])[BackoffDevice(suppressed), BackoffDevice(healthy)],
            SettingsWith(s => s),
            "hello",
            CancellationToken.None);

        CollectionAssert.AreEqual(
            new[] { healthy },
            sent.ToArray(),
            "暂停中的目标本轮跳过（不发），其余目标照常。");
    }

    [TestMethod]
    public async Task TextSyncSuppressesATargetAfterThreeConsecutiveFailures()
    {
        var fingerprint = $"BK-{Guid.NewGuid():N}";
        var targets = (LocalSendDevice[])[BackoffDevice(fingerprint)];
        var attempts = 0;

        Task<bool> FailingSender(LocalSendDevice device, IReadOnlyList<SendItem> items, bool verify, CancellationToken token)
        {
            attempts++;
            return Task.FromResult(false);
        }

        for (var round = 0; round < 3; round++)
            await AutoClipboardSync.SendTextAsync(FailingSender, targets, SettingsWith(s => s), "hello", CancellationToken.None);

        Assert.AreEqual(3, attempts, "阈值前每轮剪贴板变化都照常尝试该目标。");

        await AutoClipboardSync.SendTextAsync(FailingSender, targets, SettingsWith(s => s), "hello", CancellationToken.None);

        Assert.AreEqual(3, attempts, "连续失败达阈值 3 次后该目标暂停，不再被尝试。");
    }

    [TestMethod]
    public async Task TextSyncCountsACancelledSendAsAFailure()
    {
        var fingerprint = $"BK-{Guid.NewGuid():N}";
        var targets = (LocalSendDevice[])[BackoffDevice(fingerprint)];
        var attempts = 0;

        Task<bool> CancellingSender(LocalSendDevice device, IReadOnlyList<SendItem> items, bool verify, CancellationToken token)
        {
            attempts++;
            throw new OperationCanceledException();
        }

        for (var round = 0; round < 3; round++)
            await AutoClipboardSync.SendTextAsync(CancellingSender, targets, SettingsWith(s => s), "hello", CancellationToken.None);

        Assert.AreEqual(3, attempts, "取消按失败计：连续取消未达阈值前照常尝试。");

        await AutoClipboardSync.SendTextAsync(CancellingSender, targets, SettingsWith(s => s), "hello", CancellationToken.None);

        Assert.AreEqual(3, attempts, "连续取消达阈值 3 次后暂停（用户取消卡片即停止向该目标自动发送的信号）。");
    }

    [TestMethod]
    public async Task TextSyncSuccessRestoresTheFailureCounter()
    {
        var fingerprint = $"BK-{Guid.NewGuid():N}";
        var targets = (LocalSendDevice[])[BackoffDevice(fingerprint)];
        var succeed = false;

        Task<bool> Sender(LocalSendDevice device, IReadOnlyList<SendItem> items, bool verify, CancellationToken token)
            => Task.FromResult(succeed);

        await AutoClipboardSync.SendTextAsync(Sender, targets, SettingsWith(s => s), "hello", CancellationToken.None);
        await AutoClipboardSync.SendTextAsync(Sender, targets, SettingsWith(s => s), "hello", CancellationToken.None);
        succeed = true;
        await AutoClipboardSync.SendTextAsync(Sender, targets, SettingsWith(s => s), "hello", CancellationToken.None);
        succeed = false;
        await AutoClipboardSync.SendTextAsync(Sender, targets, SettingsWith(s => s), "hello", CancellationToken.None);
        await AutoClipboardSync.SendTextAsync(Sender, targets, SettingsWith(s => s), "hello", CancellationToken.None);

        Assert.IsFalse(AutoSyncBackoffGate.IsSuppressed(fingerprint),
            "成功打断连续失败链：归零后重新累计两次仍未达阈值。");

        await AutoClipboardSync.SendTextAsync(Sender, targets, SettingsWith(s => s), "hello", CancellationToken.None);

        Assert.IsTrue(AutoSyncBackoffGate.IsSuppressed(fingerprint),
            "重新累计达阈值 3 次暂停。");
    }

    [TestMethod]
    public async Task TextSyncStaysSilentWhenEveryTargetIsSuppressed()
    {
        var first = $"BK-{Guid.NewGuid():N}";
        var second = $"BK-{Guid.NewGuid():N}";
        foreach (var fingerprint in (string[])[first, second])
            for (var i = 0; i < 3; i++)
                AutoSyncBackoffGate.RecordFailure(fingerprint);

        var sent = 0;
        await AutoClipboardSync.SendTextAsync(
            (_, _, _, _) => { sent++; return Task.FromResult(true); },
            (LocalSendDevice[])[BackoffDevice(first), BackoffDevice(second)],
            SettingsWith(s => s),
            "hello",
            CancellationToken.None);

        Assert.AreEqual(0, sent, "全部目标暂停时整轮静默（全暂停预检），手动发送一次即恢复。");
    }

    [TestMethod]
    public void ResolveTargetsIntersectsConfiguredFingerprintsWithOnlineDevicesWithoutTrust()
    {
        // 语义对齐 macOS「当前选中多组，无信任限定」：命中即发，不查信任列表。
        var settings = SettingsWith(s => s with
        {
            ClipboardSyncTargetFingerprints = (string[])["AA11", "aa22", "MISSING"],
        });
        var devices = new[]
        {
            Device("Desktop A", "AA11"),
            Device("Laptop B", "aa22"),
            Device("Phone C", "CC33"),
        };

        var targets = AutoClipboardSync.ResolveTargets(settings, devices);

        CollectionAssert.AreEqual(
            new[] { "Desktop A", "Laptop B" },
            targets.Select(static device => device.Alias).ToArray(),
            "Configured fingerprints resolve case-insensitively in stored order; offline picks stay silent.");
    }

    [TestMethod]
    public void ResolveTargetsReturnsEmptyWhenNothingMatches()
    {
        var empty = AutoClipboardSync.ResolveTargets(
            SettingsWith(s => s with { ClipboardSyncTargetFingerprints = [] }),
            (LocalSendDevice[])[Device("Desktop A", "AA11")]);
        Assert.AreEqual(0, empty.Count, "No configured targets resolves to nothing (silent path).");

        var offline = AutoClipboardSync.ResolveTargets(
            SettingsWith(s => s with { ClipboardSyncTargetFingerprints = (string[])["AA11"] }),
            Array.Empty<LocalSendDevice>());
        Assert.AreEqual(0, offline.Count, "Targets that are offline resolve to nothing.");
    }

    [TestMethod]
    public void ClipboardSyncSettingsRoundTripThroughJsonWithDefaultsOff()
    {
        var legacy = JsonSerializer.Deserialize("{}", AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.IsFalse(legacy.ClipboardSyncEnabled, "Clipboard sync stays off by default (matches macOS).");
        Assert.AreEqual(0, legacy.ClipboardSyncTargetFingerprints.Count);

        var settings = AppSettings.Default with
        {
            ClipboardSyncEnabled = true,
            ClipboardSyncTargetFingerprints = (string[])["aa11", " aa11 ", "BB22"],
        };
        var json = JsonSerializer.Serialize(
            AppSettingsFile.FromSettings(settings), AppSettingsJsonContext.Default.AppSettingsFile);
        var restored = JsonSerializer.Deserialize(json, AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();

        Assert.IsTrue(restored.ClipboardSyncEnabled);
        CollectionAssert.AreEqual(
            new[] { "AA11", "BB22" },
            restored.ClipboardSyncTargetFingerprints.ToArray(),
            "Stored fingerprints are trimmed, upper-cased, and de-duplicated.");
    }
}
