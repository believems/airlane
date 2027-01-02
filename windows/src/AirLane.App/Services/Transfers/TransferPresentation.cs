using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using static AirLane.Utilities.ByteSize;

namespace AirLane.Services.Transfers;

static class TransferPresentation
{
    /// <summary>剪贴板图片大小上限（64MB）：接收判定与发送侧预检共用，双端同值（macOS clipboardImageByteLimit；单源于 <see cref="ClipboardPayloadRules"/>）。</summary>
    public const long ClipboardImageByteLimit = ClipboardPayloadRules.ClipboardImageByteLimit;

    public static bool IsText(IncomingItem item) =>
        item.ContentType.StartsWith("text/", StringComparison.OrdinalIgnoreCase);

    public static bool IsTextTransfer(IReadOnlyList<IncomingItem> items) =>
        items is [var item] && IsText(item);

    /// <summary>
    /// 剪贴板图片负载判定（整会话单文件 + 负载级三元组，判据单源于
    /// <see cref="ClipboardPayloadRules"/>——Web 上传短路与完成面分派同规则）：
    /// MIME ∈ png/jpeg/gif/bmp + 文件名四形态 + 大小 ≤64MB；文件名与 MIME
    /// 大小写不敏感。不命中走普通文件接收，现有路径零改动。
    /// </summary>
    public static bool IsClipboardImageTransfer(IReadOnlyList<IncomingItem> items) =>
        items is [var item]
        && ClipboardPayloadRules.IsClipboardImagePayload(item.FileName, item.ContentType, item.Size);

    /// <summary>
    /// 剪贴板文本负载判定（整会话单文件 + 负载级三元组，判据单源于
    /// <see cref="ClipboardPayloadRules"/>）：text/plain + clipboard.txt 或
    /// 10-13 位纯数字名 .txt + 大小 ≤1MB。
    /// </summary>
    public static bool IsClipboardTextTransfer(IReadOnlyList<IncomingItem> items) =>
        items is [var item]
        && ClipboardPayloadRules.IsClipboardTextPayload(item.FileName, item.ContentType, item.Size);

    /// <summary>剪贴板形态判定（文本或图片；负载形状判据，不含来源维度）：完成通知路由与历史排除共用。</summary>
    public static bool IsClipboardForm(IReadOnlyList<IncomingItem> items) =>
        IsClipboardImageTransfer(items)
        || IsClipboardTextTransfer(items);

    /// <summary>
    /// 单文件剪贴板形态按改名意图复核（与多文件会话 MatchForms 改名复核同族
    /// 判据）：改名项（targetFileNames 命中）不属剪贴板形态——改名=按文件
    /// 落盘保留＋通用完成面＋入史，交付门与取空条件共用。文本卡片无改名面
    /// （rename 框仅文件卡），文本形态恒不受影响。
    /// </summary>
    public static bool IsClipboardFormAfterRename(
        IReadOnlyList<IncomingItem> items,
        IReadOnlyDictionary<string, string> targetFileNames) =>
        items is [var item]
        && IsClipboardForm(items)
        && !targetFileNames.ContainsKey(item.Id);

    /// <summary>文本接收的正文预览（协议 preview 字段）；无预览返回 null。</summary>
    public static string? TextPreview(IReadOnlyList<IncomingItem> items) =>
        items.FirstOrDefault(static item => !string.IsNullOrEmpty(item.Preview))?.Preview;

    public static string IncomingSummary(IntlAccessor t, IReadOnlyList<IncomingItem> items) =>
        items switch
        {
            [var item] when IsText(item) => t.Message(new("App", "IncomingTextSummary")),
            [var item] => t.Message(new("App", "IncomingFileSummary"), ("file", item.FileName)),
            _ => t.Message(new("App", "IncomingItemsSummary"), ("count", items.Count)),
        };

    public static string ContentSummary(IntlAccessor t, IReadOnlyList<SendItem> items) => items.Count switch
    {
        1 when items[0] is SendTextItem => t.Message(new("App", "ContentOneTextMessage")),
        1 => t.Message(new("App", "ContentOneFile"), ("file", items[0].FileName)),
        _ => t.Message(new("App", "ContentItems"), ("count", items.Count)),
    };

    public static string TransferProgressText(long bytesTransferred, long totalBytes) => totalBytes > 0
        ? $"{FormatBytes(bytesTransferred)} / {FormatBytes(totalBytes)}"
        : FormatBytes(bytesTransferred);

    /// <summary>
    /// 拒绝原因→失败短码（单源）：declined（通用）/ declined-untrusted /
    /// declined-receiving-off。批次首因（OutgoingBatchRunner）、逐台失败清单、
    /// 历史行（OutgoingHistoryStore）与外发终态操作日志（OutgoingTransferService）
    /// 四消费点统一取值；短码→文案键的映射只在 <see cref="BatchFirstFailureText"/>。
    /// </summary>
    public static string DeclineShortCode(TransferDeclineReason reason) => reason switch
    {
        TransferDeclineReason.Untrusted => "declined-untrusted",
        TransferDeclineReason.ReceivingOff => "declined-receiving-off",
        _ => "declined",
    };

    /// <summary>
    /// 被拒终态文案（{device} 占位按目标别名填充）：untrusted 引导先被信任、
    /// receiving-off 引导对端开启接收、未指明走通用拒绝（官方对端/手点拒绝）。
    /// 原因→短码→文案键的映射单源于 <see cref="BatchFirstFailureText"/>（本
    /// 函数只做转发）。
    /// </summary>
    public static string DeclinedMessage(IntlAccessor t, TransferDeclineReason reason, string deviceAlias) =>
        BatchFirstFailureText(t, DeclineShortCode(reason), deviceAlias) ?? string.Empty;

    public static SendTransferStatus ResultState(
        IntlAccessor t,
        OutgoingTransferResult result,
        string deviceAlias,
        long requestedBytes) => result switch
        {
            OutgoingTransferResult.Completed completed => new SendTransferStatus(
                TransferState.Completed,
                deviceAlias,
                completed.Items.Sum(static item => item.BytesTransferred),
                completed.Items.Sum(static item => item.BytesTransferred),
                t.Message(new("App", "SentToDevice"), ("device", deviceAlias)),
                IsError: false),
            OutgoingTransferResult.Cancelled cancelled => new SendTransferStatus(
                TransferState.Cancelled,
                deviceAlias,
                cancelled.Items.Sum(static item => item.BytesTransferred),
                requestedBytes,
                t.Message(new("App", "TransferCancelled")),
                IsError: false),
            OutgoingTransferResult.Failed failed => new SendTransferStatus(
                TransferState.Failed,
                deviceAlias,
                failed.Items.Sum(static item => item.BytesTransferred),
                requestedBytes,
                failed.Failure.Message,
                IsError: true),
            OutgoingTransferResult.RateLimited => new SendTransferStatus(
                TransferState.Failed, deviceAlias, 0, requestedBytes,
                t.Message(new("App", "RateLimited")), IsError: true),
            OutgoingTransferResult.PinRequired => new SendTransferStatus(
                TransferState.Failed,
                deviceAlias,
                0,
                requestedBytes,
                t.Message(new("App", "TargetRequiresPin")),
                IsError: true),
            OutgoingTransferResult.PeerBusy => new SendTransferStatus(
                TransferState.Failed,
                deviceAlias,
                0,
                requestedBytes,
                t.Message(new("App", "TransferPeerBusy")),
                IsError: true),
            OutgoingTransferResult.Declined declined => new SendTransferStatus(
                TransferState.Failed,
                deviceAlias,
                0,
                requestedBytes,
                DeclinedMessage(t, declined.Reason, deviceAlias),
                IsError: true),
        };

    /// <summary>
    /// 批次失败首因/明细行呈现：短码（pin / pin-rejected / rate-limited /
    /// peer-busy / declined（-untrusted / -receiving-off）/ cancelled / failed）
    /// 本地化，消息正文（执行异常、gate 超时等组装时已本地化的文本）原样返回。
    /// peer-busy 与 declined 族各用对端正忙 / 对端拒绝文案（与
    /// <see cref="ResultState"/> 终态文案同键，与 failed 的通用失败文案区分）；
    /// declined 族三键均带 {device} 占位（拒绝原因总关联具体对端），
    /// <paramref name="deviceAlias"/> 为该行对端别名；pin-rejected 区别于 pin
    /// 用被拒文案（携带的 PIN 被对端否定，非「要求 PIN」），保存的 PIN 被拒的
    /// 引导文案由调用方按短码另行追加。短码→文案键的映射唯此维护
    /// （历史行经 <see cref="OutgoingFailureText"/> 自动同源）。
    /// </summary>
    public static string? BatchFirstFailureText(IntlAccessor t, string? firstError, string? deviceAlias = null) => firstError switch
    {
        null => null,
        "pin" => t.Message(new("App", "BroadcastFailurePin")),
        "pin-rejected" => t.Message(new("App", "BatchPinRejected")),
        "rate-limited" => t.Message(new("App", "RateLimited")),
        "peer-busy" => t.Message(new("App", "TransferPeerBusy")),
        "declined" => t.Message(new("App", "SendDeclined"), ("device", deviceAlias ?? string.Empty)),
        "declined-untrusted" => t.Message(new("App", "SendDeclinedUntrusted"), ("device", deviceAlias ?? string.Empty)),
        "declined-receiving-off" => t.Message(new("App", "SendDeclinedReceivingOff"), ("device", deviceAlias ?? string.Empty)),
        "failed" => t.Message(new("App", "TransferFailed")),
        "cancelled" => t.Message(new("App", "TransferCancelled")),
        _ => firstError,
    };

    /// <summary>
    /// 批汇总通知正文（toast 截断策略）：成功 N/失败 M 状态行＋失败明细前
    /// 3 台（「设备名: 原因」）＋「等 N 台」——完整清单在发送页汇总区
    /// （OutgoingBatchSummaryStore）。纯函数供单测钉死截断口径。
    /// </summary>
    public static string BatchFailureBody(
        IntlAccessor t,
        string status,
        IReadOnlyList<OutgoingBatchFailure> failures)
    {
        var builder = new System.Text.StringBuilder(status);
        foreach (var failure in failures.Take(3))
            builder.Append('\n').Append(
                t.Message(new("App", "SendBroadcastFailureDetail"),
                    ("device", failure.DisplayName),
                    ("reason", BatchFirstFailureText(t, failure.FailureCode, failure.DisplayName) ?? string.Empty)));
        if (failures.Count > 3)
            builder.Append('\n').Append(
                t.Message(new("App", "SendBroadcastFailureMore"), ("count", failures.Count - 3)));
        return builder.ToString();
    }

    /// <summary>
    /// 发送历史行失败线文案：短码走 <see cref="BatchFirstFailureText"/> 同族
    /// 本地化（declined 族 {device} 取历史行对端别名）；failed 携带消息正文
    /// （终态时已本地化）优先直出。
    /// </summary>
    public static string? OutgoingFailureText(IntlAccessor t, OutgoingHistoryEntry entry) => entry.FailureCode switch
    {
        null => null,
        "failed" => string.IsNullOrWhiteSpace(entry.FailureMessage)
            ? t.Message(new("App", "TransferFailed"))
            : entry.FailureMessage,
        var code => BatchFirstFailureText(t, code, entry.PeerAlias),
    };

    /// <summary>
    /// 接收完成标签键（纯函数供单测）：文本会话＝TextReceived；剪贴板图片
    /// 同步会话（判定＝剪贴板同步来源会话——与写回编排同判据，非通用落盘
    /// 会话）或零落盘项（全判据多文件会话/单文件剪贴板形态）＝
    /// WrittenToClipboard（交付面是剪贴板，落盘副本仅为写回暂存，不出现
    /// 「已保存」）；其余通用落盘＝ContentSaved。
    /// </summary>
    internal static string CompletedLabelKey(bool showText, bool clipboardImageSyncSession, int persistedCount) =>
        showText
            ? "TextReceived"
            : clipboardImageSyncSession || persistedCount == 0
                ? "WrittenToClipboard"
                : "ContentSaved";

    public static string ProgressMessage(
        IntlAccessor t,
        TransferState state,
        string deviceAlias) => state switch
        {
            TransferState.Preparing => t.Message(new("App", "PreparingForDevice"), ("device", deviceAlias)),
            TransferState.WaitingForAcceptance => t.Message(new("App", "WaitingForDevice"), ("device", deviceAlias)),
            TransferState.Transferring => t.Message(new("App", "SendingToDevice"), ("device", deviceAlias)),
            TransferState.Completed => t.Message(new("App", "SentToDevice"), ("device", deviceAlias)),
            TransferState.Cancelled => t.Message(new("App", "TransferCancelled")),
            TransferState.Failed => t.Message(new("App", "TransferFailed")),
        };
}
