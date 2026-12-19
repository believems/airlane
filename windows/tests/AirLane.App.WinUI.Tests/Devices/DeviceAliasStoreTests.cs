using AirLane.Services.Devices;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 设备别名表（指纹→本地别名，纯显示层）：CRUD/持久化重载（文件重定向
/// 临时目录）＋显示名链三态（收藏名优先→本地别名→对端 alias 回落）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
[DoNotParallelize]
public sealed class DeviceAliasStoreTests
{
    private string? _storePath;

    [TestInitialize]
    public void RedirectStore()
    {
        _storePath = Path.Combine(Path.GetTempPath(), $"airlane-alias-{Guid.NewGuid():N}.json");
        DeviceAliasStore.FilePathOverride = _storePath;
    }

    [TestCleanup]
    public void RestoreStore()
    {
        DeviceAliasStore.FilePathOverride = null;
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
    public void UpsertPersistsAndReloadsAliases()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}".ToUpperInvariant();
        DeviceAliasStore.Upsert(fingerprint, "工作机");

        Assert.AreEqual("工作机", DeviceAliasStore.TryGet(fingerprint));
        // 落盘重载（同路径重设 Override 失效缓存）。
        DeviceAliasStore.FilePathOverride = _storePath;
        Assert.AreEqual("工作机", DeviceAliasStore.Entries[fingerprint]);
        Assert.AreEqual(1, DeviceAliasStore.Entries.Count);

        DeviceAliasStore.Upsert(fingerprint, "客厅 Mac");
        Assert.AreEqual("客厅 Mac", DeviceAliasStore.TryGet(fingerprint));
        Assert.AreEqual(1, DeviceAliasStore.Entries.Count, "同指纹覆写不增行。");
    }

    [TestMethod]
    public void RemoveDeletesTheAliasAndIsIdempotent()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}".ToUpperInvariant();
        DeviceAliasStore.Upsert(fingerprint, "alias");

        DeviceAliasStore.Remove(fingerprint);
        Assert.IsNull(DeviceAliasStore.TryGet(fingerprint));
        // 重复移除为无操作（无异常、不动盘档）。
        DeviceAliasStore.Remove(fingerprint);

        DeviceAliasStore.FilePathOverride = _storePath;
        Assert.IsEmpty(DeviceAliasStore.Entries);
    }

    [TestMethod]
    public void UpsertTrimsAndSkipsBlankInput()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}".ToUpperInvariant();
        DeviceAliasStore.Upsert(fingerprint, "  spaced  ");

        Assert.AreEqual("spaced", DeviceAliasStore.TryGet(fingerprint));
    }

    [TestMethod]
    public void DisplayNameChainPrefersFavoriteThenAliasThenPeer()
    {
        // 三态：收藏名优先（并存不合并）→本地别名→对端 alias 回落。
        Assert.AreEqual("收藏机", DeviceAliasStore.DisplayName("收藏机", "别名机", "对端名"));
        Assert.AreEqual("别名机", DeviceAliasStore.DisplayName(null, "别名机", "对端名"));
        Assert.AreEqual("别名机", DeviceAliasStore.DisplayName("  ", "别名机", "对端名"), "空白收藏名视为未设。");
        Assert.AreEqual("对端名", DeviceAliasStore.DisplayName(null, null, "对端名"));
        Assert.AreEqual("对端名", DeviceAliasStore.DisplayName(null, "  ", "对端名"), "空白别名视为未设。");
    }
}
