using LocalSendDotNet;

namespace AirLane.Services.Transfers;

enum ReceiveAccessDecision
{
    /// <summary>门卫直接放行并自动存盘完成接收。</summary>
    Allow,

    /// <summary>弹出确认环节（含「信任此设备」勾选）。</summary>
    Confirm,

    /// <summary>自动谢绝，不进入任何确认 UI。</summary>
    Reject,
}

/// <summary>接收访问控制四档的门卫裁决，接收行为的唯一维度（对齐 macOS ReceivePolicy）。</summary>
static class ReceiveAccessPolicy
{
    public static ReceiveAccessDecision Decide(ReceiveAccessMode access, bool senderTrusted) => access switch
    {
        ReceiveAccessMode.Off => ReceiveAccessDecision.Reject,
        ReceiveAccessMode.TrustedOnly => senderTrusted
            ? ReceiveAccessDecision.Allow
            : ReceiveAccessDecision.Reject,
        // Ask：非信任设备逐次确认，勾选信任后免打扰。
        ReceiveAccessMode.Ask => senderTrusted
            ? ReceiveAccessDecision.Allow
            : ReceiveAccessDecision.Confirm,
        ReceiveAccessMode.FullAccess => ReceiveAccessDecision.Allow,
        _ => throw new InvalidOperationException($"Unknown receive access mode: {access}"),
    };

    /// <summary>Reject 裁决的拒绝原因映射（403 扩展头与提示器的单源）：Off→ReceivingOff，其余 Reject 形态→Untrusted。</summary>
    public static TransferDeclineReason DeclineReason(ReceiveAccessMode mode) => mode == ReceiveAccessMode.Off
        ? TransferDeclineReason.ReceivingOff
        : TransferDeclineReason.Untrusted;
}
