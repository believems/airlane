import Foundation

/// 出站会话并发上限（K=3）：对齐单会话内 3 并发 upload 的既有常量，
/// 不做配置面。FileSender 与多目标编排器共用同一队列实例时，K 为全局约束。
public let outboundSessionLimit: Int = 3

/// 队列执行单元凭据：提交时由 `OutboundTransferQueue` 签发，供调用方
/// 注册 inFlight 取消句柄与发起分档取消。
public struct OutboundQueueTicket: Hashable, Sendable {
    public let id: UUID

    public init(id: UUID = UUID()) {
        self.id = id
    }
}

/// 分档取消结果：排队项本地移除（远端会话不存在，不发远端 cancel）；
/// 执行中项尽力转发给已注册的取消句柄；未知或已结束的凭据无从取消。
public enum OutboundCancelOutcome: Equatable, Sendable {
    case removedFromQueue
    case forwardedCancel
    case unknown

    /// 排队取消判据：`removedFromQueue` 为 true（本地移除、无远端会话），
    /// forwardedCancel/unknown 为 false——排队取消文案/通知的判据来源
    /// （取消发起时快照与队列出队存在窄竞态，判据单源于本分档结果）。
    public var isQueuedCancellation: Bool {
        self == .removedFromQueue
    }
}

/// 出站传输会话队列调度器。执行单元粒度为一次完整出站会话（多选 N 组
/// 即 N 个执行单元，组内候选 fallback 发生在单元内部）；`sessionLimit`
/// 席位满后新提交入队（FIFO），任一单元结束（work 返回或内部失败）即
/// 出队下一个——失败隔离：单元自身的错误不阻塞队列推进。
public actor OutboundTransferQueue {
    public init(sessionLimit: Int = outboundSessionLimit) {
        precondition(sessionLimit > 0, "sessionLimit must be positive")
        self.sessionLimit = sessionLimit
    }

    /// 提交一个执行单元：有空位立即启动，否则入队等待。work 的错误在
    /// 单元内部消化，不传播到队列。
    @discardableResult
    public func submit(_ work: @escaping @Sendable () async -> Void) async -> OutboundQueueTicket {
        let ticket = OutboundQueueTicket(id: UUID())
        if inFlightTickets.count < sessionLimit {
            launch(ticket: ticket, work: work)
        } else {
            queuedUnits.append(PendingUnit(ticket: ticket, work: work))
        }
        return ticket
    }

    /// 为 inFlight 单元注册取消句柄（排队或已结束的凭据注册被忽略）。
    /// 调用方（FileSender 会话）在单元内部注册，指向本地中断与远端
    /// `POST /cancel` 的既有取消路径。
    public func registerCancelHandler(_ ticket: OutboundQueueTicket, _ handler: @escaping @Sendable () async -> Void) async {
        guard inFlightTickets.contains(ticket) else { return }
        cancelHandlers[ticket] = handler
    }

    /// 分档取消：queued → 从队列移除（不调 work、不调句柄）；inFlight →
    /// 尽力转发给已注册的取消句柄（未注册句柄同样报 forwardedCancel，
    /// 队列不代为终结单元）；未知/已结束 → `.unknown`。
    public func cancel(_ ticket: OutboundQueueTicket) async -> OutboundCancelOutcome {
        if let index = queuedUnits.firstIndex(where: { $0.ticket == ticket }) {
            queuedUnits.remove(at: index)
            return .removedFromQueue
        }
        guard inFlightTickets.contains(ticket) else { return .unknown }
        guard let handler = cancelHandlers.removeValue(forKey: ticket) else {
            return .forwardedCancel
        }
        Task { await handler() }
        return .forwardedCancel
    }

    // MARK: - Internals

    private struct PendingUnit {
        let ticket: OutboundQueueTicket
        let work: @Sendable () async -> Void
    }

    private let sessionLimit: Int
    private var queuedUnits: [PendingUnit] = []
    private var inFlightTickets: Set<OutboundQueueTicket> = []
    private var cancelHandlers: [OutboundQueueTicket: @Sendable () async -> Void] = [:]

    private func launch(ticket: OutboundQueueTicket, work: @escaping @Sendable () async -> Void) {
        inFlightTickets.insert(ticket)
        Task { [weak self] in
            await work()
            await self?.finish(ticket: ticket)
        }
    }

    private func finish(ticket: OutboundQueueTicket) {
        inFlightTickets.remove(ticket)
        cancelHandlers.removeValue(forKey: ticket)
        while inFlightTickets.count < sessionLimit, let next = queuedUnits.first {
            queuedUnits.removeFirst()
            launch(ticket: next.ticket, work: next.work)
        }
    }
}
