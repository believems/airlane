using AirLane.Models;
using LocalSendDotNet;
using static AirLane.Services.Transfers.TransferPresentation;

namespace AirLane.Services.Transfers;

/// <summary>批次失败明细行（对齐 Mac SendBatchFailure 三字段形态）：重试入口的持久化输入。</summary>
/// <param name="DisplayName">失败设备别名（行呈现）。</param>
/// <param name="Fingerprint">失败设备指纹（共享重发的对端解析键）。</param>
/// <param name="FailureCode">失败短码（pin / pin-rejected / rate-limited / peer-busy / declined 族（-untrusted / -receiving-off）/ cancelled / failed=消息正文）。</param>
sealed record OutgoingBatchFailure(
    string DisplayName,
    string Fingerprint,
    string FailureCode);

/// <summary>多目标批次终态汇总（三态对齐 macOS SendBatchSummary：全成/部分成功/全败 + 失败全清单）。</summary>
/// <param name="FirstError">失败首因短码：pin / pin-rejected（保存的 PIN 被拒）/ rate-limited / declined / declined-untrusted / declined-receiving-off（拒绝原因族）/ failed，或已本地化的消息正文。</param>
/// <param name="PinRejectedFingerprint">首因为 pin-rejected 时的对端指纹（引导文案的库存 PIN 判定与 {device} 槽位）。</param>
/// <param name="PinRejectedAlias">首因为 pin-rejected 时的对端别名。</param>
/// <param name="FailedTargets">失败全清单（逐台 displayName/fingerprint/failureCode——完整清单在发送页汇总区，通知正文只显前 3 台+「等 N 台」；null=空清单）。</param>
sealed record OutgoingBatchOutcome(
    BroadcastOutcomeKind Kind,
    int TotalCount,
    int SucceededCount,
    string? FirstError,
    string? PinRejectedFingerprint = null,
    string? PinRejectedAlias = null,
    IReadOnlyList<OutgoingBatchFailure>? FailedTargets = null)
{
    /// <summary>失败全清单（null 容错归一为空）。</summary>
    public IReadOnlyList<OutgoingBatchFailure> Failures => FailedTargets ?? [];
}

/// <summary>
/// 每台独立会话启动器（队列执行单元内运行）：异常/被拒/PIN 在启动器内部
/// 消化为结果不外抛；测试注入假执行器断言批次行为。
/// </summary>
delegate Task<OutgoingTransferResult> OutgoingSessionStarter(LocalSendDevice device);

/// <summary>
/// 多选群发/广播批次编排（对齐 macOS MultiTargetSendCoordinator）：每台设备
/// 独立标准会话（独立 transferId/进度/终态）——会话入队由
/// <see cref="OutgoingSessionStarter"/>（SubmitSessionAsync）内部完成，批次并发
/// 即队列 K 约束；单台失败/被拒/PIN 不阻断其余（失败隔离）；全部终态后三态
/// 汇总（复用 <see cref="SendBroadcastSummary"/>）＋失败全清单。
/// </summary>
static class OutgoingBatchRunner
{
    public static async Task<OutgoingBatchOutcome> RunAsync(
        IReadOnlyList<LocalSendDevice> devices,
        OutgoingSessionStarter startSession,
        Func<Exception, string> describeFailure)
    {
        var results = new OutgoingTransferResult[devices.Count];
        await Task.WhenAll(devices.Select(async (device, index) =>
        {
            // 不在此处再包一层队列执行单元：外层占席会与 startSession 内部的
            // 会话入队互相等待，批次台数达到 K 时死锁。
            try
            {
                results[index] = await startSession(device).ConfigureAwait(false);
            }
            catch (Exception exception)
            {
                // 失败隔离兜底：启动器异常归类为该台失败，批次继续。
                results[index] = new OutgoingTransferResult.Failed(
                    Guid.NewGuid(),
                    [],
                    new TransferFailureInfo("failed", describeFailure(exception), null));
            }
        })).ConfigureAwait(false);

        var succeededCount = results.Count(static result => result is OutgoingTransferResult.Completed);
        var kind = SendBroadcastSummary.Classify(devices.Count, succeededCount);
        var (firstError, pinRejectedFingerprint, pinRejectedAlias) = DescribeFirstFailure(devices, results);
        var failedTargets = (OutgoingBatchFailure[])
        [
            .. results.Zip(devices)
                .Where(static pair => pair.First is not OutgoingTransferResult.Completed)
                .Select(static pair => new OutgoingBatchFailure(
                    pair.Second.Alias,
                    pair.Second.Fingerprint,
                    FailureCode(pair.First)))
        ];
        return new OutgoingBatchOutcome(kind, devices.Count, succeededCount, firstError, pinRejectedFingerprint, pinRejectedAlias, failedTargets);
    }

    private static (string? FirstError, string? PinRejectedFingerprint, string? PinRejectedAlias) DescribeFirstFailure(
        IReadOnlyList<LocalSendDevice> devices,
        IReadOnlyList<OutgoingTransferResult> results)
    {
        for (var index = 0; index < results.Count; index++)
        {
            var result = results[index];
            if (result is OutgoingTransferResult.Completed)
                continue;
            // 失败首因描述：Failed 用其消息正文（执行器异常时为 describeFailure 结果），
            // 其余归类为短码（调用方按码本地化组装）。PIN 被拒（InvalidPin＝对端
            // 否定了提交的 PIN）独立成 pin-rejected 短码并携带对端上下文——批汇总
            // 通知据此补 SendPinRejectedGuide 引导文案（与单台失败通知同条件）。
            return result switch
            {
                OutgoingTransferResult.PinRequired { InvalidPin: true } => (
                    "pin-rejected",
                    devices[index].Fingerprint,
                    devices[index].Alias),
                OutgoingTransferResult.PinRequired => ("pin", null, null),
                OutgoingTransferResult.RateLimited => ("rate-limited", null, null),
                OutgoingTransferResult.Declined declined => (DeclineShortCode(declined.Reason), null, null),
                OutgoingTransferResult.Failed failed => (failed.Failure.Message, null, null),
                _ => ("failed", null, null),
            };
        }

        return (null, null, null);
    }

    /// <summary>
    /// 逐台失败短码（全清单形态）：与首因同族，另补批次语境成员——
    /// peer-busy/declined 族与批内取消（cancelled）。declined 族经
    /// <see cref="TransferPresentation.DeclineShortCode"/> 单源取值；Failed 用
    /// 消息正文（组装时已本地化，与 FirstError 同约定）。
    /// </summary>
    internal static string FailureCode(OutgoingTransferResult result) => result switch
    {
        OutgoingTransferResult.PinRequired { InvalidPin: true } => "pin-rejected",
        OutgoingTransferResult.PinRequired => "pin",
        OutgoingTransferResult.RateLimited => "rate-limited",
        OutgoingTransferResult.PeerBusy => "peer-busy",
        OutgoingTransferResult.Declined declined => DeclineShortCode(declined.Reason),
        OutgoingTransferResult.Cancelled => "cancelled",
        OutgoingTransferResult.Failed failed => failed.Failure.Message,
        _ => "failed",
    };
}
