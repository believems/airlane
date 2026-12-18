using System.Security.Cryptography;
using AirLane.Services.Automation;
using AirLane.Services.Devices;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using AirLane.TestSupport;
using LocalSendDotNet;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 对端 PIN 记忆模型拆分（设计稿 §二.1/§三 D3）：信任标记与 PIN 记忆解耦——
/// Contains 只认 IsTrusted、未信任指纹 SetPin 新建 PIN-only 记录且不翻转任何
/// 信任谓词（TrustedOnly 裁决/截图信任闸/设置页信任列表过滤）、清信任（Remove）
/// 保留记忆 PIN、清除 PIN（RemovePin，管理面）不触碰信任标记、存量 json 缺
/// IsTrusted 字段默认 true（迁移零重写盘档）、PIN-only 形态落盘冷读保持。
/// 测试经 <see cref="TrustedDeviceStore.FilePathOverride"/> 落临时文件，不触碰
/// 真实用户数据。共享静态 store 互斥，类内串行。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class TrustedDeviceModelSplitTests
{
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

    /// <summary>PIN-only 记录不构成接收信任：Contains/TrustedOnly 裁决/截图信任闸/信任列表过滤全部不受翻转，GetPin 照常可读。</summary>
    [TestMethod]
    public void PinOnlyRecordDoesNotFlipTrustPredicates()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        TrustedDeviceStore.SetPin(fingerprint, "1234");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "未信任指纹的 PIN-only 记录照常可读。");
        Assert.IsFalse(TrustedDeviceStore.Contains(fingerprint), "PIN-only 记录不构成接收信任。");

        Assert.AreEqual(
            ReceiveAccessDecision.Reject,
            ReceiveAccessPolicy.Decide(ReceiveAccessMode.TrustedOnly, TrustedDeviceStore.Contains(fingerprint)),
            "TrustedOnly 档对 PIN-only 记录照旧拒绝（不翻转裁决）。");

        var coordinator = new AutoScreenshotSync(isTrustedFingerprint: TrustedDeviceStore.Contains);
        var devices = (LocalSendDevice[])[Device("Peer A", fingerprint)];
        var target = coordinator.ResolveTarget(
            AppSettings.Default with { ScreenshotSyncEnabled = true, ScreenshotSyncTargetFingerprint = fingerprint },
            devices);
        Assert.AreEqual(AutoScreenshotSync.ScreenshotTargetDecision.TargetNotTrusted, target.Decision,
            "截图信任闸对 PIN-only 记录照旧拒发。");

        Assert.IsTrue(
            TrustedDeviceStore.Entries.TryGetValue(fingerprint.ToUpperInvariant(), out var record),
            "Entries 保持全记录（含 PIN-only）。");
        Assert.IsFalse(record!.IsTrusted, "PIN-only 记录的信任标记为 false。");
        Assert.IsFalse(
            TrustedDeviceStore.Entries.Values.Where(d => d.IsTrusted)
                .Any(d => d.Fingerprint.Equals(fingerprint, StringComparison.OrdinalIgnoreCase)),
            "信任列表过滤判据（IsTrusted）不含 PIN-only 记录。");
    }

    /// <summary>信任生命周期与 PIN 记忆解耦：Trust 置标记、清信任（Remove）保留 PIN、清除 PIN（RemovePin）后无信息记录整条删。</summary>
    [TestMethod]
    public void TrustAndTrustRemovalLifecycleAroundPins()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.Trust(new(fingerprint, "Peer A"));
        TrustedDeviceStore.SetPin(fingerprint, "1234");
        Assert.IsTrue(TrustedDeviceStore.Contains(fingerprint), "Trust 后构成接收信任。");

        var changes = 0;
        void OnChanged() => changes++;
        TrustedDeviceStore.Changed += OnChanged;
        try
        {
            Assert.IsTrue(TrustedDeviceStore.Remove(fingerprint), "清信任命中记录返回 true。");
            Assert.AreEqual(1, changes, "清信任触发信任列表变更（现状）。");
        }
        finally
        {
            TrustedDeviceStore.Changed -= OnChanged;
        }

        Assert.IsFalse(TrustedDeviceStore.Contains(fingerprint), "清信任后不再构成接收信任。");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "清信任保留记忆 PIN。");
        Assert.IsTrue(
            TrustedDeviceStore.Entries.TryGetValue(fingerprint.ToUpperInvariant(), out var pinOnly),
            "清信任后记录保留（退化为 PIN-only 形态）。");
        Assert.IsFalse(pinOnly!.IsTrusted);

        // 未信任记录清除 PIN 后无信息：整条删。
        TrustedDeviceStore.RemovePin(fingerprint);
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "RemovePin 后 PIN 归 null。");
        Assert.IsFalse(TrustedDeviceStore.Entries.ContainsKey(fingerprint.ToUpperInvariant()), "未信任且无 PIN 的记录整条删除。");
    }

    /// <summary>升格路径（用例②逆序）：先建 PIN-only 再 Trust——升格合并既有记忆 PIN（Trust 未携带时保留），Remove 降级后重信任不丢记忆；冷读后升格态与记忆 PIN 均保持。</summary>
    [TestMethod]
    public void TrustUpgradeOfAPinOnlyRecordKeepsTheRememberedPin()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        TrustedDeviceStore.SetPin(fingerprint, "1234");
        TrustedDeviceStore.Trust(new(fingerprint, "Peer A"));

        Assert.IsTrue(TrustedDeviceStore.Contains(fingerprint), "升格后构成接收信任。");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "升格保留既有 PIN 记忆（调用方未携带时合并既有值）。");

        // Trust 同步写盘：冷读（重设 override 失效缓存）后升格态与记忆 PIN 均保持。
        TrustedDeviceStore.FilePathOverride = _path;
        Assert.IsTrue(TrustedDeviceStore.Contains(fingerprint), "冷读后升格态保持。");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "冷读后记忆 PIN 保持（升格值已随同步写盘密封落盘）。");
    }

    /// <summary>受信任记录的 RemovePin（管理面清除）：仅清 PIN 不触碰信任标记，实际清除触发 Changed（与 SetPin 同口径）；无记忆可清静默。</summary>
    [TestMethod]
    public void RemovePinOnTrustedRecordKeepsTrustAndRaisesChanged()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.Trust(new(fingerprint, "Peer A"));

        // 无记忆可清：静默（未命中 PIN 无实际变化，不虚发刷新）。
        var silentChanges = 0;
        void OnSilentChanged() => silentChanges++;
        TrustedDeviceStore.Changed += OnSilentChanged;
        try
        {
            TrustedDeviceStore.RemovePin(fingerprint);
            Assert.AreEqual(0, silentChanges, "无记忆可清的 RemovePin 静默。");
        }
        finally
        {
            TrustedDeviceStore.Changed -= OnSilentChanged;
        }

        TrustedDeviceStore.SetPin(fingerprint, "1234");
        var changes = 0;
        void OnChanged() => changes++;
        TrustedDeviceStore.Changed += OnChanged;
        try
        {
            TrustedDeviceStore.RemovePin(fingerprint);
            Assert.AreEqual(1, changes, "实际清除触发 Changed（管理面即时刷新）。");
        }
        finally
        {
            TrustedDeviceStore.Changed -= OnChanged;
        }

        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "管理面清除后 PIN 归 null。");
        Assert.IsTrue(TrustedDeviceStore.Contains(fingerprint), "受信任记录保留信任标记。");
    }

    /// <summary>存量迁移：无 IsTrusted 字段的 legacy json 反序列化默认 true（迁移零重写盘档）。</summary>
    [TestMethod]
    public void LegacyJsonWithoutIsTrustedDefaultsToTrusted()
    {
        File.WriteAllText(
            _path!,
            """
            {
              "FPLEGACY": {
                "Fingerprint": "FPLEGACY",
                "Alias": "Peer Legacy",
                "Pin": null
              }
            }
            """);
        var hash = FileHash(_path!);

        Assert.IsTrue(TrustedDeviceStore.Contains("FPLEGACY"), "存量缺字段默认受信任。");
        Assert.AreEqual(hash, FileHash(_path!), "默认 true 的迁移不重写盘档（零写盘）。");
    }

    /// <summary>PIN-only 形态落盘冷读保持：IsTrusted=false 不是内存态，重启后仍不构成接收信任。</summary>
    [TestMethod]
    [Timeout(10_000)]
    public async Task PinOnlyRecordSurvivesColdReload()
    {
        var previous = TrustedDeviceStore.PinFlushDelay;
        TrustedDeviceStore.PinFlushDelay = TimeSpan.FromMilliseconds(50);
        try
        {
            var fingerprint = $"TEST-{Guid.NewGuid():N}";
            // baseline 快照防 flaky：计数是进程级累计，他类用例可能先行垫高（PinTests/DpapiTests 同式）。
            var baseline = TrustedDeviceStore.PinDiskFlushes;
            TrustedDeviceStore.SetPin(fingerprint, "1234");
            await UntilAsync(() => TrustedDeviceStore.PinDiskFlushes > baseline);

            // 重设 override 失效缓存＝冷 Load（TrustedDevicePinDpapiTests 同式）。
            TrustedDeviceStore.FilePathOverride = _path;
            Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "冷读后记忆 PIN 保持。");
            Assert.IsFalse(TrustedDeviceStore.Contains(fingerprint), "冷读后 PIN-only 仍不构成接收信任。");
        }
        finally
        {
            TrustedDeviceStore.PinFlushDelay = previous;
        }
    }

    /// <summary>Remove/RemovePin 与 SetPin/Trust/GetPin/Contains 同归一口径：任意大小写/首尾空白形态的指纹命中同一条记录（归一 O(1) 直查），未知指纹静默不虚发 Changed。</summary>
    [TestMethod]
    public void RemoveAndRemovePinResolveFingerprintsThroughTheNormalizedLookup()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.Trust(new(fingerprint, "Peer A"));
        TrustedDeviceStore.SetPin(fingerprint, "1234");

        var changes = 0;
        void OnChanged() => changes++;
        TrustedDeviceStore.Changed += OnChanged;
        try
        {
            // 未知指纹：两清路径均静默（无记录无实际变化）。
            TrustedDeviceStore.Remove($"UNKNOWN-{Guid.NewGuid():N}");
            TrustedDeviceStore.RemovePin($"UNKNOWN-{Guid.NewGuid():N}");
            Assert.AreEqual(0, changes, "未知指纹的 Remove/RemovePin 静默。");

            // 任意形态（小写/首尾空白）命中归一存储键。
            TrustedDeviceStore.Remove("  " + fingerprint.ToLowerInvariant() + "  ");
            Assert.AreEqual(1, changes, "小写+空白形态的指纹命中归一记录。");
        }
        finally
        {
            TrustedDeviceStore.Changed -= OnChanged;
        }

        Assert.IsFalse(TrustedDeviceStore.Contains(fingerprint), "Remove 命中后信任清除。");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "Remove 保留记忆 PIN（降级 PIN-only）。");

        TrustedDeviceStore.RemovePin(fingerprint.ToLowerInvariant());
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "小写形态 RemovePin 命中归一记录，PIN 清除。");
        Assert.IsFalse(TrustedDeviceStore.Entries.ContainsKey(fingerprint.ToUpperInvariant()),
            "降级后无 PIN 无信息的记录整条删。");
    }

    private static LocalSendDevice Device(string alias, string fingerprint) => new(
        alias,
        "2.2",
        Environment.MachineName,
        LocalSendDeviceType.Desktop,
        fingerprint,
        true,
        (DeviceEndpoint[])[new DeviceEndpoint(System.Net.IPAddress.Loopback, 53317, LocalSendProtocol.Https)],
        DateTimeOffset.UtcNow);

    private static async Task UntilAsync(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the debounced PIN flush.");
            await Task.Delay(25);
        }
    }

    private static string FileHash(string path) =>
        Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(path)));
}
