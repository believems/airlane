namespace LocalSendDotNet;

internal sealed class PinRequiredException(bool invalidPin)
    : LocalSendException(invalidPin
        ? CoreText.PeerPinInvalid
        : CoreText.PeerPinRequired)
{
    public bool InvalidPin { get; } = invalidPin;
}

internal sealed class RateLimitedException()
    : LocalSendException(CoreText.RateLimited);

internal sealed class PeerBusyException()
    : LocalSendException(CoreText.TransferBusy);

/// <summary>
/// prepare-upload 403 的对端拒绝。分类靠类型不靠消息文本（沿用
/// <see cref="IncomingContentException.Code"/> 的既有纪律）；<see cref="Reason"/>
/// 是 403 扩展头的解析结果（无头/未知值＝Unspecified，走通用拒绝文案）。
/// </summary>
internal sealed class TransferDeclinedException(TransferDeclineReason reason)
    : LocalSendException(CoreText.TransferDeclined)
{
    /// <summary>对端拒绝的原因；Unspecified＝对端未指明（官方 LocalSend 或手点拒绝）。</summary>
    public TransferDeclineReason Reason { get; } = reason;
}

// Classification must survive translating the human-readable exception message.
internal sealed class IncomingContentException(string code, string message) : LocalSendException(message)
{
    public string Code { get; } = code;
}
