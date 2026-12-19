namespace AirLane.Services.Transfers;

/// <summary>发送页批次汇总行（失败明细，本地化后的呈现文案）。</summary>
sealed record OutgoingBatchSummaryRow(
    string DisplayName,
    string Fingerprint,
    string FailureText);

/// <summary>
/// 发送页批次汇总（会话级呈现态，不入持久化）：最近一次含失败的批次三态
/// 计数＋失败全清单＋共享重发的源路径输入。行重试即出列（重试结果由传输
/// 行/通知/历史承载，汇总不随重试态刷新）。
/// </summary>
sealed record OutgoingBatchSummary(
    int TotalCount,
    int SucceededCount,
    IReadOnlyList<OutgoingBatchSummaryRow> Failures,
    IReadOnlyList<string> SourcePaths);

/// <summary>
/// 批次汇总呈现存储（会话级单槽：最近一批）：RunBatchAsync 收尾发布、
/// 发送页汇总区订阅渲染；重试逐行出列、Dismiss 手动收起、新批次覆盖。
/// </summary>
static class OutgoingBatchSummaryStore
{
    private static readonly Lock Gate = new();
    private static OutgoingBatchSummary? _current;

    public static event Action? Changed;

    public static OutgoingBatchSummary? Current
    {
        get
        {
            lock (Gate)
                return _current;
        }
    }

    public static void Publish(OutgoingBatchSummary summary)
    {
        lock (Gate)
            _current = summary;
        Changed?.Invoke();
    }

    /// <summary>行重试出列（重试由调用方发起后调用）：全清后单槽归空。</summary>
    public static void RemoveRow(string fingerprint)
    {
        lock (Gate)
        {
            if (_current is not { } current
                || current.Failures.All(row => !string.Equals(row.Fingerprint, fingerprint, StringComparison.OrdinalIgnoreCase)))
                return;
            var remaining = (OutgoingBatchSummaryRow[])
                [.. current.Failures.Where(row => !string.Equals(row.Fingerprint, fingerprint, StringComparison.OrdinalIgnoreCase))];
            _current = remaining.Length == 0
                ? null
                : current with { Failures = remaining };
        }

        Changed?.Invoke();
    }

    public static void Dismiss()
    {
        lock (Gate)
        {
            if (_current is null)
                return;
            _current = null;
        }

        Changed?.Invoke();
    }
}
