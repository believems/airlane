using System.Collections.Concurrent;

namespace LocalSendDotNet;

/// <summary>
/// announce→register 的已知指纹冷却：对端 30s 广播叠加双端回应曾把稳态
/// register 推到 5-8 次/min；冷却窗（60s）内的重复 announce 不再回发，
/// 30s 广播节奏下回归约 1 次/min 出站心跳（对端侧同量级，含抖动合计
/// 2-3 次/min）。冷却键以 announce 指纹自洽：发送记录即回发事实，判定
/// 只看记录不看设备表包含——设备表可能以证书指纹收录对端（register 收侧
/// 键=证书指纹），表里查不到 announce 指纹不代表没回发过，不能借「首见」
/// 短路绕过冷却。证书指纹异于 announce 指纹的回发（永久身份形态，逐条
/// 重试永不成）也由调用方按 announce 指纹记窗；瞬时网络故障不记窗（下条
/// announce 即重试）。无发送记录（首见或仅收侧入表）即回发。在场/信息
/// 刷新不经此类——跳过路径由调用方照常把 announce 信息入设备表。
/// </summary>
internal sealed class AnnouncementRegisterCooldown(TimeSpan window)
{
    private readonly ConcurrentDictionary<string, DateTimeOffset> _lastSent = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>是否应回发 register：无发送记录或冷却窗外为真。</summary>
    public bool ShouldRegister(string fingerprint, DateTimeOffset now) =>
        !_lastSent.TryGetValue(fingerprint, out var last)
        || now - last >= window;

    /// <summary>记一次回发的冷却窗（成功与身份不匹配失败共用；瞬时网络故障不记，见类注）。</summary>
    public void Record(string fingerprint, DateTimeOffset now) => _lastSent[fingerprint] = now;

    /// <summary>
    /// 随设备表过期清理一并收缩：冷却记录仅对在场设备有意义，过期后的
    /// 再现身（记录已出窗）按无记录口径立即回发；记录不随会话无限累积。
    /// </summary>
    public int RemoveExpired(DateTimeOffset cutoff)
    {
        var removed = 0;
        foreach (var pair in _lastSent)
        {
            if (pair.Value >= cutoff)
                continue;
            if (_lastSent.TryRemove(pair.Key, out _))
                removed++;
        }

        return removed;
    }
}
