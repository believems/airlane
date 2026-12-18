namespace AirLane.Pages.Settings;

/// <summary>管理面行模型：只承载别名/指纹短缀/状态标记，PIN 值永不入模型（无值回显的数据面保证）。</summary>
internal sealed record RememberedPinRow(
    string Fingerprint,
    string Alias,
    string FingerprintPrefix,
    bool IsOffline,
    bool NeedsReenter);

/// <summary>
/// 「已记住 PIN 的设备」清除-only 管理面的纯判据：数据源＝有 PIN
/// 记忆或解密失败的记录（含 PIN-only 与已信任带 PIN，独立于信任列表过滤）；
/// 孤儿＝指纹不在发现列表（dim＋offline 标注判据）；解密失败行标「需重记」，
/// 任一解密失败 ⇒ 列表顶部存储不可用状态行。
/// </summary>
internal static class RememberedPinPanel
{
    /// <summary>Win 侧指纹短缀长度（维持信任列表既有 12 位惯例，不强求与 Mac 8 位同数）。</summary>
    internal const int FingerprintPrefixLength = 12;

    internal static string ShortPrefix(string fingerprint) =>
        fingerprint.Length > FingerprintPrefixLength ? fingerprint[..FingerprintPrefixLength] : fingerprint;

    /// <summary>
    /// 行集构建：有 PIN 记忆（缓存明文非空，等价 GetPin 非空）或解密失败的
    /// 记录入选——PIN-only 与已信任带 PIN 同列，无 PIN 的纯信任记录不进；
    /// 发现列表匹配大小写不敏感（指纹归一化同族）；行序按别名文化序
    /// （同信任列表惯例）。
    /// </summary>
    internal static IReadOnlyList<RememberedPinRow> BuildRows(
        IReadOnlyDictionary<string, TrustedDevice> entries,
        Func<string, bool> isPinUnreadable,
        IReadOnlyCollection<string> onlineFingerprints)
    {
        var online = onlineFingerprints.ToHashSet(StringComparer.OrdinalIgnoreCase);
        return entries
            .Where(pair => pair.Value.Pin is not null || isPinUnreadable(pair.Key))
            .Select(pair => new RememberedPinRow(
                pair.Key,
                pair.Value.Alias,
                ShortPrefix(pair.Key),
                IsOffline: !online.Contains(pair.Key),
                NeedsReenter: isPinUnreadable(pair.Key)))
            .OrderBy(static row => row.Alias, StringComparer.CurrentCulture)
            .ToList();
    }

    /// <summary>顶部存储不可用状态行判据：任一解密失败记录存在 ⇒ 呈现。</summary>
    internal static bool ShowStorageUnavailable(IReadOnlyList<RememberedPinRow> rows) =>
        rows.Any(static row => row.NeedsReenter);
}
