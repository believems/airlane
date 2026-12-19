using AirLane.Models;
using LocalSendDotNet;

namespace AirLane.Pages.History;

sealed record HistoryPageProps(
    string DownloadDirectory,
    Guid? NavigationHistoryId,
    Action<Guid> ConsumeNavigationHistory,
    IReceiveHistoryStore? HistoryStore = null,
    IOutgoingHistoryStore? OutgoingHistoryStore = null,
    // 发送历史行共享重发的发送链输入（null=重试不可用，呈现不受影响）。
    LocalSendNode? Node = null,
    AppRuntimeState? Runtime = null,
    Action<OutgoingTransferViewState?>? SetTransferOverlay = null,
    bool VerifyChecksumsOnSend = true);
