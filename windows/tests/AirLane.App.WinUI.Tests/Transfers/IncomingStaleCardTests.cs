using AirLane.Hooks.LocalSendNode;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 待决请求未经裁决即终结（决策超时/发送方断连/节点停止）的确认卡收回：Core
/// 发布收回事件，协调器据此派发 IncomingDismissed 自渲染快照剔除该请求，确认
/// 卡不滞留已失效请求。收回事件的发布面（超时/断连触发）由 Core 集成测试覆盖；
/// 此处覆盖协调器的派发面（事件→快照剔除动作）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class IncomingStaleCardTests
{
    private static IncomingTransferCoordinator Coordinator(Action<AppRuntimeAction> dispatch) => new(
        getIntl: () => null!,
        getNode: () => null,
        getRuntime: () => AppRuntimeState.Initial,
        dispatchRuntime: dispatch);

    [TestMethod]
    public void RemovalDispatchesIncomingDismissedForTheTerminatedRequest()
    {
        var dispatched = new List<AppRuntimeAction>();
        var requestId = Guid.NewGuid();

        Coordinator(dispatched.Add).OnIncomingRequestRemoved(requestId);

        Assert.AreEqual(1, dispatched.Count, "收回事件恰好派发一次快照剔除动作。");
        Assert.IsTrue(
            dispatched[0] is AppRuntimeAction.IncomingDismissed dismissed && dismissed.RequestId == requestId,
            "派发的是被终结请求的 IncomingDismissed（快照剔除）。");
    }

    [TestMethod]
    public void ReducerRemovesTheDismissedRequestAndToleratesReentry()
    {
        // Accept/Decline 的收回已由裁决路径派发：收回事件重入同一请求的
        // IncomingDismissed 幂等无副作用（快照不残留、不重复剔除）。
        var requestId = Guid.NewGuid();
        var sender = new LocalSendDevice("Sender", "2.2", null, LocalSendDeviceType.Desktop,
            new string('A', 64), false, [], DateTimeOffset.UtcNow);
        var request = new IncomingTransferRequest(requestId, Guid.NewGuid(), "session", sender, [], DateTimeOffset.UtcNow);
        var state = AppRuntimeState.Initial with { IncomingTransfers = (IncomingTransferRequest[])[request] };

        var after = LocalSendNodeRuntimeReducer.Reduce(state, new AppRuntimeAction.IncomingDismissed(requestId));
        Assert.IsEmpty(after.IncomingTransfers, "快照剔除被终结请求。");

        var again = LocalSendNodeRuntimeReducer.Reduce(after, new AppRuntimeAction.IncomingDismissed(requestId));
        Assert.IsEmpty(again.IncomingTransfers, "重入剔除幂等无副作用。");
    }
}
