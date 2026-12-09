namespace AirLane.Services.Transfers;

enum ReceiveAccessDecision
{
    /// <summary>门卫直接放行；后续是否自动存盘由 AutoSave 档位决定。</summary>
    Allow,

    /// <summary>弹出确认环节（含「信任此设备」勾选）。</summary>
    Confirm,

    /// <summary>自动谢绝，不进入任何确认 UI。</summary>
    Reject,
}

/// <summary>接收访问控制四档的门卫裁决。与 AutoSave（放行后的存盘行为）相互独立。</summary>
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
}
