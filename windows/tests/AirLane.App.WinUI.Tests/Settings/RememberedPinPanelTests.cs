using AirLane.Pages.Settings;
using AirLane.Services.Devices;
using AirLane.TestSupport;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 管理面数据源与清除判据：数据源含 PIN-only 与已信任带 PIN（独立于信任
/// 列表）、清除调 RemovePin 后 GetPin=null 且行消失、孤儿 offline 判据
/// （大小写不敏感）、解密失败行标需重记＋顶部存储不可用状态行判据、
/// Win 12 位短缀、行模型无 PIN 值回显（结构保证）。纯判据直构 entries；
/// 清除链经 <see cref="TrustedDeviceStore.FilePathOverride"/> 落临时文件。
/// 共享静态 store 互斥，类内串行。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class RememberedPinPanelTests
{
    private TemporaryDirectory? _directory;

    [TestInitialize]
    public void RedirectStore()
    {
        _directory = new TemporaryDirectory();
        TrustedDeviceStore.FilePathOverride = Path.Combine(_directory.Path, "trusted-devices.json");
        AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
    }

    [TestCleanup]
    public void RestoreStore()
    {
        TrustedDeviceStore.FilePathOverride = null;
        AppDiagnostics.LogDirectoryOverride = null;
        _directory?.Dispose();
    }

    private static Dictionary<string, TrustedDevice> Entries(params TrustedDevice[] devices) =>
        devices.ToDictionary(static device => device.Fingerprint, static device => device, StringComparer.Ordinal);

    private static IReadOnlyList<RememberedPinRow> BuildRows(
        IReadOnlyDictionary<string, TrustedDevice> entries,
        string[]? online = null,
        Func<string, bool>? isPinUnreadable = null) =>
        RememberedPinPanel.BuildRows(entries, isPinUnreadable ?? (static _ => false), online ?? Array.Empty<string>());

    [TestMethod]
    public void RowsIncludePinOnlyAndTrustedWithPinButExcludeTrustedWithoutPin()
    {
        var entries = Entries(
            new TrustedDevice("FP-TRUSTED-PIN", "Trusted with pin") { Pin = "1234" },
            new TrustedDevice("FP-PIN-ONLY", "Pin only") { IsTrusted = false, Pin = "5678" },
            new TrustedDevice("FP-TRUSTED-NO-PIN", "Trusted without pin"));

        var rows = BuildRows(entries, online: ["FP-TRUSTED-PIN", "FP-PIN-ONLY", "FP-TRUSTED-NO-PIN"]);

        CollectionAssert.AreEquivalent(
            new[] { "FP-PIN-ONLY", "FP-TRUSTED-PIN" },
            rows.Select(static row => row.Fingerprint).ToArray(),
            "数据源＝有 PIN 记忆的记录（含 PIN-only 与已信任带 PIN）；无 PIN 的纯信任记录不进管理面。");
    }

    [TestMethod]
    public void OrphanRowsAreFlaggedOfflineWithCaseInsensitiveDiscoveryMatch()
    {
        var entries = Entries(
            new TrustedDevice("FP-ONLINE", "Online peer") { Pin = "1234" },
            new TrustedDevice("fp-lowercase-online", "Lowercase online") { IsTrusted = false, Pin = "5678" },
            new TrustedDevice("FP-ORPHAN", "Orphan peer") { Pin = "9012" });

        var rows = BuildRows(entries, online: ["FP-ONLINE", "FP-LOWERCASE-ONLINE"]);

        var byFingerprint = rows.ToDictionary(static row => row.Fingerprint, StringComparer.Ordinal);
        Assert.IsFalse(byFingerprint["FP-ONLINE"].IsOffline, "指纹在发现列表 ⇒ 非孤儿。");
        Assert.IsFalse(byFingerprint["fp-lowercase-online"].IsOffline, "发现列表匹配大小写不敏感。");
        Assert.IsTrue(byFingerprint["FP-ORPHAN"].IsOffline, "指纹不在发现列表 ⇒ 孤儿（dim＋offline 标注判据）。");
    }

    [TestMethod]
    public void UnreadableEntriesAppearAsRowsFlaggedNeedsReenterEvenWithoutPin()
    {
        var entries = Entries(
            new TrustedDevice("FP-BROKEN", "Broken peer") { Pin = null },
            new TrustedDevice("FP-HEALTHY", "Healthy peer") { Pin = "1234" });
        var unreadable = new HashSet<string>(StringComparer.Ordinal) { "FP-BROKEN" };

        var rows = BuildRows(entries, online: ["FP-BROKEN", "FP-HEALTHY"], isPinUnreadable: unreadable.Contains);

        var byFingerprint = rows.ToDictionary(static row => row.Fingerprint, StringComparer.Ordinal);
        Assert.IsTrue(byFingerprint.ContainsKey("FP-BROKEN"), "解密失败记录（缓存 Pin=null）仍进管理面。");
        Assert.IsTrue(byFingerprint["FP-BROKEN"].NeedsReenter, "解密失败行标「需重记」。");
        Assert.IsFalse(byFingerprint["FP-HEALTHY"].NeedsReenter, "可读记录不标需重记。");
    }

    [TestMethod]
    public void StorageUnavailableStatusLineAppearsIfAndOnlyIfAnyRowNeedsReenter()
    {
        var entries = Entries(
            new TrustedDevice("FP-BROKEN", "Broken peer") { Pin = null },
            new TrustedDevice("FP-HEALTHY", "Healthy peer") { Pin = "1234" });
        var unreadable = new HashSet<string>(StringComparer.Ordinal) { "FP-BROKEN" };

        var withBroken = BuildRows(entries, isPinUnreadable: unreadable.Contains);
        var healthyOnly = BuildRows(Entries(entries["FP-HEALTHY"]));

        Assert.IsTrue(RememberedPinPanel.ShowStorageUnavailable(withBroken), "任一解密失败 ⇒ 顶部存储不可用状态行。");
        Assert.IsFalse(RememberedPinPanel.ShowStorageUnavailable(healthyOnly), "全部可读 ⇒ 无状态行。");
        Assert.IsFalse(RememberedPinPanel.ShowStorageUnavailable([]), "空列表 ⇒ 无状态行。");
    }

    [TestMethod]
    public void FingerprintPrefixKeepsTheWindows12CharacterConvention()
    {
        var longFingerprint = new string('A', 64);
        Assert.AreEqual(new string('A', 12), RememberedPinPanel.ShortPrefix(longFingerprint), "长指纹截取前 12 位（Win 现有惯例）。");
        Assert.AreEqual("SHORT", RememberedPinPanel.ShortPrefix("SHORT"), "不足 12 位原样呈现。");

        var rows = BuildRows(Entries(new TrustedDevice(longFingerprint, "Peer") { Pin = "1234" }));
        Assert.AreEqual(new string('A', 12), rows[0].FingerprintPrefix, "行模型携带 12 位短缀。");
    }

    [TestMethod]
    public void RowModelNeverCarriesThePinValue()
    {
        const string pin = "987654";
        var rows = BuildRows(Entries(new TrustedDevice("FP-SECRET", "Secret peer") { Pin = pin }));

        var properties = typeof(RememberedPinRow).GetProperties();
        CollectionAssert.AreEquivalent(
            new[] { "Fingerprint", "Alias", "FingerprintPrefix", "IsOffline", "NeedsReenter" },
            properties.Select(static property => property.Name).ToArray(),
            "行模型字段白名单：只承载别名/短缀/状态标记，无任何 PIN 值字段（无值回显的结构保证）。");
        foreach (var property in properties)
        {
            var value = property.GetValue(rows[0])?.ToString();
            Assert.IsFalse(value?.Contains(pin) == true, $"属性 {property.Name} 不携带 PIN 值。");
        }
    }

    [TestMethod]
    public void RowsAreOrderedByAlias()
    {
        var entries = Entries(
            new TrustedDevice("FP-B", "b-device") { Pin = "1234" },
            new TrustedDevice("FP-A", "a-device") { Pin = "5678" });

        var rows = BuildRows(entries);

        CollectionAssert.AreEqual(
            new[] { "a-device", "b-device" },
            rows.Select(static row => row.Alias).ToArray(),
            "行序按别名文化序（同信任列表惯例）。");
    }

    [TestMethod]
    public void ClearRemovesThePinAndThePinOnlyRowDisappears()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.SetPin(fingerprint, "1234");
        var rows = BuildRows(TrustedDeviceStore.Entries, online: [fingerprint], isPinUnreadable: TrustedDeviceStore.IsPinUnreadable);
        Assert.AreEqual(1, rows.Count, "PIN-only 记忆进管理面。");

        TrustedDeviceStore.RemovePin(rows[0].Fingerprint);

        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "清除后 GetPin=null。");
        Assert.IsFalse(TrustedDeviceStore.Entries.ContainsKey(fingerprint.ToUpperInvariant()), "PIN-only 记录清除后整条删。");
        Assert.AreEqual(0, BuildRows(TrustedDeviceStore.Entries, isPinUnreadable: TrustedDeviceStore.IsPinUnreadable).Count, "清除后行消失。");
    }

    [TestMethod]
    public void ClearOnTrustedDeviceKeepsTrustButDropsThePinAndTheRow()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.Trust(new(fingerprint, "Trusted peer"));
        TrustedDeviceStore.SetPin(fingerprint, "1234");
        var rows = BuildRows(TrustedDeviceStore.Entries, online: [fingerprint], isPinUnreadable: TrustedDeviceStore.IsPinUnreadable);
        Assert.AreEqual(1, rows.Count, "已信任带 PIN 进管理面。");

        TrustedDeviceStore.RemovePin(rows[0].Fingerprint);

        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "清除后 GetPin=null。");
        Assert.IsTrue(TrustedDeviceStore.Contains(fingerprint), "清除 PIN 不动信任标记。");
        Assert.AreEqual(0, BuildRows(TrustedDeviceStore.Entries, isPinUnreadable: TrustedDeviceStore.IsPinUnreadable).Count, "清除后管理面行消失（信任列表不受影响）。");
    }
}
