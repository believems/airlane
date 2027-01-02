using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using static AirLane.Services.Transfers.TransferPresentation;

namespace AirLane.Services.Transfers;

/// <summary>Shared transport and notification lifecycle for page and tray sends.</summary>
static class OutgoingTransferService
{
    public static async Task<OutgoingTransferResult> SendAsync(
        LocalSendNode node,
        SendRequest request,
        bool verifyChecksums,
        IntlAccessor t,
        Action<TransferProgress> onProgress,
        string notificationKind)
    {
        var summary = ContentSummary(t, request.Items);
        // 分类依据：外发进度卡与完成/失败通知同面（同 tag 收口替换），归传输
        // 结果分类；页面/托盘/自动链路的发送共用本入口，一处分流全覆盖。
        var notification = NotificationGate.CanShow(
            AppSettingsStore.Load(),
            NotificationCategory.Transfers)
            ? AppNotificationService.StartTransferProgress(
                request.TransferId,
                t.Message(new("App", "NotificationSendProgressTitle"), ("device", request.Device.Alias)),
                summary, t.Message(new("App", "SendingTransferring")),
                0, request.TotalBytes, TransferProgressText(0, request.TotalBytes), notificationKind)
            : null;
        var progress = new Progress<TransferProgress>(value =>
        {
            onProgress(value);
            notification?.Report(summary, ProgressMessage(t, value.State, request.Device.Alias),
                value.BytesTransferred, value.TotalBytes,
                TransferProgressText(value.BytesTransferred, value.TotalBytes));
        });
        try
        {
            var outcome = CoreTransferOutcomeMapper.Map(await node.SendAsync(
                request.Device, request.Items,
                new SendOptions { Pin = request.Pin, ComputeSha256 = verifyChecksums },
                progress, request.CancellationToken).ConfigureAwait(false));
            // 外发终态留痕（操作日志面：动作名+时间戳，字段口径不含设备名/文件名；
            // PIN 只记携带存在性 present/none，值与长度不入日志）：
            // 取消不再只有瞬态气泡可寻，失败排障有应用日志可查。
            AppDiagnostics.LogOperation(
                $"Outgoing transfer ({request.TotalBytes} B) finished: {DescribeOutcome(outcome)}, pin={PinPresence(request.Pin)}");
            return outcome;
        }
        catch (OperationCanceledException) when (request.CancellationToken.IsCancellationRequested)
        {
            // 用户取消同样留痕（外发事件全量入账）；异常继续上抛走取消终态。
            AppDiagnostics.LogOperation(
                $"Outgoing transfer ({request.TotalBytes} B) finished: cancelled, pin={PinPresence(request.Pin)}");
            throw;
        }
        finally
        {
            if (notification is not null)
                await notification.RemoveAsync().ConfigureAwait(false);
        }
    }

    /// <summary>外发终态日志的 PIN 携带标记（present/none）：只判存在性，值与长度不入日志口径。</summary>
    private static string PinPresence(string? pin) => pin is null ? "none" : "present";

    /// <summary>外发完成通知出口（单台/批次汇总共用）；分类门控（传输结果）在调用方。</summary>
    public static void NotifyCompleted(IntlAccessor t, string deviceAlias, int count,
        IEnumerable<string> paths, NotificationDefaultAction action, string kind) =>
        AppNotificationService.ShowTransferComplete(
            t.Message(new("App", "NotificationSendCompleteTitle")),
            t.Message(new("App", "NotificationSendComplete"), ("count", count), ("device", deviceAlias)),
            kind, paths, action,
            t.Message(new("App", "NotificationOpenFile")),
            t.Message(new("App", "NotificationShowInFolder")));

    private static string DescribeOutcome(OutgoingTransferResult outcome) => outcome switch
    {
        OutgoingTransferResult.Completed completed => $"completed ({completed.Items.Count} items)",
        OutgoingTransferResult.Cancelled => "cancelled",
        OutgoingTransferResult.PinRequired pin => $"pin-required (invalid={pin.InvalidPin})",
        OutgoingTransferResult.RateLimited => "rate-limited",
        OutgoingTransferResult.PeerBusy => "peer-busy",
        OutgoingTransferResult.Declined declined => DeclineShortCode(declined.Reason),
        // 失败详情只记短码：异常消息（如 IOException 原文）可含本地文件路径，
        // 违操作日志「无文件名/内容」字段口径。
        OutgoingTransferResult.Failed failed => $"failed ({failed.Failure.Code})",
        _ => "unknown",
    };
}
