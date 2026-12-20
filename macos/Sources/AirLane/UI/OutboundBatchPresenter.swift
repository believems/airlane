import AirLaneRuntimeCore
import AppKit

// MARK: - 呈现载体

/// 悬浮批次进度呈现载体：出站批次呈现生命周期 presenter 面向本协议驱动
/// 进度呈现，不绑定具体载体类型——成员与载体的公共 API 同名同签，现役
/// 载体为 TransferHUDWindow（HUD 胶囊，AppDelegate 启动处 attach）；
/// DropZoneWindow 亦满足本协议（拖放预览载体保留 conformance，可换附）。
@MainActor
protocol FloatingBatchProgressSurface: AnyObject {
    /// 载体当前承载的会话方向：终态呈现与进度事件的路由归属依据。
    var transferDirection: DropZoneTransferDirection { get }
    /// 成功终态呈现位：动画期内进度与降级文案不覆写。
    var isShowingSuccess: Bool { get }
    /// 错误终态呈现位：动画期内进度与降级文案不覆写；自隐守卫依据。
    var isShowingError: Bool { get }
    /// 传输进行相位位：进度路由与终态弹窗的判定输入。
    var isPerformingDrop: Bool { get set }
    /// 载体可见度：复显判据（alpha 低于阈值视为用户已收起，接受回调
    /// 不再强制弹回）。
    var alphaValue: CGFloat { get }
    func setProgress(_ value: Double, direction: DropZoneTransferDirection)
    func setStatusText(_ text: String)
    func showSuccess(text: String)
    func showError(message: String)
    func resetFromSuccess()
    func setTransferDirection(_ direction: DropZoneTransferDirection)
    func show(under statusItem: NSStatusItem)
    func hide()
}

// MARK: - 宿主接线面

/// 出站批次 presenter 的宿主接线面：批次聚合输入对账、会话归属查询、
/// 批内取消通道、回调注册、菜单状态联动与控制台兜底——AppDelegate 实
/// 现，自测可注入替身。
@MainActor
protocol OutboundBatchPresenterHost: AnyObject {
    /// 载体呈现锚点（状态栏按钮）。
    var outboundBatchAnchor: NSStatusItem { get }
    /// 批次聚合输入：批内会话 ID 集对当前传输记录的对账。
    func outboundBatchRecords(for sessionIDs: Set<UUID>) -> [TransferRecord]
    /// 新出站会话的批代 token 查询：会话记账（含 token）先于首事件发布，
    /// 查询必中；批外会话与已收尾会话返回 nil。
    func outboundSessionBatchScope(of transferID: UUID) async -> UUID?
    /// 批内全部会话取消（120 秒安全网触发）。
    func cancelOutboundBatchTransfers(scope: UUID) async
    /// 接受/取消回调注册（FileSender 单回调槽，presenter 启动时接管一次，
    /// 归属守卫在 presenter 内按批代 token 匹配，批次换代无需重注册）。
    func registerOutboundBatchCallbacks(
        onAccepted: @escaping @Sendable (UUID, TransferSource, UUID?) -> Void,
        onCancelled: @escaping @Sendable (UUID, TransferSource, UUID?) -> Void
    ) async
    /// 批次后台化（8 秒宽限到期未接受）：状态栏菜单进入请求等待行形态。
    func outboundBatchBackgrounded()
    /// 批次回前台或收尾：清请求等待行形态。
    func outboundBatchForegrounded()
    /// 菜单刷新（后台化、接受与收尾相位落位）。
    func refreshOutboundBatchMenu()
    /// 控制台活动兜底：载体被接收会话占用时的终态可见面。
    func recordOutboundBatchActivity(
        title: String,
        detail: String,
        symbolName: String,
        tone: AirLaneConsoleHealthTone
    )
}

// MARK: - presenter

/// 出站批次呈现生命周期 presenter：单槽批次句柄（批代 token/批内会话
/// 集/接受位/焦点会话）、8 秒宽限后台化与 120 秒安全网计时器、接受/取
/// 消回调接线、聚合进度刷新与收尾三态呈现。拖放与菜单发起两入口共用
/// 本管道。批次归属一律按批代 token 匹配（source 不作判据）：批内会话
/// 构造时透传 token，回调与事件桥按「批次进行且 token 匹配当前批」判
/// 归属。呈现载体经 FloatingBatchProgressSurface 注入；计时与自隐时长
/// 经构造参数注入（自测缩短等待）。
@MainActor
final class OutboundBatchPresenter {
    /// 批次启动参数。
    struct Start {
        /// 起批状态行：拖放路径为请求等待文案；菜单发起直落发送文案
        /// （菜单路径无请求等待相位）。
        let initialStatusText: String
        /// 目标数：接受回调状态行与降级排队计数的文案输入。
        let targetCount: Int
        /// 单目标显示名（单目标状态行用；多目标走目标数键）。
        let singleTargetDisplayName: String?
        /// 起批即呈现载体：拖放与菜单发起两入口均弹（拖放预览大窗已
        /// 按落放切换时序退场，HUD 载体由起批呈现）；不弹的入口（如设
        /// 置窗已开）由调用侧置 false。
        let presentsSurface: Bool
    }

    /// 批次收尾三态参数。
    struct Finish {
        let kind: SendBatchOutcomeKind
        /// 部分成功面板文案（成功台数/总数）。
        let partialSummaryText: String
        /// 全败面板文案（失败归码映射后的用户向短文案）。
        let failureHeadlineText: String
        /// 失败明细行（载体被接收会话占用时控制台兜底）。
        let failureLinesText: String
        /// 目标显示名（成功控制台兜底）。
        let targetDisplayName: String
    }

    // MARK: 单槽批次句柄（单槽载体=单批：批次进行期间新批次被拒）

    /// 批次进行位：起批与收尾之间为真——单槽载体=单批的拒绝判据。
    private(set) var isBatchRunning = false
    /// 当前批次的批代 token：起批生成、收尾清空，非 nil ⟺ isBatchRunning。
    /// 批内会话构造时透传该 token，接受/取消回调与事件桥按「批次进行
    /// 且 token 匹配当前批」判会话归属：批外会话（自动同步链路、控制台
    /// 重试，token 为 nil）不误入当前批——不误取消批次计时器、不误置
    /// 接受位、不误弹 Cancelled、不污染聚合进度。
    private(set) var batchScope: UUID?
    /// 批内会话集：出站 transferChanged 新会话事件到达时按 token 归属
    /// 入批；批内会话每次变更重算聚合进度——按 ID 事件路由，多会话互
    /// 不覆盖。
    private(set) var batchSessionIDs: Set<UUID> = []
    /// 降级单焦点行会话：批内最新有进度事件的会话。
    private(set) var focusSessionID: UUID?
    /// 批次接受位（批次专属）：任一批内会话被对端接受即置位，8 秒宽限
    /// 计时只读本位、不读收发共用状态——接收会话进行不阻断批次的载体
    /// 后台化。
    private(set) var isBatchAccepted = false

    private weak var surface: FloatingBatchProgressSurface?
    private weak var host: OutboundBatchPresenterHost?

    private var graceTimer: Task<Void, Never>?
    private var safetyTimer: Task<Void, Never>?

    private let graceInterval: TimeInterval
    private let safetyInterval: TimeInterval
    private let successDismissInterval: TimeInterval
    private let failureDismissInterval: TimeInterval
    private let cancelledDismissInterval: TimeInterval

    init(
        graceInterval: TimeInterval = 8,
        safetyInterval: TimeInterval = 120,
        successDismissInterval: TimeInterval = 1.2,
        failureDismissInterval: TimeInterval = 3,
        cancelledDismissInterval: TimeInterval = 2
    ) {
        self.graceInterval = graceInterval
        self.safetyInterval = safetyInterval
        self.successDismissInterval = successDismissInterval
        self.failureDismissInterval = failureDismissInterval
        self.cancelledDismissInterval = cancelledDismissInterval
    }

    func attach(surface: FloatingBatchProgressSurface, host: OutboundBatchPresenterHost) {
        self.surface = surface
        self.host = host
    }

    /// 接受/取消回调接管（宿主单回调槽）：启动时注册一次，归属守卫按
    /// 批代 token 匹配，批次换代无需重注册。
    func activateCallbacks() async {
        await host?.registerOutboundBatchCallbacks(
            onAccepted: { [weak self] transferID, source, scope in
                Task { @MainActor in
                    self?.handleAccepted(transferID: transferID, source: source, scope: scope)
                }
            },
            onCancelled: { [weak self] transferID, source, scope in
                Task { @MainActor in
                    self?.handleCancelled(transferID: transferID, source: source, scope: scope)
                }
            }
        )
    }

    // MARK: 批次启动

    /// 起批：复位载体陈旧终态、切发送方向、落初始状态行、登记批次句柄、
    /// 起 8 秒宽限与 120 秒安全网计时器。返回批代 token（入口透传进发送
    /// 管道作会话归属凭据）；批次进行中调用返回 nil——单槽载体=单批，
    /// 新批次由入口走拒绝通知。
    @discardableResult
    func beginBatch(_ start: Start) -> UUID? {
        guard !isBatchRunning else { return nil }
        cancelTimers()
        let scope = UUID()
        isBatchRunning = true
        batchScope = scope
        batchSessionIDs = []
        focusSessionID = nil
        isBatchAccepted = false
        acceptedTargetCount = start.targetCount
        acceptedSingleTargetDisplayName = start.singleTargetDisplayName
        if let surface {
            // 复位陈旧终态：成功/错误动画残留（isShowingSuccess）会挡住
            // 进度与终态呈现（setProgress/showSuccess 均守卫成功态），
            // 复位后再进批次相位，与前批残留态解耦。
            // 覆盖语义（与 handleAccepted 的方向守卫分野）：起批是本地
            // 主动动作，无条件抢占载体切 sending——载体正承载接收会话
            // （receiving）时其接收呈现被本批覆盖，这是单槽面板双向互
            // 覆的既有语义；handleAccepted 是对端驱动的被动回调，故在
            // receiving 时守卫不抢。
            surface.resetFromSuccess()
            surface.setTransferDirection(.sending)
            surface.setStatusText(start.initialStatusText)
            surface.isPerformingDrop = true
            if start.presentsSurface {
                presentSurface()
            }
        }
        startGraceTimer()
        startSafetyTimer(scope: scope)
        return scope
    }

    /// 批次收尾：计时器取消、句柄清空、载体三态呈现（成功 1.2 秒/部分
    /// 成功 3 秒/全败 3 秒自隐，非常驻）与控制台兜底。通知链路归各入口
    /// （拖放与菜单既有通知形态，与面板呈现同构不重造）。
    func finishBatch(_ finish: Finish) {
        cancelTimers()
        isBatchRunning = false
        batchScope = nil
        batchSessionIDs = []
        focusSessionID = nil

        switch finish.kind {
        case .allSucceeded:
            logTransfer("✅ Final Success: Showing popup.")
            host?.outboundBatchForegrounded()
            if let surface, surface.transferDirection == .sending {
                surface.showSuccess(text: "Sent!")
                presentSurface()
                scheduleDismiss(after: successDismissInterval, errorPinned: false)
            } else {
                host?.recordOutboundBatchActivity(
                    title: "Transfer sent",
                    detail: "Sent to \(finish.targetDisplayName)",
                    symbolName: "tray.and.arrow.up.fill",
                    tone: .good
                )
            }
        case .partiallySucceeded:
            logTransfer("⚠️ Batch partially succeeded: \(finish.partialSummaryText)")
            host?.outboundBatchForegrounded()
            if let surface, surface.transferDirection == .sending {
                surface.showError(message: finish.partialSummaryText)
                presentSurface()
                logTransfer("🚨 UI: Showing partial success status: \(finish.partialSummaryText)")
                scheduleDismiss(after: failureDismissInterval, errorPinned: true)
            } else {
                host?.recordOutboundBatchActivity(
                    title: finish.partialSummaryText,
                    detail: finish.failureLinesText,
                    symbolName: "exclamationmark.triangle.fill",
                    tone: .warning
                )
            }
        case .allFailed:
            // 整批取消必致批次失败收尾：安全网到期按批代 token 取消全批
            // 会话，onCancelled 先弹的「Cancelled」错误窗存活期内由保留
            // 分支接住；该窗自隐先于收尾到达时，收尾 showError 的自隐窗
            // 即批次失败的失败反馈面。
            if let surface, surface.isShowingError {
                logTransfer("🛑 [App] Batch finished after cancellation; keeping the cancel popup.")
            } else {
                host?.outboundBatchForegrounded()
                if let surface, surface.transferDirection == .sending {
                    surface.showError(message: finish.failureHeadlineText)
                    presentSurface()
                    logTransfer("🚨 UI: Showing error status: \(finish.failureHeadlineText)")
                    scheduleDismiss(after: failureDismissInterval, errorPinned: true)
                } else {
                    host?.recordOutboundBatchActivity(
                        title: "File send failed",
                        detail: finish.failureLinesText,
                        symbolName: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                }
            }
        }
        isBatchAccepted = false
    }

    /// 批次任务返回后的计时器收口（120 秒安全网在批次收尾时不再待命；
    /// 8 秒宽限同点取消）。
    func cancelTimers() {
        graceTimer?.cancel()
        safetyTimer?.cancel()
        graceTimer = nil
        safetyTimer = nil
    }

    // MARK: 事件桥成员收集与聚合刷新

    /// 事件桥成员收集：批次进行期间新出现的出站会话按批代 token 归属
    /// 入批（token 比对在回 MainActor 之后取值，入批前重查批次进行位：
    /// 查询挂起期间批次收尾或换代时按当前批判——陈旧会话不落新批集合，
    /// 已收尾批次不再入集）；批内会话每次变更重算聚合进度。source 不作
    /// 判据——批内会话经发送管道透传 token（拖放与菜单/剪贴板同管道），
    /// 自动同步链路（token 为 nil）天然不入批。
    func ingestOutgoingTransferEvent(_ transfer: TransferRecord, isNewTransfer: Bool) async {
        guard isBatchRunning, transfer.direction == .outgoing else { return }
        if isNewTransfer {
            let sessionScope = await host?.outboundSessionBatchScope(of: transfer.id)
            if isBatchRunning, let sessionScope, sessionScope == batchScope {
                batchSessionIDs.insert(transfer.id)
            }
        }
        if batchSessionIDs.contains(transfer.id) {
            if transfer.progress > 0 {
                focusSessionID = transfer.id
            }
            refreshAggregatedProgress()
        }
    }

    /// 重算活跃批次的聚合进度并更新载体：聚合输入=批内 ID ∩ 宿主对账
    /// 记录，TransferBatchProgress 纯函数求和（活跃会话
    /// transferredBytes/totalBytes）；聚合有效 → 进度条直发（对齐接收侧
    /// 逐事件直发，不参与 UI 刷新合并去抖）；聚合返回 nil（任一活跃会话
    /// totalBytes ≤ 0，或活跃会话数为 0——事件缺失/批次即将收尾）→ 降
    /// 级单焦点行。相位守卫（批次进行且载体非成功/错误终态）替代拖放相
    /// 位位：终态呈现期内进度与降级文案不再覆写——多目标批次单台取消后
    /// 「Cancelled」错误窗不被降级排队文案覆写。
    func refreshAggregatedProgress() {
        guard let surface, isBatchRunning,
              !surface.isShowingError, !surface.isShowingSuccess else { return }
        let batchRecords = host?.outboundBatchRecords(for: batchSessionIDs) ?? []
        if let aggregated = TransferBatchProgress.aggregate(records: batchRecords) {
            surface.setProgress(
                Double(aggregated.transferredBytes) / Double(aggregated.totalBytes),
                direction: .sending
            )
            return
        }
        presentDegradedProgress(batchRecords: batchRecords)
    }

    /// 降级回退单焦点行：取批次内最新有进度事件的会话单独呈现进度（复
    /// 用载体现有单进度条呈现路径，不新造组件），其余以排队计数文案
    /// （`Sending to \(n) devices...` 键，n=批内会话数）；尚无任何有进
    /// 度会话（全员排队）时状态行显示 `Queued` 键、进度 0。方向守卫与
    /// setProgress(_:direction:) 的载体方向路由同构：载体承载接收会话
    /// 时降级文案不落状态行，进度条由载体方向守卫自行丢弃。
    private func presentDegradedProgress(batchRecords: [TransferRecord]) {
        guard let surface, isBatchRunning,
              !surface.isShowingError, !surface.isShowingSuccess,
              surface.transferDirection == .sending else { return }
        let nonTerminal = batchRecords.filter { !$0.status.isTerminal }
        let focusRecord = nonTerminal.first { $0.id == focusSessionID } ?? nonTerminal.last
        if let focusRecord {
            surface.setProgress(focusRecord.progress, direction: .sending)
            surface.setStatusText(Self.sendingToDevicesText(count: max(batchSessionIDs.count, 1)))
        } else {
            surface.setProgress(0, direction: .sending)
            surface.setStatusText("Queued")
        }
    }

    /// `Sending to \(n) devices...` 插值键：表值模板经 localized 取出后
    /// 替换占位——多目标状态行、降级排队计数与菜单发起的起批状态行
    /// 共用，不另造键。
    static func sendingToDevicesText(count: Int) -> String {
        AirLaneLocalization.localized("Sending to \\(n) devices...")
            .replacingOccurrences(of: "\\(n)", with: "\(count)")
    }

    // MARK: 接受/取消回调

    /// 会话接受回调：归属判据=批次进行且批代 token 匹配当前批（source
    /// 不作判据——批内会话任一入口被对端接受同驱动批次呈现），token 非
    /// nil 由批次进行期 batchScope 非 nil 保证。归属由回调同步自带、不
    /// 依赖事件桥入批时序（事件桥与回调通道无共享 FIFO，集合成员判据
    /// 在事件消费延迟超一次 prepare-upload 往返时会静默漏判，8 秒误后
    /// 台化+120 秒误取消在途传输）。
    private func handleAccepted(transferID: UUID, source: TransferSource, scope: UUID?) {
        guard isBatchRunning, scope != nil, scope == batchScope else { return }
        graceTimer?.cancel()
        safetyTimer?.cancel()

        isBatchAccepted = true
        host?.outboundBatchForegrounded()

        guard let surface else { return }
        // 载体呈现（批次状态之外，受方向守卫）：载体承载接收会话
        // （receiving）时不触碰——resetFromSuccess 会把方向复位 idle
        // 并清 isPerformingDrop，setTransferDirection(.sending) 再切向
        // 发送侧后，接收进度事件被 setProgress 的方向守卫永久丢弃，接
        // 收呈现彻底丢失。idle 视为载体空闲：批次启动已切 sending，
        // idle 只出现在接收会话收尾复位之后，发送相位照常落载体。
        if surface.transferDirection != .receiving {
            surface.resetFromSuccess()
            surface.setTransferDirection(.sending)
            // 发起状态行：单目标呈现设备名；多目标走目标数键。
            let statusText: String
            if let singleName = acceptedSingleTargetDisplayName {
                statusText = "Sending to \(singleName)..."
            } else {
                statusText = Self.sendingToDevicesText(count: acceptedTargetCount)
            }
            surface.setStatusText(statusText)
            surface.isPerformingDrop = true
            // 仅在载体未被用户收起时复显（已挂后台则尊重后台态，反馈
            // 走状态栏菜单）。
            if surface.alphaValue > 0.1 {
                presentSurface()
            } else {
                logTransfer("📲 Transfer started in background mode.")
                host?.refreshOutboundBatchMenu()
            }
        }
    }

    /// 会话取消回调：归属判据与接受回调同口径（批次进行且 token 匹
    /// 配）。取消清后台等待行并按载体相位弹「Cancelled」错误窗（收发分
    /// 向守卫：方向不匹配时取消不弹错误载体，反馈走日志链路，不覆盖接
    /// 收呈现）。
    private func handleCancelled(transferID: UUID, source: TransferSource, scope: UUID?) {
        guard isBatchRunning, scope != nil, scope == batchScope else { return }
        host?.outboundBatchForegrounded()
        guard let surface else { return }
        logTransfer(
            "🛑 [App] fileSender.onCancelled handling on MainActor. "
                + "PerformingDrop: \(surface.isPerformingDrop), "
                + "ShowingSuccess: \(surface.isShowingSuccess)"
        )
        if surface.isPerformingDrop, !surface.isShowingSuccess,
           surface.transferDirection == .sending {
            logTransfer("🚨 [App] Showing Cancelled error on batch surface.")
            surface.showError(message: "Cancelled")
            scheduleDismiss(after: cancelledDismissInterval, errorPinned: false)
        } else {
            logTransfer("⚠️ [App] Ignored cancellation because window state doesn't match dropping state.")
        }
    }

    // MARK: 计时器

    /// 8 秒宽限计时：未接受即载体后台化（isRequestingInBackground 置
    /// 位、菜单请求等待行就位）。判定按批次相位（批次专属接受位+批次
    /// 存活位），与载体 isPerformingDrop 解耦：接收刚收尾复位的窄窗内
    /// 批次照常后台化。hide 侧效应按载体方向收口：承载接收会话
    /// （receiving）时不藏接收呈现，sending/idle 残留载体照常收口隐藏。
    private func startGraceTimer() {
        let nanoseconds = Self.nanoseconds(from: graceInterval)
        graceTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.gracePeriodExpired()
        }
    }

    @MainActor
    private func gracePeriodExpired() {
        guard !isBatchAccepted, isBatchRunning else { return }
        logTransfer("⏱️ Grace period expired: Hiding to background...")
        if let surface, surface.transferDirection != .receiving {
            surface.hide()
        }
        host?.outboundBatchBackgrounded()
    }

    /// 120 秒安全网：握手+传输全生命周期超时兜底，接受即取消（批次任务
    /// 返回时 cancelTimers 收口）。安全网与载体相位解耦：接收成功动画清
    /// 位 isPerformingDrop 的窄窗内照常触发，批内会话按批代 token 整批
    /// 取消（只取消最后一笔会留下挂起会话使批次任务悬挂）。批次存活位
    /// 是生命周期闸非载体相位——批次收尾竞态窗（计时已越过取消检查）
    /// 由它拦截，不误清收尾后的成功/错误动画。方向守卫与 8 秒判定同
    /// 构：安全网取消批次会话（本义），载体清位与 hide 仅落发送方向，
    /// 接收进度呈现不被藏掉、接收的 isPerformingDrop 不被误清。
    private func startSafetyTimer(scope: UUID) {
        let nanoseconds = Self.nanoseconds(from: safetyInterval)
        safetyTimer = Task { [weak self, scope] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.safetyTimeoutExpired(scope: scope)
        }
    }

    @MainActor
    private func safetyTimeoutExpired(scope: UUID) {
        guard isBatchRunning else { return }
        logTransfer("🚨 App: Transfer timeout (120s), closing.")
        let host = self.host
        Task {
            await host?.cancelOutboundBatchTransfers(scope: scope)
        }
        if let surface, surface.transferDirection == .sending {
            host?.outboundBatchForegrounded()
            surface.isPerformingDrop = false
            surface.hide()
            host?.refreshOutboundBatchMenu()
        }
    }

    /// 终态自隐：错误钉扎守卫（errorPinned 时 isShowingError 仍真才
    /// hide——后续新错误窗替换时不误隐）；成功与取消窗直接自隐。
    private func scheduleDismiss(after interval: TimeInterval, errorPinned: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { [weak self] in
            guard let self, let surface = self.surface else { return }
            if errorPinned, !surface.isShowingError { return }
            surface.hide()
        }
    }

    // 起批时的状态行文案输入（接受回调消费）。
    private var acceptedTargetCount = 1
    private var acceptedSingleTargetDisplayName: String?

    /// 载体锚点呈现：宿主接线面提供状态栏锚点，宿主缺位时不呈现
    /// （正常链路宿主恒接线）。
    private func presentSurface() {
        guard let surface, let anchor = host?.outboundBatchAnchor else { return }
        surface.show(under: anchor)
    }

    private static func nanoseconds(from interval: TimeInterval) -> UInt64 {
        UInt64(max(interval, 0) * 1_000_000_000)
    }
}

// MARK: - 载体 conformance

/// DropZoneWindow 满足批次进度呈现载体协议：协议成员与其公共 API 同名
/// 同签零适配。现役载体为 TransferHUDWindow；dropZone 收缩为拖放预览载
/// 体后保留本 conformance 供换附。
extension DropZoneWindow: FloatingBatchProgressSurface {}
