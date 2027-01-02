namespace LocalSendDotNet;

/// <summary>prepare-upload 403 的策略拒绝原因（<see cref="TransferDeclineReasons.HeaderName"/> 扩展头的载荷）。</summary>
public enum TransferDeclineReason
{
    /// <summary>未指明：一切非策略拒绝路径（用户手点拒绝、决策超时、断连取消、停机收尾、对端未发头）。</summary>
    Unspecified = 0,

    /// <summary>接收策略为「仅信任设备」且发送方未受信任。</summary>
    Untrusted,

    /// <summary>接收策略为「关闭接收」。</summary>
    ReceivingOff,
}

/// <summary>
/// 拒绝原因与线上值的互转单源：头名与两枚取值供 V2Server（发出）与
/// V2HttpClient（解析）共用。解析采用宽容口径（双端统一）：修剪首尾空白、
/// 小写、与两值全字比较；取不到、空、未知值一律归 <see cref="TransferDeclineReason.Unspecified"/>
/// （发送端走通用拒绝文案，官方 LocalSend 对端无此头亦同路径）。
/// </summary>
internal static class TransferDeclineReasons
{
    /// <summary>策略拒绝原因的响应头名；只出现在策略自动拒绝的 prepare-upload 403 上。</summary>
    public const string HeaderName = "X-AirLane-Decline-Reason";

    private const string UntrustedValue = "untrusted";
    private const string ReceivingOffValue = "receiving-off";

    /// <summary>枚举到线上值；<see cref="TransferDeclineReason.Unspecified"/> 无线上形态（不写头）。</summary>
    public static string ToWireValue(TransferDeclineReason reason) => reason switch
    {
        TransferDeclineReason.Untrusted => UntrustedValue,
        TransferDeclineReason.ReceivingOff => ReceivingOffValue,
        _ => throw new ArgumentOutOfRangeException(nameof(reason)),
    };

    /// <summary>头值到枚举（宽容口径）；null、空白、未知值归 <see cref="TransferDeclineReason.Unspecified"/>。</summary>
    public static TransferDeclineReason Parse(string? headerValue) => headerValue?.Trim().ToLowerInvariant() switch
    {
        UntrustedValue => TransferDeclineReason.Untrusted,
        ReceivingOffValue => TransferDeclineReason.ReceivingOff,
        _ => TransferDeclineReason.Unspecified,
    };
}
