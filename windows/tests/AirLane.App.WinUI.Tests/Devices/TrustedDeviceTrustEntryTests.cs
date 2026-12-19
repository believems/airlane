using AirLane.Services.Devices;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 详情页一键信任的落盘契约：条目字段完整（别名回退/TrustedAt 落当前时刻/
/// Pin 未配置）；取消信任降级信任面、保留 PIN 记忆。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class TrustedDeviceTrustEntryTests
{
    private static string StorePath() =>
        Path.Combine(Path.GetTempPath(), $"airlane-trust-{Guid.NewGuid():N}.json");

    private string? _storePath;

    [TestInitialize]
    public void RedirectStore()
    {
        _storePath = StorePath();
        TrustedDeviceStore.FilePathOverride = _storePath;
    }

    [TestCleanup]
    public void RestoreStore()
    {
        TrustedDeviceStore.FilePathOverride = null;
        // 测试档非关键数据，best-effort 删除：失败不失败测试。
        if (_storePath is not null)
        {
            try
            {
                File.Delete(_storePath);
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }

    [TestMethod]
    public void TrustPersistsEntryFields()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}".ToUpperInvariant();
        TrustedDeviceStore.Trust(new TrustedDevice(fingerprint, "MacBook Pro", null)
        {
            TrustedAt = DateTimeOffset.Now,
        });

        var entry = TrustedDeviceStore.Entries[fingerprint];
        Assert.AreEqual("MacBook Pro", entry.Alias, "别名按传入值落盘。");
        Assert.IsNull(entry.Pin, "PIN 与信任解耦，未配置为 null。");
        Assert.IsTrue(
            DateTimeOffset.UtcNow - entry.TrustedAt < TimeSpan.FromMinutes(1),
            "TrustedAt 落当前时刻（显式 init 赋值，非 0001-01-01 哨兵）。");
    }

    [TestMethod]
    public void RemoveTrustKeepsRememberedPin()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}".ToUpperInvariant();
        TrustedDeviceStore.Trust(new TrustedDevice(fingerprint, "MacBook Pro", null)
        {
            TrustedAt = DateTimeOffset.Now,
        });
        TrustedDeviceStore.SetPin(fingerprint, "1234");

        Assert.IsTrue(TrustedDeviceStore.Remove(fingerprint), "移除信任条目。");
        Assert.IsFalse(TrustedDeviceStore.Contains(fingerprint), "信任关系已移除。");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "取消信任保留 PIN 记忆。");
        Assert.IsTrue(
            TrustedDeviceStore.Entries.TryGetValue(fingerprint, out var record),
            "记录退化为 PIN-only 形态保留。");
        Assert.IsFalse(record!.IsTrusted, "信任标记降级为 false。");
    }
}
