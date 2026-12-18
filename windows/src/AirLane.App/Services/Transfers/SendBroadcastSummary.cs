namespace AirLane.Services.Transfers;

/// <summary>广播/多选批次的逐台结果汇总（对齐 macOS 全部尝试+结果汇总语义）。</summary>
enum BroadcastOutcomeKind
{
    AllSucceeded,
    PartiallySucceeded,
    Failed,
}

static class SendBroadcastSummary
{
    public static BroadcastOutcomeKind Classify(int totalDevices, int succeededDevices) => (totalDevices, succeededDevices) switch
    {
        (_, 0) => BroadcastOutcomeKind.Failed,
        (var total, var succeeded) when succeeded == total => BroadcastOutcomeKind.AllSucceeded,
        _ => BroadcastOutcomeKind.PartiallySucceeded,
    };

    /// <summary>结束态标题键：全成功/部分成功/全部失败三态。</summary>
    public static string StatusResourceKey(BroadcastOutcomeKind kind) => kind switch
    {
        BroadcastOutcomeKind.AllSucceeded => "SendBroadcastComplete",
        BroadcastOutcomeKind.PartiallySucceeded => "SendBroadcastPartial",
        _ => "SendBroadcastFailed",
    };
}
