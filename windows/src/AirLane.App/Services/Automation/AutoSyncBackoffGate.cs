namespace AirLane.Services.Automation;

/// <summary>
/// 自动同步目标级退避闸（对齐 macOS AutoSyncBackoffGate）：无人值守链路
/// （剪贴板文本/图片、截图文件）对同一目标连续失败达阈值后暂停自动发送，
/// 成功或用户手动发送（显式 <see cref="Reset"/>）即解除。取消按失败计——
/// 用户取消自动同步卡片即「停止向该目标自动发送」的信号，连续取消达阈值
/// 同样触发暂停。进程级静态（对齐 PeerPinNotice 的 per-fingerprint 状态
/// 族），键为目标指纹（Trim＋ToUpperInvariant 归一，与 TrustedDeviceStore
/// 同口径）；内存态，不进快照不进配置。手动发送路径不经本闸（不受限），
/// 仅无人值守链路发送前检查 <see cref="IsSuppressed"/>。
/// </summary>
static class AutoSyncBackoffGate
{
    /// <summary>同目标连续失败暂停阈值（对齐 macOS 同目标 3 次暂停语义）。</summary>
    private const int ConsecutiveFailureLimit = 3;

    private static readonly Lock Gate = new();
    private static readonly Dictionary<string, int> ConsecutiveFailures = [];

    /// <summary>该目标是否处于连续失败暂停中：达到阈值的指纹暂停自动同步尝试。</summary>
    public static bool IsSuppressed(string fingerprint)
    {
        lock (Gate)
            return (ConsecutiveFailures.TryGetValue(Normalize(fingerprint), out var count) ? count : 0)
                >= ConsecutiveFailureLimit;
    }

    /// <summary>自动同步对该目标失败（含取消）记账：连续失败计数推进一格。</summary>
    public static void RecordFailure(string fingerprint)
    {
        lock (Gate)
        {
            var key = Normalize(fingerprint);
            ConsecutiveFailures[key] = (ConsecutiveFailures.TryGetValue(key, out var count) ? count : 0) + 1;
        }
    }

    /// <summary>自动同步对该目标成功记账：连续失败计数归零（中断连续失败链）。</summary>
    public static void RecordSuccess(string fingerprint)
    {
        lock (Gate)
            ConsecutiveFailures[Normalize(fingerprint)] = 0;
    }

    /// <summary>手动发送解除暂停：用户手动发送到该目标（成功终态）后自动同步恢复尝试。</summary>
    public static void Reset(string fingerprint)
    {
        lock (Gate)
            ConsecutiveFailures.Remove(Normalize(fingerprint));
    }

    /// <summary>键归一化：与 PeerPinNotice/TrustedDeviceStore 同式同族（Trim＋ToUpperInvariant）。</summary>
    private static string Normalize(string fingerprint) => fingerprint.Trim().ToUpperInvariant();
}
