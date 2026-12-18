using AirLane.Services.Devices;
using AirLane.TestSupport;
using LocalSendDotNet;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 设备级 PIN 的存取契约（D7）：按指纹读写（大小写不敏感归一）、空白视同
/// 未配置、未信任指纹新建 PIN-only 记忆记录（不构成接收信任）、值实际变化
/// 的 PIN 写入触发 Changed（管理面数据源含 PIN 有无，即时刷新；同值重写
/// 静默）、击键级写盘合并为一次防抖 flush。测试经
/// <see cref="TrustedDeviceStore.FilePathOverride"/> 落临时文件，不触碰真实
/// 用户数据。共享静态 store 的 Changed 计数互斥，类内串行。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class TrustedDevicePinTests
{
    private TemporaryDirectory? _directory;

    [TestInitialize]
    public void RedirectStore()
    {
        _directory = new TemporaryDirectory();
        TrustedDeviceStore.FilePathOverride = Path.Combine(_directory.Path, "trusted-devices.json");
        AirLane.Services.Platform.AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
    }

    [TestCleanup]
    public void RestoreStore()
    {
        TrustedDeviceStore.FilePathOverride = null;
        AirLane.Services.Platform.AppDiagnostics.LogDirectoryOverride = null;
        _directory?.Dispose();
    }

    [TestMethod]
    public void DevicePinRoundTripsAndBlankMeansUnset()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.Trust(new(fingerprint, "Test peer"));
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "新信任设备未配置 PIN。");

        TrustedDeviceStore.SetPin(fingerprint, "1234");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "PIN 写入后可读。");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint.ToLowerInvariant()),
            "指纹大小写不敏感归一查询。");

        TrustedDeviceStore.SetPin(fingerprint, "   ");
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "空白写入视同未配置。");
        Assert.IsTrue(TrustedDeviceStore.Contains(fingerprint), "信任记录在 PIN 清空后保留（信任与 PIN 解耦）。");
    }

    /// <summary>清空 PIN-only 记录与 RemovePin 同口径：未信任且无 PIN 的记录无信息，整条删不留空壳。</summary>
    [TestMethod]
    public void ClearingAPinOnlyRecordRemovesItEntirely()
    {
        var unknown = $"TEST-{Guid.NewGuid():N}";

        TrustedDeviceStore.SetPin(unknown, "1234");
        TrustedDeviceStore.SetPin(unknown, null);

        Assert.IsNull(TrustedDeviceStore.GetPin(unknown), "清空后无 PIN 可读。");
        Assert.IsFalse(TrustedDeviceStore.Entries.ContainsKey(unknown.ToUpperInvariant()),
            "未信任且无 PIN 的记录整条删，不留 {IsTrusted=false, Pin=null} 空壳。");
    }

    /// <summary>值实际变化的 PIN 写入触发 Changed（管理面数据源含 PIN 有无）；同值重写与未配置指纹清空静默。</summary>
    [TestMethod]
    public void DevicePinWriteRaisesTheChangedEventOnlyWhenTheValueChanges()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.Trust(new(fingerprint, "Test peer", LocalSendDeviceType.Desktop));
        var changes = 0;
        void OnChanged() => changes++;

        TrustedDeviceStore.Changed += OnChanged;
        try
        {
            TrustedDeviceStore.SetPin(fingerprint, "4321");
            Assert.AreEqual(1, changes, "值变化的 PIN 写入触发 Changed（管理面即时刷新）。");

            TrustedDeviceStore.SetPin(fingerprint, "4321");
            Assert.AreEqual(1, changes, "同值重写静默（无实际变化不虚发刷新）。");

            TrustedDeviceStore.SetPin(fingerprint, null);
            Assert.AreEqual(2, changes, "清空已配置的 PIN 触发 Changed。");

            TrustedDeviceStore.SetPin(fingerprint, null);
            Assert.AreEqual(2, changes, "已清空后的再次清空静默（无记忆可清）。");
        }
        finally
        {
            TrustedDeviceStore.Changed -= OnChanged;
        }
    }

    [TestMethod]
    public void DevicePinWriteForUntrustedFingerprintCreatesAPinOnlyRecord()
    {
        var unknown = $"TEST-{Guid.NewGuid():N}";

        TrustedDeviceStore.SetPin(unknown, "1234");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(unknown), "未信任指纹新建 PIN-only 记忆记录。");
        Assert.IsFalse(TrustedDeviceStore.Contains(unknown), "PIN-only 记录不构成接收信任。");
    }

    /// <summary>击键级写盘防抖：连续编辑合并为一次磁盘 flush，终值落盘。</summary>
    [TestMethod]
    [Timeout(10_000)]
    public async Task RapidPinEditsCoalesceIntoASingleDiskFlush()
    {
        var previous = TrustedDeviceStore.PinFlushDelay;
        TrustedDeviceStore.PinFlushDelay = TimeSpan.FromMilliseconds(50);
        try
        {
            var fingerprint = $"TEST-{Guid.NewGuid():N}";
            TrustedDeviceStore.Trust(new(fingerprint, "Test peer"));
            var baseline = TrustedDeviceStore.PinDiskFlushes;

            // 模拟行内编辑的击键序列：每字符一次 SetPin。
            foreach (var character in "525911")
                TrustedDeviceStore.SetPin(fingerprint, TrustedDeviceStore.GetPin(fingerprint) + character);

            await UntilAsync(() => TrustedDeviceStore.PinDiskFlushes > baseline);
            Assert.AreEqual(baseline + 1, TrustedDeviceStore.PinDiskFlushes,
                "六次击键只允许一次磁盘 flush。");
            Assert.AreEqual("525911", TrustedDeviceStore.GetPin(fingerprint), "内存终值完整。");

            var stored = System.Text.Json.JsonSerializer.Deserialize(
                await File.ReadAllTextAsync(TrustedDeviceStore.FilePathOverride!),
                AirLane.Services.Devices.TrustedDeviceJsonContext.Default.DictionaryStringTrustedDevice)!;
            var storedPin = stored[fingerprint.ToUpperInvariant()].Pin;
            Assert.IsTrue(AirLane.Services.Secrets.DpapiPinCipher.IsEncrypted(storedPin), "磁盘终值为密封形态（明文永不落盘）。");
            Assert.AreEqual("525911", AirLane.Services.Secrets.DpapiPinCipher.Decrypt(storedPin), "磁盘终值解密与内存一致。");
        }
        finally
        {
            TrustedDeviceStore.PinFlushDelay = previous;
        }
    }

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
}
