namespace AirLane.Services.Tray;

/// <summary>
/// 托盘 flyout 发送保持开状态机（纯状态面供单测）：发送激活期（任一出站
/// overlay 在途——Pending/AwaitingPin）置 sticky 抑制失焦收起；用户显式
/// 收起置 latch 取消保持（本激活期内后续失焦恢复常规）；发送终态释放两
/// 位。IsPinned 钉状态为独立检查位（终态释放后照常生效），不在本机内。
/// </summary>
internal sealed class TrayFlyoutSendHoldState
{
    public bool IsActive { get; private set; }

    /// <summary>用户显式收起（latch）：本激活期内不再保持开。</summary>
    public bool CollapsedByUser { get; private set; }

    /// <summary>失焦是否保持开：发送激活（sticky）且未被用户显式收起取消。</summary>
    public bool HoldsOpen => IsActive && !CollapsedByUser;

    /// <summary>
    /// 出站激活沿：进入激活清 latch 开启保持；终态释放两位（尊重既有
    /// IsPinned——释放后失焦按常规/钉位收起或不收）。进度重发布非沿：
    /// 沿判保持既有 latch（用户显式收起不被进度流冲掉）。
    /// </summary>
    public void OnOutgoingChanged(bool outgoingActive)
    {
        if (outgoingActive == IsActive)
            return;
        IsActive = outgoingActive;
        CollapsedByUser = false;
    }

    /// <summary>显式收起（托盘 Toggle/面板动作）：激活期内置 latch 取消保持开。</summary>
    public void OnExplicitDismiss()
    {
        if (IsActive)
            CollapsedByUser = true;
    }
}
