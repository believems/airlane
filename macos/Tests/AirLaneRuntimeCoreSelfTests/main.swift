import AirLaneRuntimeCore
import CryptoKit
import Foundation
import Network
import Security

enum TestFailure: Error, CustomStringConvertible {
    case assertion(String)

    var description: String {
        switch self {
        case .assertion(let message): message
        }
    }
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw TestFailure.assertion(message) }
}

func sampleFile(id: String = "file-1", size: Int64 = 100) -> TransferFileRecord {
    TransferFileRecord(id: id, name: "sample.bin", mimeType: "application/octet-stream", size: size)
}

/// Polls a condition with a bounded timeout so concurrency tests can await
/// deterministic arrival counts without risking a deadlock on failure.
func waitUntil(
    _ message: String,
    timeout: TimeInterval = 5,
    condition: @Sendable () -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        guard Date() < deadline else {
            throw TestFailure.assertion(message)
        }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

@main
struct AirLaneRuntimeCoreSelfTests {
    static func main() async throws {
        try await testIndependentCancellation()
        try await testMonotonicProgress()
        try await testStateValidation()
        try await testOrderedEvents()
        try await testDirectionalRetention()
        try await testConfigurationRoundTripAndRecovery()
        try await testPinSecretStoreSemantics()
        try await testReceiverPinGateSemantics()
        try await testReceiverPinMigration()
        try await testKeychainPinSecretStoreRoundTrip()
        try await testPeerPinStoreSemantics()
        try await testKeychainPeerPinStoreRoundTrip()
        try await testHistoryPersistenceAndPruning()
        try await testTransferArtifactLifecycle()
        try await testCompletionMetadataAndDeclineFailure()
        try await testOutboundClientIdentityFingerprintMatchesCertificate()
        try await testClientIdentityPresentedToCertificateRequiringServer()
        try await testClientIdentityHeldBackWhenServerDoesNotRequireCertificate()
        try testPeerRefusalClassification()
        try testFailureReasonPresentation()
        try testCapabilityContract()
        try testReceivePolicyMenuStatusPresentation()
        try testClipboardImagePayloadRules()
        try testClipboardTextRequestForms()
        try await testOutboundTransferQueueScheduling()
        try testOutboundCancelOutcomeIsQueuedCancellation()
        try await testMultiTargetSendCoordinatorOutcomes()
        try testDeviceSelectionMigration()
        try testTransferBatchProgressAggregation()
        print("AirLaneRuntimeCoreSelfTests passed")
    }

    private static func testOutboundTransferQueueScheduling() async throws {
        try expect(outboundSessionLimit == 3, "the outbound session limit must be 3")

        let queue = OutboundTransferQueue()
        let counter = ConcurrencyCounter()
        let startedFlags = (0..<6).map { _ in Gate() }
        let releaseGates = (0..<6).map { _ in Gate() }
        let finishedFlags = (0..<6).map { _ in Gate() }

        func makeWork(_ index: Int) -> @Sendable () async -> Void {
            { counter.enter()
              startedFlags[index].open()
              await releaseGates[index].wait()
              counter.exit()
              finishedFlags[index].open() }
        }

        var tickets: [OutboundQueueTicket] = []
        for index in 0..<6 {
            let ticket = await queue.submit(makeWork(index))
            tickets.append(ticket)
        }

        // K=3：前三个提交立即启动并挂起在各自的 release 门上；
        // 第 4-6 个提交处于 queued（fake 未被调）。
        await startedFlags[0].wait()
        await startedFlags[1].wait()
        await startedFlags[2].wait()
        try expect(counter.currentValue == 3, "three units must start immediately at the K limit")
        try expect(!startedFlags[3].isOpened, "the fourth unit must stay queued before a slot frees up")
        try expect(!startedFlags[4].isOpened, "the fifth unit must stay queued before a slot frees up")
        try expect(!startedFlags[5].isOpened, "the sixth unit must stay queued before a slot frees up")

        // 取消 queued 项：removedFromQueue，该项 work 永不被调（远端会话
        // 不存在，协议语义不发远端 cancel、不调取消句柄）。
        let handlerGate = Gate()
        let removed = await queue.cancel(tickets[4])
        try expect(removed == .removedFromQueue, "cancelling a queued unit must report removedFromQueue")
        try expect(!handlerGate.isOpened, "removing a queued unit must not invoke any cancel handler")

        // 一个单元结束后下一个出队（FIFO：单元 3 先于单元 5）。
        releaseGates[0].open()
        await startedFlags[3].wait()
        try expect(counter.currentValue == 3, "the dequeued unit must refill the slot immediately")
        try expect(!startedFlags[5].isOpened, "the later queued unit must not jump the FIFO order")

        // 取消 inFlight 项：forwardedCancel，注册的取消句柄被调。
        await queue.registerCancelHandler(tickets[3]) { handlerGate.open() }
        let forwarded = await queue.cancel(tickets[3])
        try expect(forwarded == .forwardedCancel, "cancelling an in-flight unit must report forwardedCancel")
        await handlerGate.wait()

        // 后续单元照常出队：释放被取消的 inFlight 席位后单元 5 启动。
        releaseGates[3].open()
        await startedFlags[5].wait()
        try expect(!startedFlags[4].isOpened, "the cancelled queued unit must never start")

        // 收尾：全部启动过的单元退出，并发峰值断言贯穿全程。
        releaseGates[1].open()
        releaseGates[2].open()
        releaseGates[5].open()
        await finishedFlags[1].wait()
        await finishedFlags[2].wait()
        await finishedFlags[3].wait()
        await finishedFlags[5].wait()
        try expect(counter.currentValue == 0, "all started units must have exited")
        try expect(counter.peakValue == 3, "peak concurrency must stay at the K limit of 3")
        try expect(!startedFlags[4].isOpened, "the cancelled queued unit's work must never run")

        // 未知凭据与已结束凭据：unknown。
        let unknownFresh = await queue.cancel(OutboundQueueTicket(id: UUID()))
        try expect(unknownFresh == .unknown, "an unsubmitted ticket must report unknown")
        let unknownFinished = await queue.cancel(tickets[0])
        try expect(unknownFinished == .unknown, "a finished ticket must report unknown")
    }

    private static func testOutboundCancelOutcomeIsQueuedCancellation() throws {
        // 三分档判据：removedFromQueue 为 true（本地移除、无远端会话）；
        // forwardedCancel / unknown 为 false——unknown 含 FileSender 取消
        // guard 失败路径（activeTransfers 无该 id）的语义对位：未知/已结
        // 束的凭据无从取消。
        try expect(
            OutboundCancelOutcome.removedFromQueue.isQueuedCancellation,
            "a queue removal must be the queued-cancellation case"
        )
        try expect(
            !OutboundCancelOutcome.forwardedCancel.isQueuedCancellation,
            "a forwarded cancel is not the queued-cancellation case"
        )
        try expect(
            !OutboundCancelOutcome.unknown.isQueuedCancellation,
            "an unknown outcome — including the no-active-transfer guard path — is not the queued-cancellation case"
        )
    }

    private static func testMultiTargetSendCoordinatorOutcomes() async throws {
        struct StubSendError: Error {}
        let injectedFailureCode = "injected_failure_code"
        let resolver: @Sendable (Error) -> String = { _ in injectedFailureCode }

        // 并发约束 + 部分成功：coordinator 与队列实例共用（K=3），提交
        // 5 个 target（其中 1 个抛错），fake executor 挂在同一广播门上。
        let queue = OutboundTransferQueue()
        let coordinator = MultiTargetSendCoordinator(queue: queue, failureCodeResolver: resolver)
        let counter = ConcurrencyCounter()
        let broadcastGate = Gate()
        let partialTargets = (0..<5).map { SendBatchTarget(key: "target-\($0)", displayName: "Target \($0)") }
        var successIDValues: [String: UUID] = [:]
        for index in 0..<5 where index != 3 {
            successIDValues["target-\(index)"] = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))
        }
        let successIDs = successIDValues

        let partialExecutor: @Sendable (SendBatchTarget) async throws -> UUID = { target in
            counter.enter()
            await broadcastGate.wait()
            counter.exit()
            if target.key == "target-3" { throw StubSendError() }
            guard let sessionID = successIDs[target.key] else { throw StubSendError() }
            return sessionID
        }

        let sendTask = Task { await coordinator.sendToTargets(partialTargets, executor: partialExecutor) }
        try await waitUntil(
            "three executors must run concurrently at the shared queue's K limit",
            condition: { counter.enterCount == 3 }
        )
        try expect(counter.currentValue == 3, "exactly K executors must be in flight before a slot frees up")
        try expect(counter.enterCount == 3, "the fourth and fifth targets must stay queued at the K limit")
        broadcastGate.open()
        let partialResult = await sendTask.value

        try expect(partialResult.summary.kind == .partiallySucceeded, "one failure among five targets must be partiallySucceeded")
        try expect(partialResult.summary.succeededCount == 4, "four targets must be counted as succeeded")
        try expect(partialResult.summary.totalCount == 5, "the summary must count every submitted target")
        try expect(partialResult.summary.failedTargets.count == 1, "only the failing target must be reported")
        try expect(partialResult.summary.failedTargets.first?.key == "target-3", "the failed target must carry its group key")
        try expect(partialResult.summary.failedTargets.first?.displayName == "Target 3", "the failed target must carry its display name")
        try expect(partialResult.summary.failedTargets.first?.failureCode == injectedFailureCode, "the failure code must come from the injected resolver")
        try expect(
            Set(partialResult.launchedSessionIDs) == Set(successIDs.values),
            "launchedSessionIDs must equal the session IDs returned by the successful targets"
        )
        try expect(counter.currentValue == 0, "every executor must have exited after the batch resolves")
        try expect(counter.peakValue == 3, "the multi-target batch must actually reach the shared queue's K limit")
        try expect(counter.peakValue <= outboundSessionLimit, "multi-target concurrency must stay bounded by the shared queue's K limit")

        // 全成功：同队列新批次，两个 target 无失败。
        let allSucceededTargets = [
            SendBatchTarget(key: "ok-1", displayName: "OK 1"),
            SendBatchTarget(key: "ok-2", displayName: "OK 2"),
        ]
        let allSucceededID = UUID()
        let allSucceededExecutor: @Sendable (SendBatchTarget) async throws -> UUID = { target in
            target.key == "ok-1" ? allSucceededID : UUID()
        }
        let allSucceededResult = await MultiTargetSendCoordinator(queue: queue, failureCodeResolver: resolver)
            .sendToTargets(allSucceededTargets, executor: allSucceededExecutor)
        try expect(allSucceededResult.summary.kind == .allSucceeded, "no failures must be allSucceeded")
        try expect(allSucceededResult.summary.succeededCount == 2, "both targets must succeed")
        try expect(allSucceededResult.summary.failedTargets.isEmpty, "no target may be reported failed")
        try expect(allSucceededResult.launchedSessionIDs.count == 2, "both session IDs must be launched")

        // 全失败：两个 target 都抛错。
        let allFailedTargets = [
            SendBatchTarget(key: "fail-1", displayName: "Fail 1"),
            SendBatchTarget(key: "fail-2", displayName: "Fail 2"),
        ]
        let allFailedExecutor: @Sendable (SendBatchTarget) async throws -> UUID = { _ in
            throw StubSendError()
        }
        let allFailedResult = await MultiTargetSendCoordinator(queue: queue, failureCodeResolver: resolver)
            .sendToTargets(allFailedTargets, executor: allFailedExecutor)
        try expect(allFailedResult.summary.kind == .allFailed, "every target failing must be allFailed")
        try expect(allFailedResult.summary.succeededCount == 0, "no target may be counted as succeeded")
        try expect(allFailedResult.summary.failedTargets.map(\.key).sorted() == ["fail-1", "fail-2"], "every failed target must be reported")
        try expect(allFailedResult.summary.failedTargets.allSatisfy { $0.failureCode == injectedFailureCode }, "every failure must carry the injected code")
        try expect(allFailedResult.launchedSessionIDs.isEmpty, "failed targets must contribute no launched session ID")
    }

    private static func testDeviceSelectionMigration() throws {
        // 迁移矩阵五分支：v3 数组是事实源（非空原样返回，"broadcast"
        // 是合法成员不特判）；v3 缺失或为空时回退旧 v2 单选键包单元素
        // 集合（含 "broadcast" 原样入集合）；两者皆无则空数组。
        try expect(
            DeviceSelectionMigration.migratedKeys(v3Value: ["a|b|c", "d|e|f"], legacyValue: "g|h|i") == ["a|b|c", "d|e|f"],
            "a non-empty v3 array must be returned verbatim"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v3Value: ["broadcast"], legacyValue: "a|b|c") == ["broadcast"],
            "a v3 array containing broadcast must be returned verbatim"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v3Value: nil, legacyValue: "abc") == ["abc"],
            "a missing v3 key must wrap the legacy v2 value as a single-element set"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v3Value: nil, legacyValue: "broadcast") == ["broadcast"],
            "the legacy broadcast value must enter the set as a legal member"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v3Value: nil, legacyValue: nil) == [],
            "no v3 and no legacy value must migrate to an empty array"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v3Value: [], legacyValue: "abc") == ["abc"],
            "an empty v3 array must fall back to the legacy v2 value"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v3Value: [], legacyValue: nil) == [],
            "an empty v3 array with no legacy value must migrate to an empty array"
        )
    }

    private static func testTransferBatchProgressAggregation() throws {
        func batchRecord(
            size: Int64,
            transferred: Int64,
            status: TransferStatus = .transferring
        ) -> TransferRecord {
            TransferRecord(
                direction: .outgoing,
                source: .dropZone,
                peer: PeerIdentity(id: "peer", alias: "peer"),
                files: [
                    TransferFileRecord(
                        id: "file",
                        name: "drop.bin",
                        mimeType: "application/octet-stream",
                        size: size,
                        transferredBytes: transferred
                    )
                ],
                status: status
            )
        }

        // 多 record 求和：活跃会话的已传/总字节逐条累加。
        let summed = TransferBatchProgress.aggregate(records: [
            batchRecord(size: 100, transferred: 40),
            batchRecord(size: 50, transferred: 25),
        ])
        try expect(summed?.transferredBytes == 65, "the aggregate must sum transferred bytes across active records")
        try expect(summed?.totalBytes == 150, "the aggregate must sum total bytes across active records")

        // 终态过滤：终态 record 不参与聚合分子分母。
        let filtered = TransferBatchProgress.aggregate(records: [
            batchRecord(size: 100, transferred: 40),
            batchRecord(size: 50, transferred: 50, status: .completed),
            batchRecord(size: 30, transferred: 10, status: .cancelled),
        ])
        try expect(filtered?.totalBytes == 100, "terminal records must not count toward the batch total")
        try expect(filtered?.transferredBytes == 40, "terminal records must not count toward the batch transferred sum")

        // 任一活跃 record totalBytes <= 0 → nil（聚合分母无效，降级信号）。
        try expect(
            TransferBatchProgress.aggregate(records: [
                batchRecord(size: 100, transferred: 40),
                batchRecord(size: 0, transferred: 0),
            ]) == nil,
            "an active record with no known total must signal degradation"
        )

        // 空集合 → nil（无可聚合会话）。
        try expect(
            TransferBatchProgress.aggregate(records: []) == nil,
            "an empty batch must aggregate to nil"
        )

        // 全终态集合 → nil（活跃会话数为 0）。
        try expect(
            TransferBatchProgress.aggregate(records: [
                batchRecord(size: 100, transferred: 100, status: .completed),
            ]) == nil,
            "a fully terminal batch has nothing active to aggregate"
        )

        // transferredBytes 截断：单记录已传超出总量的部分按上限截断（沿用
        // TransferDomain 计算属性口径——文件级 min 截断后聚合不再越界）。
        let capped = TransferBatchProgress.aggregate(records: [
            batchRecord(size: 100, transferred: 150),
        ])
        try expect(capped?.transferredBytes == 100, "transferred bytes must cap at the record total")
        try expect(capped?.totalBytes == 100, "the cap must not inflate the total")
    }

    private static func testClipboardImagePayloadRules() throws {
        try expect(
            ClipboardPayloadRules.clipboardImageByteLimit == 67_108_864,
            "clipboard image byte limit must be 64MB (67,108,864)"
        )

        // 命中矩阵：新约定 clipboard.png、Windows 手动 clipboard-image.*、
        // macOS 既有 Mac_Clipboard_<epoch>.png、官方兼容 clipboard_<日期>_
        // <时间>.<ext>（宽化前缀判定，I4 裁定）；大小写不敏感；MIME 兼容
        // image/png、image/jpeg、image/gif、image/bmp 四类（含分号参数形态）；
        // 边界值含上限本身。
        let hits: [(String, String, Int64)] = [
            ("clipboard.png", "image/png", 100),
            ("clipboard.png", "image/jpeg", 100),
            ("clipboard.png", "image/gif", 100),
            ("clipboard.png", "image/bmp", 100),
            ("clipboard-image.png", "image/png", 100),
            ("clipboard-image.jpg", "image/png", 100),
            ("clipboard-image.bmp", "image/png", 100),
            ("clipboard-image.gif", "image/png", 100),
            ("Mac_Clipboard_1699999999.png", "image/png", 100),
            ("Mac_Clipboard_1699999999999.png", "image/png", 100),
            ("Mac_Clipboard_1.png", "image/png", 100),
            ("clipboard_2026-12-10_14-30.png", "image/png", 100),
            ("clipboard_2026-12-10_14-30.jpeg", "image/jpeg", 100),
            ("clipboard_photo.gif", "image/gif", 100),
            ("Clipboard_2026-12-10_14-30.PNG", "Image/PNG", 100),
            ("clipboard_2026-12-10_14-30.jpg", "image/bmp; charset=binary", 100),
            ("CLIPBOARD.PNG", "image/png", 100),
            ("Clipboard-Image.JPG", "Image/PNG", 100),
            ("clipboard.png", "image/png; charset=binary", 100),
            ("clipboard.png", "image/png", ClipboardPayloadRules.clipboardImageByteLimit),
        ]
        for (fileName, mimeType, byteSize) in hits {
            try expect(
                ClipboardPayloadRules.isClipboardImagePayload(fileName: fileName, mimeType: mimeType, byteSize: byteSize),
                "\(fileName) + \(mimeType) (\(byteSize) bytes) must be recognized as a clipboard image payload"
            )
        }

        // 不命中矩阵：普通文件名、非四类 MIME、文本负载、旧形态变体
        // （中段非数字/为空/非 png 后缀）、clipboard-image 的 jpeg 扩展
        // 不在字面四扩展集、官方前缀形态的非图片扩展、零字节与越上限。
        let misses: [(String, String, Int64)] = [
            ("photo.png", "image/png", 100),
            ("clipboard.png", "application/octet-stream", 100),
            ("clipboard.png", "image/tiff", 100),
            ("notes.txt", "text/plain", 100),
            ("clipboard.txt", "text/plain", 100),
            ("clipboard_note.txt", "text/plain", 100),
            ("clipboard-data.png", "image/png", 100),
            ("mac_clipboard_abc.png", "image/png", 100),
            ("mac_clipboard_.png", "image/png", 100),
            ("mac_clipboard_123.txt", "image/png", 100),
            ("clipboard-image.jpeg", "image/png", 100),
            ("clipboard-image.pn", "image/png", 100),
            ("clipboard_2026-12-10_14-30.txt", "text/plain", 100),
            ("xclipboard.png", "image/png", 100),
            ("clipboard.png", "image/png", 0),
            ("clipboard.png", "image/png", ClipboardPayloadRules.clipboardImageByteLimit + 1),
        ]
        for (fileName, mimeType, byteSize) in misses {
            try expect(
                !ClipboardPayloadRules.isClipboardImagePayload(fileName: fileName, mimeType: mimeType, byteSize: byteSize),
                "\(fileName) + \(mimeType) (\(byteSize) bytes) must NOT be recognized as a clipboard image payload"
            )
        }
    }

    private static func testClipboardTextRequestForms() throws {
        // 命中矩阵：会话单文件约束（fileCount == 1）+ 剪贴板文本请求
        // 文件形态——clipboard.txt 主形态、10–13 位纯数字名 .txt（官方
        // LocalSend 形态，边界两档 10/13 与区间中档 11）；文件名判定
        // 大小写不敏感；lastPathComponent 取纯文件名。
        let hits: [(Int, [String])] = [
            (1, ["clipboard.txt"]),
            (1, ["1234567890.txt"]),
            (1, ["12345678901.txt"]),
            (1, ["1234567890123.txt"]),
            (1, ["CLIPBOARD.TXT"]),
            (1, ["Clipboard.txt"]),
            (1, ["1234567890.TXT"]),
            (1, ["/tmp/1234567890.txt"]),
        ]
        for (fileCount, fileNames) in hits {
            try expect(
                ClipboardPayloadRules.isClipboardTextRequest(fileCount: fileCount, fileNames: fileNames),
                "(\(fileCount)) \(fileNames) must be recognized as a clipboard text request"
            )
        }

        // 不命中矩阵：多文件会话（fileCount == 2，夹带 clipboard.txt 也不
        // 命中）、空会话（fileCount == 0）、声明单文件但文件名空、图片
        // 形态（clipboard.png/clipboard.jpg/数字名 png）、普通 .txt、
        // 9 位 stem（低于下界）、14 位超长 stem（高于上界）、stem 含
        // 非数字、非 .txt 后缀、无后缀。
        let misses: [(Int, [String])] = [
            (2, ["clipboard.txt", "notes.txt"]),
            (0, []),
            (1, []),
            (1, ["clipboard.png"]),
            (1, ["clipboard.jpg"]),
            (1, ["1234567890.png"]),
            (1, ["notes.txt"]),
            (1, ["123456789.txt"]),
            (1, ["12345678901234.txt"]),
            (1, ["1234567890a.txt"]),
            (1, ["1234567890123.tx"]),
            (1, ["clipboardtxt"]),
        ]
        for (fileCount, fileNames) in misses {
            try expect(
                !ClipboardPayloadRules.isClipboardTextRequest(fileCount: fileCount, fileNames: fileNames),
                "(\(fileCount)) \(fileNames) must NOT be recognized as a clipboard text request"
            )
        }
    }

    private static func testReceivePolicyMenuStatusPresentation() throws {
        let expected: [(ReceivePolicy, String, ReceiveStatusTint)] = [
            (.fullAccess, "Auto accept", .green),
            (.ask, "Ask first", .amber),
            (.trustedOnly, "Trusted only", .accent),
            (.off, "Receiving off", .red),
        ]
        for (policy, textKey, tint) in expected {
            try expect(
                policy.menuStatusTextKey == textKey,
                "\(policy) menu status text must be \(textKey), got \(policy.menuStatusTextKey)"
            )
            try expect(
                policy.menuStatusTint == tint,
                "\(policy) menu status tint must be \(tint), got \(policy.menuStatusTint)"
            )
        }
        // The capsule states the receive policy as a sentence of its own; it
        // must never collapse back onto the settings segment titles, which
        // read as option names rather than states.
        let segmentTitles: Set<String> = ["Full Access", "Trusted Only", "Off", "Ask"]
        for (policy, textKey, _) in expected {
            try expect(
                !segmentTitles.contains(textKey),
                "the \(policy) capsule text must stay distinct from the settings segment titles"
            )
        }
    }

    private static func testIndependentCancellation() async throws {
        let coordinator = TransferCoordinator()
        let peer = PeerIdentity(id: "peer", alias: "Phone")
        let first = await coordinator.register(direction: .outgoing, source: .dropZone, peer: peer, files: [sampleFile(id: "a")])
        let second = await coordinator.register(direction: .outgoing, source: .clipboard, peer: peer, files: [sampleFile(id: "b")])
        let firstToken = try await coordinator.cancellationToken(for: first.id)
        let secondToken = try await coordinator.cancellationToken(for: second.id)

        _ = try await coordinator.requestCancellation(id: first.id)
        try expect(firstToken.isCancellationRequested, "first transfer should be cancelled")
        try expect(!secondToken.isCancellationRequested, "cancelling one transfer must not cancel another")
    }

    private static func testMonotonicProgress() async throws {
        let coordinator = TransferCoordinator()
        let transfer = await coordinator.register(
            direction: .outgoing,
            source: .filePicker,
            peer: PeerIdentity(id: "peer", alias: "Phone"),
            files: [sampleFile(size: 100)]
        )
        _ = try await coordinator.updateFileProgress(transferID: transfer.id, fileID: "file-1", transferredBytes: 70)
        let regressed = try await coordinator.updateFileProgress(transferID: transfer.id, fileID: "file-1", transferredBytes: 20)
        try expect(regressed.transferredBytes == 70, "progress must never move backwards")
        let bounded = try await coordinator.updateFileProgress(transferID: transfer.id, fileID: "file-1", transferredBytes: 500)
        try expect(bounded.transferredBytes == 100, "progress must not exceed file size")
    }

    private static func testStateValidation() async throws {
        let coordinator = TransferCoordinator()
        let transfer = await coordinator.register(
            direction: .incoming,
            source: .remotePeer,
            peer: PeerIdentity(id: "peer", alias: "Mac"),
            files: [sampleFile()],
            status: .awaitingAcceptance
        )
        do {
            _ = try await coordinator.transition(id: transfer.id, to: .completed)
            throw TestFailure.assertion("awaiting acceptance must not jump to completed")
        } catch let error as TransferCoordinatorError {
            try expect(error == .invalidTransition(from: .awaitingAcceptance, to: .completed), "unexpected transition error")
        }
    }

    private static func testOrderedEvents() async throws {
        let hub = RuntimeEventHub()
        let stream = await hub.stream()
        let collector = Task { () -> [RuntimeEvent] in
            var events: [RuntimeEvent] = []
            for await event in stream {
                events.append(event)
                if events.count == 2 { break }
            }
            return events
        }
        await Task.yield()
        await hub.publish(kind: .runtimeHealthChanged)
        await hub.publish(kind: .peersChanged)
        let events = await collector.value
        try expect(events.map(\.sequence) == [1, 2], "runtime events must be ordered")
    }

    private static func testDirectionalRetention() async throws {
        let coordinator = TransferCoordinator(recentLimitPerDirection: 2)
        let peer = PeerIdentity(id: "peer", alias: "Phone")
        for index in 0..<3 {
            let transfer = await coordinator.register(
                direction: .outgoing,
                source: .filePicker,
                peer: peer,
                files: [sampleFile(id: "out-\(index)")],
                startedAt: Date(timeIntervalSince1970: TimeInterval(index))
            )
            _ = try await coordinator.transition(id: transfer.id, to: .preparing)
            _ = try await coordinator.finishCompleted(id: transfer.id)
        }
        let incoming = await coordinator.register(
            direction: .incoming,
            source: .remotePeer,
            peer: peer,
            files: [sampleFile(id: "incoming")],
            status: .awaitingAcceptance
        )
        _ = try await coordinator.finishDeclined(id: incoming.id)

        let records = await coordinator.list()
        try expect(records.filter { $0.direction == .outgoing }.count == 2, "outgoing retention should be bounded")
        try expect(records.filter { $0.direction == .incoming }.count == 1, "incoming retention should be independent")
    }

    private static func testConfigurationRoundTripAndRecovery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("airlane-config-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("runtime-config.json")
        let store = RuntimeConfigurationStore(fileURL: fileURL)
        var configuration = AirLaneRuntimeConfiguration()
        try expect(configuration.downloadDestination == "~/Downloads", "files should default to Downloads")
        try expect(configuration.mediaDestination == "~/Downloads", "media should default to Downloads")
        try expect(configuration.receivePolicy == .fullAccess, "receiving should default to full access")

        var askConfiguration = configuration
        askConfiguration.receivePolicy = .ask
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(askConfiguration).write(to: fileURL)
        let persisted = try await store.load()
        try expect(persisted.configuration.receivePolicy == .ask, "ask policy should persist intact for GUI sessions")
        let persistedData = try Data(contentsOf: fileURL)
        let persistedJSON = try JSONSerialization.jsonObject(with: persistedData) as? [String: Any]
        try expect(persistedJSON?["receivePolicy"] as? String == "ask", "ask policy should stay ask in the stored file")
        try expect(persisted.configuration.headlessAdapted().receivePolicy == .fullAccess, "headless consumers should degrade ask to full access")
        try expect(persistedJSON?["notificationsEnabled"] as? Bool == true, "notification defaults should be persisted")

        try expect(askConfiguration.headlessAdapted().receivePolicy == .fullAccess, "headless adaptation of ask should accept")
        try expect(configuration.headlessAdapted().receivePolicy == .fullAccess, "headless adaptation should preserve non-ask policies")

        // Configurations written before the notifications field existed must
        // load without corrupting the file.
        var preNotificationsJSON = try JSONSerialization.jsonObject(with: persistedData) as? [String: Any]
        preNotificationsJSON?.removeValue(forKey: "notificationsEnabled")
        let preNotificationsData = try JSONSerialization.data(withJSONObject: preNotificationsJSON ?? [:])
        try preNotificationsData.write(to: fileURL)
        let legacyLoaded = try await store.load()
        try expect(legacyLoaded.configuration.notificationsEnabled == true, "legacy configuration should default notifications on")
        try expect(legacyLoaded.configuration.receivePolicy == .ask, "legacy configuration should keep ask")
        try expect(legacyLoaded.warning == nil, "legacy configuration should not be treated as corrupt")

        var notificationConfiguration = legacyLoaded.configuration
        notificationConfiguration.notificationsEnabled = false
        try await store.save(notificationConfiguration)
        let notificationRoundTrip = try await store.load()
        try expect(notificationRoundTrip.configuration.notificationsEnabled == false, "notification preference should round-trip")

        // Configurations written before the PIN fields existed must load with
        // the PIN gate off instead of being treated as corrupt; the PIN secret
        // itself never round-trips through the configuration (the secret store
        // owns trim/round-trip semantics), and a legacy pinCode key is ignored
        // on decode and structurally absent from re-encoded files.
        var prePinJSON = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(notificationConfiguration)) as? [String: Any]
        prePinJSON?.removeValue(forKey: "pinEnabled")
        prePinJSON?.removeValue(forKey: "pinCode")
        try JSONSerialization.data(withJSONObject: prePinJSON ?? [:]).write(to: fileURL)
        let prePinLoaded = try await store.load()
        try expect(prePinLoaded.configuration.pinEnabled == false, "legacy configuration should default the PIN gate off")
        try expect(prePinLoaded.warning == nil, "legacy configuration should not be treated as corrupt")

        var pinConfiguration = prePinLoaded.configuration
        pinConfiguration.pinEnabled = true
        try await store.save(pinConfiguration)
        let pinRoundTrip = try await store.load()
        try expect(pinRoundTrip.configuration.pinEnabled == true, "PIN preference should round-trip")
        let pinRoundTripJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any]
        try expect(pinRoundTripJSON?.keys.contains("pinCode") == false, "the configuration must never encode a pinCode key")

        // The favorite device list follows the same decodeIfPresent contract:
        // legacy files decode empty, and normalization trims, drops empties,
        // deduplicates, and sorts the group keys.
        var preFavoritesJSON = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(pinConfiguration)) as? [String: Any]
        preFavoritesJSON?.removeValue(forKey: "favoriteDevices")
        try JSONSerialization.data(withJSONObject: preFavoritesJSON ?? [:]).write(to: fileURL)
        let preFavoritesLoaded = try await store.load()
        try expect(preFavoritesLoaded.configuration.favoriteDevices.isEmpty, "legacy configuration should default favorites empty")
        try expect(preFavoritesLoaded.warning == nil, "legacy configuration should not be treated as corrupt")

        var favoritesConfiguration = preFavoritesLoaded.configuration
        favoritesConfiguration.favoriteDevices = ["phone|pixel 9|mobile", " phone|pixel 9|mobile ", "", "mac|mba 13|desktop"]
        try await store.save(favoritesConfiguration)
        let favoritesRoundTrip = try await store.load()
        try expect(
            favoritesRoundTrip.configuration.favoriteDevices == ["mac|mba 13|desktop", "phone|pixel 9|mobile"],
            "favorites should trim, drop empties, deduplicate, and sort"
        )

        configuration.preferredTargetID = "peer-1"
        configuration.receivePolicy = .trustedOnly
        configuration.trustedPeerFingerprints = ["AA:BB", "aabb"]
        try await store.save(configuration)
        let loaded = try await store.load()
        try expect(loaded.configuration.preferredTargetID == "peer-1", "configuration should round-trip")
        try expect(loaded.configuration.trustedPeerFingerprints == ["aabb"], "fingerprints should normalize and deduplicate")

        try Data("not-json".utf8).write(to: fileURL)
        let recovered = try await store.load()
        try expect(recovered.warning != nil, "invalid configuration should report recovery")
        try expect(recovered.recoveredFile != nil, "invalid configuration should be preserved")
    }

    // MARK: - PIN secret storage

    private static func testPinSecretStoreSemantics() async throws {
        let store = InMemoryPinSecretStore()
        var loaded = try await store.loadPin()
        try expect(loaded == nil, "the memory store should start unset")
        try await store.savePin(" 4321 ")
        loaded = try await store.loadPin()
        try expect(loaded == "4321", "save should trim and round-trip the trimmed pin")
        try await store.savePin(nil)
        loaded = try await store.loadPin()
        try expect(loaded == nil, "a nil save should delete the entry")
        try await store.savePin("   ")
        loaded = try await store.loadPin()
        try expect(loaded == nil, "a blank save should delete the entry")
        try await store.savePin("first")
        try await store.savePin("second")
        loaded = try await store.loadPin()
        try expect(loaded == "second", "save should overwrite the previous value")

        struct ProbeError: Error {}

        let failing = InMemoryPinSecretStore(pin: "kept")
        await failing.injectLoadFailure(ProbeError())
        do {
            _ = try await failing.loadPin()
            throw TestFailure.assertion("an injected load failure must propagate to the caller")
        } catch is ProbeError {
        }
        await failing.injectLoadFailure(nil)

        await failing.injectSaveFailure(ProbeError())
        do {
            try await failing.savePin("new")
            throw TestFailure.assertion("an injected save failure must propagate to the caller")
        } catch is ProbeError {
        }
        loaded = try await failing.loadPin()
        try expect(loaded == "kept", "a failed save must keep the previous secret")
        let writeCountBeforeFailure = await failing.writeCount
        try expect(writeCountBeforeFailure == 0, "failed writes must not count as store writes")
    }

    private static func testReceiverPinGateSemantics() async throws {
        try expect(
            ReceiverPinGate.shouldAdmit(pinEnabled: false, storedPin: "1234", submittedPin: nil),
            "a disabled gate must admit without consulting the secret"
        )
        try expect(
            ReceiverPinGate.shouldAdmit(pinEnabled: true, storedPin: nil, submittedPin: nil),
            "an enabled gate with an unreadable secret must fail open and admit"
        )
        try expect(
            ReceiverPinGate.shouldAdmit(pinEnabled: true, storedPin: "", submittedPin: nil),
            "an enabled gate with an empty stored pin must stay open (lockout-free semantics)"
        )
        try expect(
            ReceiverPinGate.shouldAdmit(pinEnabled: true, storedPin: "1234", submittedPin: "1234"),
            "a matching pin must be admitted"
        )
        try expect(
            !ReceiverPinGate.shouldAdmit(pinEnabled: true, storedPin: "1234", submittedPin: "0000"),
            "a wrong pin must be rejected"
        )
        try expect(
            !ReceiverPinGate.shouldAdmit(pinEnabled: true, storedPin: "1234", submittedPin: nil),
            "a missing pin must be rejected while a stored pin exists"
        )
    }

    /// 迁移矩阵fixture：独立目录内构造旧版配置档（可选 pinCode 明文）
    /// 与指定数量的 corrupt 备份档。
    private static func makePinMigrationFixture(
        pinCode: String?,
        corruptCount: Int,
        manualPeerPort: Int? = nil
    ) throws -> (directory: URL, fileURL: URL, configStore: RuntimeConfigurationStore) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-pin-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("runtime-config.json")
        if pinCode != nil || manualPeerPort != nil {
            var object = try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(AirLaneRuntimeConfiguration())
            ) as! [String: Any]
            if let pinCode { object["pinCode"] = pinCode }
            if let manualPeerPort {
                object["manualPeers"] = [[
                    "id": "peer", "alias": "Peer", "address": "10.0.0.5", "port": manualPeerPort,
                ]]
            }
            try JSONSerialization.data(withJSONObject: object).write(to: fileURL)
        }
        for index in 0..<corruptCount {
            try Data("legacy-corrupt-\(index)".utf8).write(
                to: directory.appendingPathComponent("runtime-config.corrupt-\(index).json")
            )
        }
        let configStore = RuntimeConfigurationStore(fileURL: fileURL)
        return (directory, fileURL, configStore)
    }

    private static func testReceiverPinMigration() async throws {
        // 明文迁移：先秘密后明文两步皆成、配置键消失、corrupt 备份清理。
        do {
            let fixture = try makePinMigrationFixture(pinCode: " 4321 ", corruptCount: 2)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let secrets = InMemoryPinSecretStore()
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(outcome.didMigrate, "a plaintext pin should migrate")
            try expect(outcome.failureDetail == nil, "migration should not report a failure")
            try expect(outcome.cleanupFailureDetail == nil, "corrupt backups should be removable")
            let migratedPin = try await secrets.loadPin()
            try expect(migratedPin == "4321", "the migrated pin should land trimmed in the secret store")
            let rewritten = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.fileURL)) as? [String: Any]
            try expect(rewritten?.keys.contains("pinCode") == false, "the rewritten configuration must not carry the pinCode key")
            try expect(rewritten?["pinEnabled"] != nil, "the pinEnabled switch must stay in the configuration")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path)
                .filter { $0.hasPrefix("runtime-config.corrupt-") }
            try expect(leftovers.isEmpty, "corrupt backups must be removed after a successful migration")

            // 幂等重跑零操作。
            let writeCountBeforeRerun = await secrets.writeCount
            let rerun = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(!rerun.didMigrate, "a rerun on the migrated state must be a no-op")
            try expect(rerun.failureDetail == nil, "a rerun must not report a failure")
            let writeCountAfterRerun = await secrets.writeCount
            try expect(writeCountAfterRerun == writeCountBeforeRerun, "a rerun must not write the secret store again")
        }

        // 覆盖规则：配置明文是唯一权威，Keychain 既有旧值被明文覆盖。
        do {
            let fixture = try makePinMigrationFixture(pinCode: "4321", corruptCount: 0)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let secrets = InMemoryPinSecretStore(pin: "9999")
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(outcome.didMigrate, "the overwrite migration should complete")
            let overwrittenPin = try await secrets.loadPin()
            try expect(overwrittenPin == "4321", "the configuration plaintext must overwrite the stored secret")
        }

        // 半迁移崩溃窗：第一步（写 Keychain）成功、第二步（清明文）未完成
        // ——重启后重迁以明文覆盖收敛，两源不撕裂出第三种状态。
        do {
            let fixture = try makePinMigrationFixture(pinCode: "4321", corruptCount: 0)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let secrets = InMemoryPinSecretStore(pin: "4321")
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(outcome.didMigrate, "the crash-window rerun should complete the migration")
            let convergedPin = try await secrets.loadPin()
            try expect(convergedPin == "4321", "the crash-window rerun must converge on the same secret")
            let rewritten = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.fileURL)) as? [String: Any]
            try expect(rewritten?.keys.contains("pinCode") == false, "the crash-window rerun must strip the plaintext key")
        }

        // Keychain 写失败：明文保留待重试、corrupt 备份当次跳过清理。
        do {
            let fixture = try makePinMigrationFixture(pinCode: "4321", corruptCount: 1)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            struct StoreProbe: Error {}
            let secrets = InMemoryPinSecretStore()
            await secrets.injectSaveFailure(StoreProbe())
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(!outcome.didMigrate, "a failing keychain write must abort the migration")
            try expect(outcome.failureDetail != nil, "a failing keychain write must be reported")
            let unStoredPin = try await secrets.loadPin()
            try expect(unStoredPin == nil, "a failing keychain write must not leave a partial secret")
            let plaintext = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.fileURL)) as? [String: Any]
            try expect(plaintext?.keys.contains("pinCode") == true, "the plaintext source must be kept for the next retry")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path)
                .filter { $0.hasPrefix("runtime-config.corrupt-") }
            try expect(leftovers.count == 1, "corrupt backups must survive when the migration did not succeed")
        }

        // 配置重写失败（档内非法 manualPeers 触发归一化拒绝）：Keychain 已
        // 写入、明文保留；修复后重试收敛两步皆成。
        do {
            let fixture = try makePinMigrationFixture(pinCode: "4321", corruptCount: 1, manualPeerPort: 0)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let secrets = InMemoryPinSecretStore()
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(!outcome.didMigrate, "a failing configuration rewrite must abort the migration")
            try expect(outcome.failureDetail != nil, "a failing configuration rewrite must be reported")
            let storedBeforeRetry = try await secrets.loadPin()
            try expect(storedBeforeRetry == "4321", "the first step should already have stored the secret")
            let plaintext = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.fileURL)) as? [String: Any]
            try expect(plaintext?.keys.contains("pinCode") == true, "the plaintext source must be kept when the rewrite fails")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path)
                .filter { $0.hasPrefix("runtime-config.corrupt-") }
            try expect(leftovers.count == 1, "corrupt backups must survive when the migration did not succeed")

            // 修复非法字段后重试：幂等保证重试安全，收敛到迁移完成。
            var object = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.fileURL)) as! [String: Any]
            object["manualPeers"] = [[
                "id": "peer", "alias": "Peer", "address": "10.0.0.5", "port": 53000,
            ]]
            try JSONSerialization.data(withJSONObject: object).write(to: fixture.fileURL)
            let retry = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(retry.didMigrate, "the retried migration should complete after the configuration is repaired")
            let storedAfterRetry = try await secrets.loadPin()
            try expect(storedAfterRetry == "4321", "the retried migration must keep the same secret")
            let rewritten = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.fileURL)) as? [String: Any]
            try expect(rewritten?.keys.contains("pinCode") == false, "the retried migration must strip the plaintext key")
            let remaining = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path)
                .filter { $0.hasPrefix("runtime-config.corrupt-") }
            try expect(remaining.isEmpty, "the retried migration must clean the corrupt backups")
        }

        // 空键稳态：零操作（写计数不增），corrupt 备份照常清理。
        do {
            let fixture = try makePinMigrationFixture(pinCode: "", corruptCount: 1)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let secrets = InMemoryPinSecretStore()
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(!outcome.didMigrate, "an empty pinCode key must be a no-op")
            try expect(outcome.failureDetail == nil, "an empty pinCode key must not report a failure")
            let writeCountEmptyKey = await secrets.writeCount
            try expect(writeCountEmptyKey == 0, "an empty pinCode key must not write the secret store")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path)
                .filter { $0.hasPrefix("runtime-config.corrupt-") }
            try expect(leftovers.isEmpty, "the steady state must still clean corrupt backups")
        }

        // 无档稳态：零操作 + corrupt 备份清理。
        do {
            let fixture = try makePinMigrationFixture(pinCode: nil, corruptCount: 1)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let secrets = InMemoryPinSecretStore()
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(!outcome.didMigrate, "a missing configuration must be a no-op")
            let writeCountMissing = await secrets.writeCount
            try expect(writeCountMissing == 0, "a missing configuration must not write the secret store")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path)
                .filter { $0.hasPrefix("runtime-config.corrupt-") }
            try expect(leftovers.isEmpty, "the missing-file state must still clean corrupt backups")
        }

        // 损坏档：明文不可得，本次跳过清理（load 阶段会转 corrupt 恢复流
        // 程，下次启动收敛清理）。
        do {
            let fixture = try makePinMigrationFixture(pinCode: nil, corruptCount: 1)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            try Data("not-json".utf8).write(to: fixture.fileURL)
            let secrets = InMemoryPinSecretStore()
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(!outcome.didMigrate, "a corrupt configuration must not migrate")
            let writeCountCorrupt = await secrets.writeCount
            try expect(writeCountCorrupt == 0, "a corrupt configuration must not write the secret store")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path)
                .filter { $0.hasPrefix("runtime-config.corrupt-") }
            try expect(leftovers.count == 1, "a corrupt configuration must skip the corrupt-backup cleanup")
        }

        // 清理失败仅记警告：迁移判定满足（无明文稳态）、目录不可写时删
        // 除失败——结果只携带失败描述，不抛错阻断启动。
        do {
            let fixture = try makePinMigrationFixture(pinCode: nil, corruptCount: 2)
            defer {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o700], ofItemAtPath: fixture.directory.path
                )
                try? FileManager.default.removeItem(at: fixture.directory)
            }
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o500], ofItemAtPath: fixture.directory.path
            )
            let secrets = InMemoryPinSecretStore()
            let outcome = await ReceiverPinMigration.run(
                configurationStore: fixture.configStore,
                secretStore: secrets
            )
            try expect(!outcome.didMigrate, "the read-only fixture must not migrate")
            try expect(outcome.cleanupFailureDetail != nil, "a failing cleanup must be reported")
        }
    }

    /// 真 Keychain round-trip 用例：默认跳过——headless 会话（SSH 等）
    /// 无钥匙串会话返回错误 OSStatus；`swift run` 无签名二进制每次重
    /// 构建 cdhash 变化，首次访问触发系统授权弹窗且交互会话会阻塞等
    /// 待应答，测试进程无法无人值守。显式启用：AIRLANE_RUN_KEYCHAIN_TESTS=1。
    private static func testKeychainPinSecretStoreRoundTrip() async throws {
        guard ProcessInfo.processInfo.environment["AIRLANE_RUN_KEYCHAIN_TESTS"] == "1" else {
            print(
                "[SKIPPED] testKeychainPinSecretStoreRoundTrip: set AIRLANE_RUN_KEYCHAIN_TESTS=1 to enable "
                    + "(headless sessions fail with keychain OSStatus errors; unsigned ad-hoc binaries "
                    + "trigger the keychain authorization prompt on each rebuild and block unattended runs)"
            )
            return
        }
        let store = KeychainPinSecretStore(service: KeychainPinSecretStore.selfTestService)
        try await store.savePin("round-trip-pin")
        let storedPin = try await store.loadPin()
        try expect(storedPin == "round-trip-pin", "the keychain round-trip should return the stored pin")
        try await store.savePin("replaced-pin")
        let replacedPin = try await store.loadPin()
        try expect(replacedPin == "replaced-pin", "a keychain save should overwrite the stored item")
        try await store.savePin("   ")
        let blankClearedPin = try await store.loadPin()
        try expect(blankClearedPin == nil, "a blank save should delete the keychain item")
        try await store.savePin("final-pin")
        try await store.savePin(nil)
        let clearedPin = try await store.loadPin()
        try expect(clearedPin == nil, "a nil save should delete the keychain item")
    }

    /// 对端 PIN 记忆存储（内存实现）语义矩阵：指纹归一化（与设备身份
    /// 匹配同一 trim+lowercase 形态）、存/取/覆盖、savePin(nil) 与空白
    /// 删除、删除幂等、list 只带指纹不带值、逐操作失败注入传播与写失
    /// 败保旧值、storageAvailable 探针。
    private static func testPeerPinStoreSemantics() async throws {
        let store = InMemoryPeerPinStore()

        // 指纹归一化：大小写与空白差异命中同一条目。
        try await store.savePin(fingerprint: " AABB-CCDD ", pin: " 2468 ")
        var loaded = try await store.loadPin(fingerprint: "aabb-ccdd")
        try expect(loaded == "2468", "save should trim the pin and normalize the fingerprint key")
        var listed = try await store.listPinnedFingerprints()
        try expect(listed == ["aabb-ccdd"], "the list should carry normalized fingerprints only")

        // 覆盖写。
        try await store.savePin(fingerprint: "AABB-CCDD", pin: "1357")
        loaded = try await store.loadPin(fingerprint: "aabb-ccdd")
        try expect(loaded == "1357", "save should overwrite the remembered pin for the same device")

        // 多设备独立条目。
        try await store.savePin(fingerprint: "112233", pin: "9999")
        listed = try await store.listPinnedFingerprints()
        try expect(listed == ["112233", "aabb-ccdd"], "each device fingerprint should keep its own entry")

        // savePin(nil) 与空白 pin 均为删除。
        try await store.savePin(fingerprint: "aabb-ccdd", pin: nil)
        loaded = try await store.loadPin(fingerprint: "aabb-ccdd")
        try expect(loaded == nil, "a nil save should delete the remembered pin")
        try await store.savePin(fingerprint: "112233", pin: "   ")
        loaded = try await store.loadPin(fingerprint: "112233")
        try expect(loaded == nil, "a blank save should delete the remembered pin")
        listed = try await store.listPinnedFingerprints()
        try expect(listed.isEmpty, "no fingerprint may remain after every pin is cleared")

        // 删除幂等：不存在的键不报错。
        try await store.deletePin(fingerprint: "does-not-exist")
        try await store.deletePin(fingerprint: "")
        loaded = try await store.loadPin(fingerprint: "")
        try expect(loaded == nil, "an empty fingerprint has no remembered pin")

        // 空指纹写入拒绝（无合法记忆键）。
        do {
            try await store.savePin(fingerprint: "  ", pin: "1234")
            throw TestFailure.assertion("an empty fingerprint must be rejected on save")
        } catch is PeerPinStoreError {
        }

        struct ProbeError: Error {}
        let failing = InMemoryPeerPinStore()
        try await failing.savePin(fingerprint: "kept", pin: "4321")

        await failing.injectLoadFailure(ProbeError())
        do {
            _ = try await failing.loadPin(fingerprint: "kept")
            throw TestFailure.assertion("an injected load failure must propagate to the caller")
        } catch is ProbeError {
        }
        await failing.injectLoadFailure(nil)

        await failing.injectSaveFailure(ProbeError())
        do {
            try await failing.savePin(fingerprint: "kept", pin: "new")
            throw TestFailure.assertion("an injected save failure must propagate to the caller")
        } catch is ProbeError {
        }
        await failing.injectSaveFailure(nil)
        loaded = try await failing.loadPin(fingerprint: "kept")
        try expect(loaded == "4321", "a failed save must keep the previous pin")
        let writeCountBeforeFailure = await failing.writeCount
        try expect(writeCountBeforeFailure == 1, "the failed save must not count as a store write")

        await failing.injectDeleteFailure(ProbeError())
        do {
            try await failing.deletePin(fingerprint: "kept")
            throw TestFailure.assertion("an injected delete failure must propagate to the caller")
        } catch is ProbeError {
        }
        await failing.injectDeleteFailure(nil)

        // storageAvailable 探针：正常路径 true，list 失败注入 false。
        var available = await failing.storageAvailable()
        try expect(available, "a healthy store must report storage as available")
        await failing.injectListFailure(ProbeError())
        available = await failing.storageAvailable()
        try expect(!available, "a failing list probe must report storage as unavailable")
        do {
            _ = try await failing.listPinnedFingerprints()
            throw TestFailure.assertion("an injected list failure must propagate to the caller")
        } catch is ProbeError {
        }
        await failing.injectListFailure(nil)
        available = await failing.storageAvailable()
        try expect(available, "clearing the injected failure must restore availability")
    }

    /// 对端 PIN 记忆存储的真 Keychain round-trip：默认跳过（对齐
    /// AIRLANE_RUN_KEYCHAIN_TESTS 门控先例），service 与生产条目隔离。
    private static func testKeychainPeerPinStoreRoundTrip() async throws {
        guard ProcessInfo.processInfo.environment["AIRLANE_RUN_KEYCHAIN_TESTS"] == "1" else {
            print(
                "[SKIPPED] testKeychainPeerPinStoreRoundTrip: set AIRLANE_RUN_KEYCHAIN_TESTS=1 to enable "
                    + "(headless sessions fail with keychain OSStatus errors; unsigned ad-hoc binaries "
                    + "trigger the keychain authorization prompt on each rebuild and block unattended runs)"
            )
            return
        }
        let store = KeychainPeerPinStore(service: KeychainPeerPinStore.selfTestService)
        try await store.savePin(fingerprint: " ROUND-TRIP-A ", pin: " pin-one ")
        var loaded = try await store.loadPin(fingerprint: "round-trip-a")
        try expect(loaded == "pin-one", "the keychain round-trip should return the trimmed pin under the normalized fingerprint")
        try await store.savePin(fingerprint: "round-trip-a", pin: "pin-two")
        loaded = try await store.loadPin(fingerprint: "ROUND-TRIP-A")
        try expect(loaded == "pin-two", "a keychain save should overwrite the remembered pin")
        var listed = try await store.listPinnedFingerprints()
        try expect(listed.contains("round-trip-a"), "the keychain list should carry the remembered fingerprint")
        try await store.savePin(fingerprint: "round-trip-a", pin: nil)
        loaded = try await store.loadPin(fingerprint: "round-trip-a")
        try expect(loaded == nil, "a nil save should delete the keychain entry")
        try await store.deletePin(fingerprint: "round-trip-a")
        listed = try await store.listPinnedFingerprints()
        try expect(!listed.contains("round-trip-a"), "the deleted fingerprint must not remain in the keychain list")
        // 删除幂等：再次删除不存在的条目不报错。
        try await store.deletePin(fingerprint: "round-trip-a")
    }

    private static func testHistoryPersistenceAndPruning() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("airlane-history-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try TransferHistoryStore(fileURL: directory.appendingPathComponent("history.sqlite3"), retentionLimitPerDirection: 2)
        let peer = PeerIdentity(id: "peer", alias: "Phone")

        let nonTerminal = TransferRecord(direction: .outgoing, source: .filePicker, peer: peer, files: [sampleFile()])
        do {
            try await store.persist(nonTerminal)
            throw TestFailure.assertion("non-terminal records must not be persisted")
        } catch TransferHistoryError.nonTerminalRecord {
        }

        for index in 0..<3 {
            var record = TransferRecord(
                direction: .outgoing,
                source: .filePicker,
                peer: peer,
                files: [sampleFile(id: "file-\(index)")],
                status: .completed,
                startedAt: Date(timeIntervalSince1970: TimeInterval(index)),
                endedAt: Date(timeIntervalSince1970: TimeInterval(index + 10))
            )
            record.files[0].status = .completed
            record.files[0].transferredBytes = record.files[0].size
            try await store.persist(record)
        }
        var incoming = TransferRecord(
            direction: .incoming,
            source: .remotePeer,
            peer: peer,
            files: [sampleFile(id: "incoming")],
            status: .declined,
            endedAt: Date()
        )
        incoming.failure = TransferFailure(code: "declined", message: "Declined", retryable: false)
        try await store.persist(incoming)

        let outgoingCount = try await store.count(direction: .outgoing)
        let incomingCount = try await store.count(direction: .incoming)
        try expect(outgoingCount == 2, "history should prune outgoing records")
        try expect(incomingCount == 1, "history should retain incoming independently")
        let loaded = try await store.list(limit: 10)
        try expect(loaded.count == 3, "history should decode stored records")
        try await store.clear(direction: .incoming)
        let clearedIncomingCount = try await store.count(direction: .incoming)
        try expect(clearedIncomingCount == 0, "directional history clear should work")
    }

    private static func testTransferArtifactLifecycle() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-artifact-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceDirectory = directory.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        let sourceURL = sourceDirectory.appendingPathComponent("clipboard.png")
        try Data(repeating: 0xAB, count: 32).write(to: sourceURL)

        let storeURL = directory.appendingPathComponent("artifacts", isDirectory: true)
        let store = TransferArtifactStore(
            directoryURL: storeURL,
            maximumFileBytes: 64,
            maximumTotalBytes: 128
        )
        let transferID = UUID()
        let preserved = try await store.preserve(
            transferID: transferID,
            candidates: [
                TransferArtifactCandidate(
                    fileID: "clipboard",
                    fileName: "clipboard.png",
                    sourceURL: sourceURL
                )
            ]
        )
        guard let preservedPath = preserved["clipboard"] else {
            throw TestFailure.assertion("temporary payload should be preserved")
        }
        try expect(FileManager.default.fileExists(atPath: preservedPath), "preserved artifact should exist")
        try expect(URL(fileURLWithPath: preservedPath).lastPathComponent == "clipboard.png", "artifact should retain its file name")

        try await store.prune(keeping: [transferID])
        try expect(FileManager.default.fileExists(atPath: preservedPath), "retained history should keep its artifact")
        try await store.prune(keeping: [])
        try expect(!FileManager.default.fileExists(atPath: preservedPath), "pruned history should remove its artifact")

        let oversizedURL = sourceDirectory.appendingPathComponent("oversized.bin")
        try Data(repeating: 0xCD, count: 65).write(to: oversizedURL)
        let oversized = try await store.preserve(
            transferID: UUID(),
            candidates: [
                TransferArtifactCandidate(fileID: "large", fileName: "oversized.bin", sourceURL: oversizedURL)
            ]
        )
        try expect(oversized.isEmpty, "oversized temporary payloads should not be duplicated")
    }

    private static func testCompletionMetadataAndDeclineFailure() async throws {
        let coordinator = TransferCoordinator()
        let incoming = await coordinator.register(
            direction: .incoming,
            source: .remotePeer,
            peer: PeerIdentity(id: "phone", alias: "Phone"),
            files: [sampleFile(id: "photo", size: 10)],
            status: .awaitingAcceptance
        )
        _ = try await coordinator.transition(id: incoming.id, to: .preparing)
        let completed = try await coordinator.finishCompleted(
            id: incoming.id,
            savedPathsByFile: ["photo": "/tmp/photo.png"],
            previewPathsByFile: ["photo": "/tmp/photo.png"]
        )
        try expect(completed.files[0].savedPath == "/tmp/photo.png", "completion should retain saved paths")
        try expect(completed.files[0].previewPath == "/tmp/photo.png", "completion should retain preview paths")

        let declined = await coordinator.register(
            direction: .incoming,
            source: .remotePeer,
            peer: PeerIdentity(id: "unknown", alias: "Unknown"),
            files: [sampleFile()],
            status: .awaitingAcceptance
        )
        let terminal = try await coordinator.finishDeclined(
            id: declined.id,
            code: "untrusted_peer",
            message: "Peer is not trusted"
        )
        try expect(terminal.status == .declined, "declined transfer should be terminal")
        try expect(terminal.failure?.code == "untrusted_peer", "decline should retain a structured reason")
        try expect(terminal.failure?.retryable == false, "declined incoming transfer must not be retryable")
    }

    private static func testCapabilityContract() throws {
        let required = Set([
            "runtime_snapshot",
            "runtime_events",
            "peer_discovery",
            "manual_peers",
            "receive_policy",
            "send_text",
            "send_files",
            "active_transfers",
            "cancel_transfer",
            "retry_transfer",
            "accept_transfer",
            "decline_transfer",
            "directional_history",
            "destination_configuration",
            "runtime_restart",
        ])
        try expect(
            required.isSubset(of: AirLaneRuntimeCapabilities.current),
            "runtime capability reporting must cover the Android semantic contract"
        )
    }

    private static func testOutboundClientIdentityFingerprintMatchesCertificate() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-identity-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fixture = try makeSelfSignedIdentityFixture(commonName: "AirLane Outbound SelfTest", directory: directory)
        let expected = sha256Hex(fixture.derData)
        let actual = OutboundClientIdentity.fingerprint(of: fixture.credential)
        try expect(actual == expected, "outbound identity fingerprint must equal the certificate DER SHA-256")

        do {
            _ = try OutboundClientIdentity.loadCredential(p12Data: fixture.p12Data, password: "wrong-password")
            throw TestFailure.assertion("a wrong PKCS#12 password must be rejected")
        } catch is OutboundClientIdentityError {
        }
        do {
            _ = try OutboundClientIdentity.loadCredential(p12Data: Data("junk".utf8))
            throw TestFailure.assertion("corrupt PKCS#12 data must be rejected")
        } catch is OutboundClientIdentityError {
        }
    }

    private static func testClientIdentityPresentedToCertificateRequiringServer() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-identity-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let serverFixture = try makeSelfSignedIdentityFixture(commonName: "AirLane Loopback Server", directory: directory)
        let clientFixture = try makeSelfSignedIdentityFixture(commonName: "AirLane Loopback Client", directory: directory)
        let expectedClientFingerprint = sha256Hex(clientFixture.derData)

        let server = try LoopbackTLSHTTPServer(
            serverIdentityCredential: serverFixture.credential,
            requiresClientCertificate: true
        )
        let port = try await server.start()
        defer { server.stop() }

        let delegate = LoopbackClientSessionDelegate(clientCredential: clientFixture.credential)
        let (data, response) = try await performLoopbackRequest(port: port, delegate: delegate)
        try expect((response as? HTTPURLResponse)?.statusCode == 200, "request must succeed against a certificate-requiring server")
        try expect(String(data: data, encoding: .utf8) == "ok", "loopback response body must round-trip")
        try expect(delegate.sawClientCertificateChallenge, "URLSession must receive a client certificate challenge")
        try expect(
            server.observedClientFingerprint == expectedClientFingerprint,
            "server must observe the fingerprint of the presented client certificate"
        )
    }

    private static func testClientIdentityHeldBackWhenServerDoesNotRequireCertificate() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-identity-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let serverFixture = try makeSelfSignedIdentityFixture(commonName: "AirLane Loopback Server", directory: directory)
        let clientFixture = try makeSelfSignedIdentityFixture(commonName: "AirLane Loopback Client", directory: directory)

        let server = try LoopbackTLSHTTPServer(
            serverIdentityCredential: serverFixture.credential,
            requiresClientCertificate: false
        )
        let port = try await server.start()
        defer { server.stop() }

        let delegate = LoopbackClientSessionDelegate(clientCredential: clientFixture.credential)
        let (_, response) = try await performLoopbackRequest(port: port, delegate: delegate)
        try expect((response as? HTTPURLResponse)?.statusCode == 200, "request must succeed when no client certificate is requested")
        try expect(!delegate.sawClientCertificateChallenge, "no client certificate challenge must occur")
        try expect(
            server.observedClientFingerprint == nil,
            "server must not observe a client certificate it never requested"
        )
    }

    private static func testPeerRefusalClassification() throws {
        let englishBody = Data(#"{"message":"The client certificate fingerprint does not match."}"#.utf8)
        try expect(
            PeerRefusal.message(fromResponseBody: englishBody) == "The client certificate fingerprint does not match.",
            "error response body must yield its message"
        )
        try expect(
            PeerRefusal.failureCode(message: PeerRefusal.message(fromResponseBody: englishBody)) == "client_fingerprint_mismatch",
            "fingerprint mismatch refusals must carry a distinct failure code"
        )
        let peerIdentitySentences = [
            "The client certificate fingerprint does not match.",
            "客户端证书指纹不匹配",
            "クライアント証明書のフィンガープリントが一致しません",
            "클라이언트 인증서 지문이 일치하지 않습니다",
            "La huella del certificado del cliente no coincide",
            "L\u{2019}empreinte du certificat client ne correspond pas",
            "A client certificate is required.",
            "需要客户端证书",
            "クライアント証明書が必要です",
            "클라이언트 인증서가 필요합니다",
            "Se requiere un certificado del cliente",
            "Un certificat client est requis",
            "Fingerprint does not match the client certificate",
        ]
        for sentence in peerIdentitySentences {
            try expect(
                PeerRefusal.failureCode(message: sentence) == "client_fingerprint_mismatch",
                "exact peer identity sentence must classify as fingerprint mismatch: \(sentence)"
            )
        }
        try expect(
            PeerRefusal.failureCode(message: "  The Client Certificate Fingerprint Does Not Match. \n") == "client_fingerprint_mismatch",
            "leading or trailing whitespace and letter case must not defeat exact matching"
        )
        try expect(
            PeerRefusal.failureCode(message: "Server fingerprint verification failed") == "peer_declined",
            "an unrelated sentence that merely mentions fingerprints is a plain decline"
        )
        try expect(
            PeerRefusal.failureCode(message: "Declined by recipient") == "peer_declined",
            "an ordinary decline must not masquerade as a fingerprint mismatch"
        )
        try expect(PeerRefusal.failureCode(message: nil) == "peer_declined", "a body-less refusal is a plain decline")
        try expect(PeerRefusal.failureCode(message: "") == "peer_declined", "an empty message is a plain decline")
        try expect(PeerRefusal.failureCode(message: "   ") == "peer_declined", "a blank message is a plain decline")
        try expect(PeerRefusal.message(fromResponseBody: Data()) == nil, "an empty body has no message")
        try expect(PeerRefusal.message(fromResponseBody: Data("not json".utf8)) == nil, "a malformed body has no message")
    }

    private static func testFailureReasonPresentation() throws {
        try expect(
            FailureReasonPresentation.messageKey(code: PeerRefusal.fingerprintMismatchCode, message: nil)
                == FailureReasonPresentation.fingerprintMismatchKey,
            "a fingerprint mismatch must map to the identity-verification phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: PeerRefusal.declinedCode, message: "Declined by recipient")
                == FailureReasonPresentation.declinedKey,
            "an ordinary decline must map to the declined phrase"
        )
        // 通知链路写入传输历史的失败码是裸字符串：按字面值钉住两个
        // 403 拒绝码到文案键的归类，防止常量改值后语义漂移。
        try expect(
            FailureReasonPresentation.messageKey(code: "peer_declined", message: nil)
                == FailureReasonPresentation.declinedKey,
            "the persisted peer-declined code must map to the declined phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "client_fingerprint_mismatch", message: nil)
                == FailureReasonPresentation.fingerprintMismatchKey,
            "the persisted client-fingerprint-mismatch code must map to the identity-verification phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "pin_rejected", message: nil)
                == FailureReasonPresentation.pinKey,
            "a rejected PIN must map to the PIN phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "network_unavailable", message: "timed out")
                == FailureReasonPresentation.networkKey,
            "a connectivity failure must map to the unreachable phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "certificate_mismatch", message: nil)
                == FailureReasonPresentation.certificateKey,
            "a certificate failure must map to the untrusted-certificate phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "invalid_peer_response", message: nil)
                == FailureReasonPresentation.invalidResponseKey,
            "a malformed peer answer must map to the unexpected-response phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "send_failed", message: "boom")
                == FailureReasonPresentation.unknownKey,
            "an unmatched code must fall back to the generic phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: nil, message: nil)
                == FailureReasonPresentation.unknownKey,
            "a code-less failure with no message must fall back to the generic phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(
                code: nil,
                message: "The client certificate fingerprint does not match."
            ) == FailureReasonPresentation.fingerprintMismatchKey,
            "a code-less 403 fingerprint message must still classify by wording"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: nil, message: "Declined by recipient")
                == FailureReasonPresentation.declinedKey,
            "a code-less 403 decline message must still classify by wording"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "send_failed", message: "Declined by recipient")
                == FailureReasonPresentation.unknownKey,
            "a present non-refusal code must win over message wording"
        )
    }

    // MARK: - Loopback identity fixtures

    private static func makeSelfSignedIdentityFixture(
        commonName: String,
        directory: URL
    ) throws -> (p12Data: Data, derData: Data, credential: URLCredential) {
        let keyURL = directory.appendingPathComponent("\(commonName)-key.pem")
        let certURL = directory.appendingPathComponent("\(commonName)-cert.pem")
        let p12URL = directory.appendingPathComponent("\(commonName)-id.p12")
        let password = "localsend"

        try runOpenSSL([
            "req", "-x509", "-newkey", "rsa:2048",
            "-keyout", keyURL.path,
            "-out", certURL.path,
            "-sha256", "-days", "2", "-nodes",
            "-subj", "/CN=\(commonName)",
        ])
        try runOpenSSL([
            "pkcs12", "-export",
            "-out", p12URL.path,
            "-inkey", keyURL.path,
            "-in", certURL.path,
            "-passout", "pass:\(password)",
        ])
        let derData = try runOpenSSL(["x509", "-in", certURL.path, "-outform", "DER"])
        let p12Data = try Data(contentsOf: p12URL)
        let credential = try OutboundClientIdentity.loadCredential(p12Data: p12Data, password: password)
        return (p12Data, derData, credential)
    }

    @discardableResult
    private static func runOpenSSL(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let diagnostics = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw TestFailure.assertion("openssl \(arguments.first ?? "") failed: \(diagnostics)")
        }
        return output
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func performLoopbackRequest(
        port: UInt16,
        delegate: LoopbackClientSessionDelegate
    ) async throws -> (Data, URLResponse) {
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: URL(string: "https://127.0.0.1:\(port)/api/localsend/v2/info")!)
        request.timeoutInterval = 10
        return try await session.data(for: request)
    }
}

/// Minimal TLS HTTP listener for loopback self-tests. It answers any request
/// with a fixed 200 response and records the fingerprint of the certificate
/// the peer presented (if any) during the handshake.
private final class PeerCertificateFingerprintBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    var fingerprint: String? {
        lock.withLock { value }
    }

    func record(_ fingerprint: String) {
        lock.withLock { value = fingerprint }
    }
}

private final class LoopbackTLSHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.airlane.selftests.loopback-server")
    private let startLock = NSLock()
    private var startContinuation: CheckedContinuation<UInt16, Error>?
    private let peerFingerprint = PeerCertificateFingerprintBox()

    var observedClientFingerprint: String? {
        peerFingerprint.fingerprint
    }

    init(serverIdentityCredential: URLCredential, requiresClientCertificate: Bool) throws {
        guard let identity = serverIdentityCredential.identity,
              let secIdentity = sec_identity_create(identity) else {
            throw TestFailure.assertion("loopback server identity is missing a SecIdentity")
        }
        let options = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(options.securityProtocolOptions, secIdentity)
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_peer_authentication_required(options.securityProtocolOptions, requiresClientCertificate)
        let peerFingerprint = self.peerFingerprint
        sec_protocol_options_set_verify_block(options.securityProtocolOptions, { _, trust, completion in
            if let secTrust = sec_trust_copy_ref(trust).takeRetainedValue() as SecTrust?,
               let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
               let leaf = chain.first {
                let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
                    .map { String(format: "%02x", $0) }
                    .joined()
                peerFingerprint.record(fingerprint)
            }
            completion(true)
        }, queue)
        listener = try NWListener(using: NWParameters(tls: options), on: .any)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            startLock.lock()
            startContinuation = continuation
            startLock.unlock()
            listener.stateUpdateHandler = { [weak self] state in
                self?.handleListenerState(state)
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
        }
    }

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            resumeStart(with: .success(listener.port?.rawValue ?? 0))
        case let .failed(error):
            resumeStart(with: .failure(error))
        default:
            break
        }
    }

    private func resumeStart(with result: Result<UInt16, Error>) {
        startLock.lock()
        guard let continuation = startContinuation else {
            startLock.unlock()
            return
        }
        startContinuation = nil
        startLock.unlock()
        continuation.resume(with: result)
    }

    func stop() {
        listener.cancel()
    }

    private func accept(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.answerRequest(connection)
            case .failed, .cancelled:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func answerRequest(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { _, _, _, _ in
            let response = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".utf8)
            connection.send(content: response, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}

/// URLSession task delegate mirroring the outbound client behavior: present
/// the loaded device credential when the peer requests a client certificate,
/// and accept the loopback server's self-signed trust.
private final class LoopbackClientSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let clientCredential: URLCredential?
    private let lock = NSLock()
    private var sawChallenge = false

    init(clientCredential: URLCredential?) {
        self.clientCredential = clientCredential
    }

    var sawClientCertificateChallenge: Bool {
        lock.withLock { sawChallenge }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodClientCertificate:
            lock.lock()
            sawChallenge = true
            lock.unlock()
            if let clientCredential {
                completionHandler(.useCredential, clientCredential)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        case NSURLAuthenticationMethodServerTrust:
            if let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

/// One-shot broadcast gate for concurrency self-tests: `wait()` suspends
/// every caller until `open()` fires once; after that all later `wait()`
/// calls return immediately. Supports multiple concurrent waiters so fake
/// executors can be parked in parallel.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var opened = false

    var isOpened: Bool {
        lock.withLock { opened }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if opened {
                lock.unlock()
                continuation.resume()
                return
            }
            continuations.append(continuation)
            lock.unlock()
        }
    }

    func open() {
        lock.lock()
        opened = true
        let waiters = continuations
        continuations = []
        lock.unlock()
        waiters.forEach { $0.resume() }
    }
}

/// Concurrency sampler for queue self-tests: fake execution units enter on
/// start and exit on finish so the peak in-flight count can be asserted
/// against the queue's session limit.
private final class ConcurrencyCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private var peak = 0
    private var entered = 0

    func enter() {
        lock.withLock {
            current += 1
            entered += 1
            peak = max(peak, current)
        }
    }

    func exit() {
        lock.withLock { current -= 1 }
    }

    var currentValue: Int { lock.withLock { current } }
    var peakValue: Int { lock.withLock { peak } }
    var enterCount: Int { lock.withLock { entered } }
}
