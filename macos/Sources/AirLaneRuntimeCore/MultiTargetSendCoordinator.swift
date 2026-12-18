import Foundation

/// 多选批次里的单个目标：设备组键与展示名。
public struct SendBatchTarget: Sendable, Hashable {
    public let key: String
    public let displayName: String

    public init(key: String, displayName: String) {
        self.key = key
        self.displayName = displayName
    }
}

/// 批次三态汇总（对齐 Windows `BroadcastOutcomeKind` 先例）。
public enum SendBatchOutcomeKind: String, Sendable {
    case allSucceeded
    case partiallySucceeded
    case allFailed
}

/// 单个失败目标的归类：组键、展示名与从 Error 提取的失败码字符串。
public struct SendBatchFailure: Sendable, Equatable {
    public let key: String
    public let displayName: String
    public let failureCode: String

    public init(key: String, displayName: String, failureCode: String) {
        self.key = key
        self.displayName = displayName
        self.failureCode = failureCode
    }
}

public struct SendBatchSummary: Sendable, Equatable {
    public let kind: SendBatchOutcomeKind
    public let succeededCount: Int
    public let totalCount: Int
    public let failedTargets: [SendBatchFailure]

    public init(kind: SendBatchOutcomeKind, succeededCount: Int, totalCount: Int, failedTargets: [SendBatchFailure]) {
        self.kind = kind
        self.succeededCount = succeededCount
        self.totalCount = totalCount
        self.failedTargets = failedTargets
    }
}

/// 批次结果：三态汇总 + executor 正常返回的会话 ID 集合（失败即终态，
/// 其会话 ID 不参与进行中聚合）。
public struct SendBatchResult: Sendable {
    public let summary: SendBatchSummary
    public let launchedSessionIDs: [UUID]

    public init(summary: SendBatchSummary, launchedSessionIDs: [UUID]) {
        self.summary = summary
        self.launchedSessionIDs = launchedSessionIDs
    }
}

/// 多目标发送编排器：每 target 一个 `OutboundTransferQueue` 执行单元，
/// 单 target 抛错不阻断其余（失败隔离，捕获进 failedTargets）。并发完全
/// 由注入的队列实例约束（K 全局约束）——本类自身的 TaskGroup 只并发
/// 「提交与结果汇聚」，不自带并发上限，避免与队列形成双重并发语义。
public final class MultiTargetSendCoordinator: Sendable {
    private let queue: OutboundTransferQueue
    private let failureCodeResolver: @Sendable (Error) -> String

    public init(queue: OutboundTransferQueue, failureCodeResolver: @escaping @Sendable (Error) -> String) {
        self.queue = queue
        self.failureCodeResolver = failureCodeResolver
    }

    @discardableResult
    public func sendToTargets(
        _ targets: [SendBatchTarget],
        executor: @escaping @Sendable (SendBatchTarget) async throws -> UUID
    ) async -> SendBatchResult {
        var launchedSessionIDs: [UUID] = []
        var failures: [SendBatchFailure] = []
        let totalCount = targets.count

        await withTaskGroup(of: TargetOutcome.self) { group in
            for target in targets {
                group.addTask {
                    await self.dispatch(target: target, executor: executor)
                }
            }
            for await outcome in group {
                switch outcome {
                case let .launched(sessionID):
                    launchedSessionIDs.append(sessionID)
                case let .failed(failure):
                    failures.append(failure)
                }
            }
        }

        let succeededCount = totalCount - failures.count
        let kind: SendBatchOutcomeKind
        if failures.isEmpty {
            // 零目标批次是退化的全成功：无失败目标即无可报事项。
            kind = .allSucceeded
        } else if succeededCount == 0 {
            kind = .allFailed
        } else {
            kind = .partiallySucceeded
        }
        let summary = SendBatchSummary(
            kind: kind,
            succeededCount: succeededCount,
            totalCount: totalCount,
            failedTargets: failures
        )
        return SendBatchResult(summary: summary, launchedSessionIDs: launchedSessionIDs)
    }

    // MARK: - Internals

    private enum TargetOutcome: Sendable {
        case launched(UUID)
        case failed(SendBatchFailure)
    }

    /// 单 target 派发：executor 跑在队列执行单元内，executor 抛错在
    /// 单元内捕获归类（失败隔离，不影响队列推进与其余 target）。
    private func dispatch(
        target: SendBatchTarget,
        executor: @escaping @Sendable (SendBatchTarget) async throws -> UUID
    ) async -> TargetOutcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<TargetOutcome, Never>) in
            Task {
                await queue.submit {
                    let outcome: TargetOutcome
                    do {
                        outcome = .launched(try await executor(target))
                    } catch {
                        outcome = .failed(
                            SendBatchFailure(
                                key: target.key,
                                displayName: target.displayName,
                                failureCode: self.failureCodeResolver(error)
                            )
                        )
                    }
                    continuation.resume(returning: outcome)
                }
            }
        }
    }
}
