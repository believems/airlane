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
        try testHistoryFilterSearchMatrix()
        try await testHistoryStoreFilteredListing()
        try await testTransferArtifactLifecycle()
        try await testCompletionMetadataAndDeclineFailure()
        try await testOutboundClientIdentityFingerprintMatchesCertificate()
        try await testClientIdentityPresentedToCertificateRequiringServer()
        try await testClientIdentityHeldBackWhenServerDoesNotRequireCertificate()
        try testPeerRefusalClassification()
        try testFailureReasonPresentation()
        try testPolicyDeclineReasonWireParsing()
        try testIncomingAdmissionVerdict()
        try testPeerRefusalFailureCodeWithDeclineReason()
        try testFailureReasonPresentationPolicyDecline()
        try testPolicyDeclineNoticeThrottle()
        try testCapabilityContract()
        try testReceivePolicyMenuStatusPresentation()
        try testClipboardImagePayloadRules()
        try testClipboardTextRequestForms()
        try await testOutboundTransferQueueScheduling()
        try testOutboundCancelOutcomeIsQueuedCancellation()
        try await testMultiTargetSendCoordinatorOutcomes()
        try testDeviceSelectionMigration()
        try testPeerFingerprintNormalization()
        try testDeviceGroupKeyDispatch()
        try testDeviceGroupKeyFingerprintForm()
        try testDeviceGroupKeyMigrationMatrix()
        try testDeviceDisplayNameResolution()
        try await testConfigurationV2UpgradeAndFields()
        try testTransferBatchProgressAggregation()
        try testDeviceRegistryDedupMatrix()
        print("AirLaneRuntimeCoreSelfTests passed")
    }

    /// 注册表同设备去重策略（DeviceRegistryDedup 单源）矩阵：端点归一化、
    /// 同端点异指纹无条件取代、同复合键离线旧指纹取代与在线兄弟保留、
    /// 同 id 更新不取代、异端点异复合键不动、装载收敛（换指纹残余历史
    /// 收敛为最新一条）。
    private static func testDeviceRegistryDedupMatrix() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let onlineWindow: TimeInterval = 75

        func entry(
            id: String,
            alias: String,
            model: String?,
            type: String?,
            ip: String,
            port: Int,
            lastSeen: Date
        ) -> DeviceRegistryEntry {
            DeviceRegistryEntry(
                id: id,
                compositeKey: DeviceGroupKey.compositeKey(
                    alias: alias,
                    deviceModel: model,
                    deviceType: type
                ),
                endpoint: DeviceRegistryDedup.normalizedEndpoint(ip: ip, port: port),
                lastSeen: lastSeen
            )
        }

        // 端点归一化：IPv4-mapped IPv6 前缀、大小写与空白形态差异归同
        // 一键值；异主机异端口不坍缩。
        try expect(
            DeviceRegistryDedup.normalizedEndpoint(ip: "::ffff:192.168.1.5", port: 53317)
                == DeviceRegistryDedup.normalizedEndpoint(ip: " 192.168.1.5 ", port: 53317),
            "IPv4-mapped IPv6, whitespace and case variants must normalize to one endpoint key"
        )
        try expect(
            DeviceRegistryDedup.normalizedEndpoint(ip: "192.168.1.5", port: 53317)
                != DeviceRegistryDedup.normalizedEndpoint(ip: "192.168.1.6", port: 53317)
                && DeviceRegistryDedup.normalizedEndpoint(ip: "192.168.1.5", port: 53317)
                    != DeviceRegistryDedup.normalizedEndpoint(ip: "192.168.1.5", port: 53318),
            "different hosts and different ports must not collapse to one endpoint key"
        )

        let fresh = now.addingTimeInterval(-10)
        let stale = now.addingTimeInterval(-600)

        // 规则①：同端点异指纹无条件取代（同机同端口仅一个监听者，换证
        // 残余），旧条目在线与否不豁免；manual: 占位条目同样被真指纹取
        // 代。
        let endpointOld = entry(
            id: "old-fp", alias: "emulator", model: "emulator", type: "tablet",
            ip: "192.168.1.5", port: 53317, lastSeen: stale
        )
        let endpointIncoming = entry(
            id: "new-fp", alias: "emulator", model: "emulator", type: "tablet",
            ip: "::ffff:192.168.1.5", port: 53317, lastSeen: fresh
        )
        try expect(
            DeviceRegistryDedup.supersededIDs(
                existing: [endpointOld], incoming: endpointIncoming,
                onlineTimeout: onlineWindow, now: now
            ) == ["old-fp"],
            "a re-registered endpoint with a new fingerprint must supersede the old entry"
        )
        let endpointRecentOld = entry(
            id: "recent-old-fp", alias: "emulator", model: "emulator", type: "tablet",
            ip: "192.168.1.5", port: 53317, lastSeen: fresh
        )
        try expect(
            DeviceRegistryDedup.supersededIDs(
                existing: [endpointRecentOld], incoming: endpointIncoming,
                onlineTimeout: onlineWindow, now: now
            ) == ["recent-old-fp"],
            "endpoint supersede must apply even while the old fingerprint is inside the online window"
        )

        // 规则②：同复合键异指纹且旧条目已过在线窗 → 取代；旧条目仍在
        // 线窗内（同名同型号兄弟设备）→ 保留。
        let compositeOld = entry(
            id: "sibling-old", alias: "我的鸿蒙设备", model: "emulator", type: "tablet",
            ip: "192.168.1.9", port: 53317, lastSeen: stale
        )
        let compositeIncoming = entry(
            id: "sibling-new", alias: "我的鸿蒙设备", model: "emulator", type: "tablet",
            ip: "192.168.1.8", port: 53317, lastSeen: fresh
        )
        try expect(
            DeviceRegistryDedup.supersededIDs(
                existing: [compositeOld], incoming: compositeIncoming,
                onlineTimeout: onlineWindow, now: now
            ) == ["sibling-old"],
            "an offline same-composite old fingerprint must be superseded by the fresh registration"
        )
        let compositeSibling = entry(
            id: "sibling-live", alias: "我的鸿蒙设备", model: "emulator", type: "tablet",
            ip: "192.168.1.9", port: 53317, lastSeen: fresh
        )
        try expect(
            DeviceRegistryDedup.supersededIDs(
                existing: [compositeSibling], incoming: compositeIncoming,
                onlineTimeout: onlineWindow, now: now
            ).isEmpty,
            "a live same-composite sibling device must be kept (multi-candidate row)"
        )

        // 同 id 不取代（更新语义）；异端点异复合键不动。
        try expect(
            DeviceRegistryDedup.supersededIDs(
                existing: [endpointOld], incoming: entry(
                    id: "old-fp", alias: "emulator", model: "emulator", type: "tablet",
                    ip: "192.168.1.5", port: 53317, lastSeen: fresh
                ),
                onlineTimeout: onlineWindow, now: now
            ).isEmpty,
            "an incoming entry with the same id must not supersede itself (update, not accumulation)"
        )
        try expect(
            DeviceRegistryDedup.supersededIDs(
                existing: [entry(
                    id: "other", alias: "Pixel 9", model: "Pixel 9", type: "mobile",
                    ip: "10.0.0.1", port: 53317, lastSeen: stale
                )], incoming: compositeIncoming,
                onlineTimeout: onlineWindow, now: now
            ).isEmpty,
            "entries with a different endpoint and composite key must be left untouched"
        )

        // 装载收敛（survivorIDs）：BOSS 场景回归——同一模拟器四次换指纹
        // 堆积四条离线残余，收敛后仅存最新一条；同复合键跨主机历史残余
        // 收敛为最新；在线兄弟对全保留。
        let fourResidues = (0..<4).map { index in
            entry(
                id: "emulator-fp-\(index)", alias: "我的鸿蒙设备", model: "emulator", type: "tablet",
                ip: "192.168.1.5", port: 53317,
                lastSeen: now.addingTimeInterval(TimeInterval(-600 * (4 - index)))
            )
        }
        try expect(
            DeviceRegistryDedup.survivorIDs(
                entries: fourResidues, onlineTimeout: onlineWindow, now: now
            ) == ["emulator-fp-3"],
            "four fingerprint-drift residues at one endpoint must collapse to the newest entry"
        )
        let crossHostResidues = [
            entry(id: "host-a-old", alias: "我的鸿蒙设备", model: "emulator", type: "tablet",
                  ip: "192.168.1.20", port: 53317, lastSeen: stale),
            entry(id: "host-b-newer", alias: "我的鸿蒙设备", model: "emulator", type: "tablet",
                  ip: "192.168.1.21", port: 53317, lastSeen: now.addingTimeInterval(-300)),
        ]
        try expect(
            DeviceRegistryDedup.survivorIDs(
                entries: crossHostResidues, onlineTimeout: onlineWindow, now: now
            ) == ["host-b-newer"],
            "offline same-composite residues across hosts must collapse to the newest entry"
        )
        try expect(
            DeviceRegistryDedup.survivorIDs(
                entries: [compositeSibling, compositeIncoming],
                onlineTimeout: onlineWindow, now: now
            ) == ["sibling-live", "sibling-new"],
            "two live same-composite siblings must both survive"
        )
        try expect(
            DeviceRegistryDedup.survivorIDs(
                entries: [], onlineTimeout: onlineWindow, now: now
            ).isEmpty,
            "an empty registry must dedup to an empty survivor set"
        )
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
        // 迁移矩阵：v4 数组是事实源（非空原样返回，"broadcast" 是合法
        // 成员不特判）；v4 缺失或为空时回退 v3 数组（旧形态装入，形态升
        // 级交启动迁移器）；v3 亦无时回退 v2 单选键包单元素集合；三者皆
        // 无则空数组。
        try expect(
            DeviceSelectionMigration.migratedKeys(v4Value: ["aabb", "ccdd"], v3Value: ["a|b|c"], legacyValue: "g|h|i") == ["aabb", "ccdd"],
            "a non-empty v4 array must be returned verbatim"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v4Value: ["broadcast"], v3Value: ["a|b|c"], legacyValue: nil) == ["broadcast"],
            "a v4 array containing broadcast must be returned verbatim"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v4Value: nil, v3Value: ["a|b|c"], legacyValue: "g|h|i") == ["a|b|c"],
            "a missing v4 key must return the v3 array as the pending-upgrade value"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v4Value: [], v3Value: [], legacyValue: "abc") == ["abc"],
            "empty v4 and v3 arrays must wrap the legacy v2 value as a single element"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v4Value: nil, v3Value: nil, legacyValue: "broadcast") == ["broadcast"],
            "the legacy broadcast value must enter the set as a legal member"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v4Value: nil, v3Value: nil, legacyValue: nil) == [],
            "no keys at any layer must migrate to an empty array"
        )
        try expect(
            DeviceSelectionMigration.migratedKeys(v4Value: [], v3Value: [], legacyValue: nil) == [],
            "empty arrays with no legacy value must migrate to an empty array"
        )
    }

    // MARK: - 设备组键与键形态迁移

    private static func makeMigrationSource(
        fingerprint: String,
        alias: String,
        model: String? = "Pixel 9",
        type: String? = "mobile",
        https: Bool = true,
        lastSeenOffset: TimeInterval = 0
    ) -> DeviceGroupKeyMigrationSource {
        DeviceGroupKeyMigrationSource(
            fingerprint: fingerprint,
            alias: alias,
            deviceModel: model,
            deviceType: type,
            https: https,
            lastSeen: Date().addingTimeInterval(lastSeenOffset)
        )
    }

    private static func testPeerFingerprintNormalization() throws {
        // 五面共用的单一归一化：trim + 小写（大写/前后空白形态归同键）；
        // 非 hex 随机指纹原样保留（存量记忆条目零失联）；空输入归空串；
        // 可选值空归 nil。
        try expect(
            PeerFingerprintNormalization.normalized("  ABCDEF0123456789  ") == "abcdef0123456789",
            "case and surrounding whitespace fold to one key"
        )
        try expect(
            PeerFingerprintNormalization.normalized("Random-Http-ID") == "random-http-id",
            "a non-hex random fingerprint survives normalization verbatim"
        )
        try expect(
            PeerFingerprintNormalization.normalized("  ") == "",
            "whitespace-only input normalizes to the empty key"
        )
        try expect(PeerFingerprintNormalization.normalized("") == "", "empty input normalizes to the empty key")
        try expect(
            PeerFingerprintNormalization.normalizedOptional(nil) == nil,
            "a nil fingerprint stays nil"
        )
        try expect(
            PeerFingerprintNormalization.normalizedOptional("   ") == nil,
            "a whitespace-only fingerprint normalizes to nil"
        )
        try expect(
            PeerFingerprintNormalization.fingerprintsMatch("  AABB  ", "aabb"),
            "case and whitespace variants of the same fingerprint must match"
        )
        try expect(
            !PeerFingerprintNormalization.fingerprintsMatch("", ""),
            "empty fingerprints never match"
        )
        try expect(
            !PeerFingerprintNormalization.fingerprintsMatch("aabb", "ccdd"),
            "different fingerprints must not match"
        )
    }

    private static func testDeviceGroupKeyDispatch() throws {
        // 键函数分派（决策 25+29）：HTTPS 对端取归一化指纹；HTTP 对端降
        // 级复合键；复合键组件归一化（trim/小写/空白折叠/空组件落
        // unknown）；HTTPS 指纹归一化后为空也降级复合键。
        let httpsKey = DeviceGroupKey.key(
            fingerprint: "  AABBCCDDEEFF0011  ",
            alias: "Phone",
            deviceModel: "Pixel 9",
            deviceType: "mobile",
            https: true
        )
        try expect(httpsKey == "aabbccddeeff0011", "an HTTPS peer keys by its normalized fingerprint")

        let httpKey = DeviceGroupKey.key(
            fingerprint: "random-http-id",
            alias: "Phone",
            deviceModel: "Pixel 9",
            deviceType: "mobile",
            https: false
        )
        try expect(httpKey == "phone|pixel 9|mobile", "an HTTP peer keys by the composite alias|model|type")

        let httpsEmptyFingerprintKey = DeviceGroupKey.key(
            fingerprint: "   ",
            alias: "Phone",
            deviceModel: nil,
            deviceType: nil,
            https: true
        )
        try expect(
            httpsEmptyFingerprintKey == "phone|unknown|unknown",
            "an HTTPS peer whose fingerprint normalizes empty falls back to the composite key"
        )

        try expect(
            DeviceGroupKey.compositeKey(alias: "  My   Mac ", deviceModel: nil, deviceType: "Desktop") == "my mac|unknown|desktop",
            "composite components trim, fold case, and collapse whitespace"
        )
        if let parts = DeviceGroupKey.compositeComponents("phone|pixel 9|mobile") {
            try expect(parts.alias == "phone" && parts.model == "pixel 9" && parts.type == "mobile", "composite components split back exactly")
        } else {
            throw TestFailure.assertion("a composite key must split back into components")
        }
        try expect(
            DeviceGroupKey.compositeComponents("aabbccddeeff0011") == nil,
            "a fingerprint-form key has no composite components"
        )
    }

    private static func testDeviceGroupKeyFingerprintForm() throws {
        // 幂等判据：不含复合分隔符且足够长即指纹形态；复合键（恒含
        // "|"）与短串（设备名撞形）按复合形态处理。
        try expect(
            DeviceGroupKey.isFingerprintForm("aabbccddeeff0011"),
            "a 16-character fingerprint-form key is fingerprint-form"
        )
        try expect(
            DeviceGroupKey.isFingerprintForm(String(repeating: "a", count: 64)),
            "a certificate-length hex string is fingerprint-form"
        )
        try expect(
            DeviceGroupKey.isFingerprintForm("random-http-id-with-length"),
            "a long non-hex random fingerprint is fingerprint-form"
        )
        try expect(
            !DeviceGroupKey.isFingerprintForm("phone|pixel 9|mobile"),
            "a composite key is never fingerprint-form"
        )
        try expect(
            !DeviceGroupKey.isFingerprintForm("abcdef"),
            "a short string stays composite-form to avoid name collisions"
        )
        try expect(
            !DeviceGroupKey.isFingerprintForm(""),
            "the empty key is not fingerprint-form"
        )
    }

    private static func testDeviceGroupKeyMigrationMatrix() throws {
        // 六面矩阵：复合键→指纹键（多候选取 lastSeen 首选）、匹配不上
        // 丢弃、指纹形态短路（幂等）、HTTP 复合键恒等映射、重复启动幂
        // 等（零重复迁移零丢弃）、空输入。
        let phoneA = makeMigrationSource(
            fingerprint: "aabbccddeeff0011",
            alias: "Phone",
            lastSeenOffset: -100
        )
        let phoneB = makeMigrationSource(
            fingerprint: "1122334455667788",
            alias: "Phone",
            lastSeenOffset: -1
        )
        let httpPeer = makeMigrationSource(
            fingerprint: "random-http-id",
            alias: "Companion",
            model: "Android Device",
            type: "headless",
            https: false
        )
        let sources = [phoneA, phoneB, httpPeer]

        // 面 1：旧复合键匹配当前设备——HTTPS 对端升级为指纹键。
        let upgraded = DeviceGroupKeyMigration.migrate(["phone|pixel 9|mobile"], sources: sources)
        try expect(
            upgraded.keys == ["1122334455667788"],
            "a legacy composite key resolves to the matching HTTPS peer's fingerprint key"
        )
        try expect(
            upgraded.remapped.map(\.newKey) == ["1122334455667788"],
            "the remap records the composite-to-fingerprint transition"
        )
        try expect(upgraded.dropped.isEmpty, "a matched key is never dropped")

        // 面 2：多候选取组内排序首选（lastSeen 最新）。
        try expect(
            DeviceGroupKeyMigration.migrate(["phone|pixel 9|mobile"], sources: sources).keys
                == DeviceGroupKeyMigration.migrate(["phone|pixel 9|mobile"], sources: [phoneA, phoneB]).keys,
            "multi-candidate matching is deterministic under ordering"
        )
        let staleFirst = DeviceGroupKeyMigration.migrate(["phone|pixel 9|mobile"], sources: [phoneA, phoneB])
        try expect(
            staleFirst.keys.first == phoneB.groupKey,
            "the freshest candidate wins the multi-candidate group"
        )

        // 面 3：匹配不上如实丢弃。
        let dropped = DeviceGroupKeyMigration.migrate(["gone|pixel 9|mobile"], sources: sources)
        try expect(dropped.keys.isEmpty, "an unmatched key migrates to nothing")
        try expect(dropped.dropped == ["gone|pixel 9|mobile"], "the unmatched key is reported as dropped")

        // 面 4：已是指纹形态短路（幂等）。
        let shortCircuit = DeviceGroupKeyMigration.migrate(["aabbccddeeff0011"], sources: [])
        try expect(
            shortCircuit.keys == ["aabbccddeeff0011"] && shortCircuit.remapped.isEmpty && shortCircuit.dropped.isEmpty,
            "a fingerprint-form key short-circuits without any source"
        )

        // 面 5：HTTP 对端复合键恒等映射（当前键即复合键）。
        let identical = DeviceGroupKeyMigration.migrate(["companion|android device|headless"], sources: sources)
        try expect(
            identical.keys == ["companion|android device|headless"],
            "an HTTP peer's composite key maps to itself"
        )
        try expect(identical.dropped.isEmpty, "identity mapping never drops")

        // 面 6：重复启动幂等——迁移结果再迁移保持不变、零丢弃零重映射。
        let firstPass = DeviceGroupKeyMigration.migrate(
            ["phone|pixel 9|mobile", "companion|android device|headless"],
            sources: sources
        )
        let secondPass = DeviceGroupKeyMigration.migrate(firstPass.keys, sources: sources)
        try expect(
            secondPass.keys == firstPass.keys,
            "a second migration pass over its own output changes nothing"
        )
        try expect(
            secondPass.dropped.isEmpty && secondPass.remapped.isEmpty,
            "a second migration pass reports no drops and no remaps"
        )

        // 空输入与空键。
        let empty = DeviceGroupKeyMigration.migrate([], sources: sources)
        try expect(empty.keys.isEmpty && empty.dropped.isEmpty, "empty input yields the empty outcome")
        let withEmptyKeys = DeviceGroupKeyMigration.migrate(["", "phone|pixel 9|mobile"], sources: sources)
        try expect(
            withEmptyKeys.keys.count == 1,
            "empty keys are skipped without being counted as dropped"
        )

        // 去重：两个旧键映射到同一新键时合并。
        let deduplicated = DeviceGroupKeyMigration.migrate(
            ["phone|pixel 9|mobile", " phone|pixel 9|mobile "],
            sources: sources
        )
        try expect(
            deduplicated.keys == ["1122334455667788"],
            "two legacy keys resolving to one group collapse to a single key"
        )
    }

    private static func testDeviceDisplayNameResolution() throws {
        // 别名显示链：本地别名 > 对端 alias；空白别名视同未设。
        try expect(
            DeviceDisplayName.resolve(aliasTable: ["aabb": "My Phone"], groupKey: "aabb", peerAlias: "Phone") == "My Phone",
            "a local alias beats the peer alias"
        )
        try expect(
            DeviceDisplayName.resolve(aliasTable: [:], groupKey: "aabb", peerAlias: "Phone") == "Phone",
            "without a local alias the peer alias shows"
        )
        try expect(
            DeviceDisplayName.resolve(aliasTable: ["aabb": "   "], groupKey: "aabb", peerAlias: "Phone") == "Phone",
            "a whitespace-only alias falls back to the peer alias"
        )
        try expect(
            DeviceDisplayName.resolve(aliasTable: ["aabb": "Other"], groupKey: "ccdd", peerAlias: "Phone") == "Phone",
            "an alias under a different key does not leak"
        )
    }

    private static func testConfigurationV2UpgradeAndFields() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("airlane-config-v2-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("runtime-config.json")
        let store = RuntimeConfigurationStore(fileURL: fileURL)

        try expect(airLaneConfigurationVersion == 2, "the configuration version must be 2")

        // v1 存量文件解码升级：缺失的 v2 字段取默认值、version 升到 2，
        // 不判 unsupported 不丢文件。
        var v1JSON: [String: Any] = [
            "version": 1,
            "preferredTargetID": "phone|pixel 9|mobile",
            "manualPeers": [],
            "trustedPeerFingerprints": [],
            "receivePolicy": "full_access",
            "clipboardSyncEnabled": false,
            "clipboardImageSyncEnabled": false,
            "screenshotSyncEnabled": true,
            "launchAtLoginEnabled": false,
            "downloadDestination": "~/Downloads",
            "mediaDestination": "~/Downloads",
            "transportPreference": "https",
            "historyLimitPerDirection": 30,
        ]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: v1JSON).write(to: fileURL)
        let upgraded = try await store.load()
        try expect(upgraded.configuration.version == airLaneConfigurationVersion, "a v1 file upgrades to the current version")
        try expect(upgraded.configuration.screenshotSyncEnabled, "v1 values survive the upgrade")
        try expect(upgraded.configuration.deviceAliases.isEmpty, "the alias table defaults empty")
        try expect(upgraded.configuration.deviceSelfAlias == nil, "the self alias defaults nil")
        try expect(upgraded.configuration.screenshotSyncFilters.excludeNamePatterns.isEmpty, "the screenshot filters default empty")
        try expect(upgraded.configuration.webSharePin == nil, "the web share pin defaults nil")
        try expect(upgraded.warning == nil, "the v1 upgrade is not a recovery")
        let upgradedJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any]
        try expect(upgradedJSON?["version"] as? Int == 2, "the upgraded file persists with version 2")

        // 新字段 round-trip 与 normalized 清理。
        var v2Configuration = upgraded.configuration
        v2Configuration.deviceAliases = [
            "aabbccddeeff0011": " My Phone ",
            "   ": "Dangling",
            "ccdd": "  "
        ]
        v2Configuration.deviceSelfAlias = " Little Mac "
        v2Configuration.screenshotSyncFilters.excludeNamePatterns = ["Screenshot*", " 屏幕快照* ", ""]
        v2Configuration.webSharePin = " 654321 "
        try await store.save(v2Configuration)
        let roundTrip = try await store.load()
        try expect(
            roundTrip.configuration.deviceAliases == ["aabbccddeeff0011": "My Phone"],
            "aliases trim and empty keys or values drop"
        )
        try expect(
            roundTrip.configuration.deviceSelfAlias == "Little Mac",
            "the self alias trims"
        )
        try expect(
            roundTrip.configuration.screenshotSyncFilters.excludeNamePatterns == ["Screenshot*", "屏幕快照*"],
            "screenshot filter patterns trim and empty entries drop"
        )
        try expect(
            roundTrip.configuration.webSharePin == "654321",
            "the web share pin trims"
        )

        // 未来版本拒绝：高于当前版本号的文件按解码错误处理（走恢复路
        // 径而不是静默降级）。
        v1JSON["version"] = airLaneConfigurationVersion + 1
        try JSONSerialization.data(withJSONObject: v1JSON).write(to: fileURL)
        let future = try await store.load()
        try expect(future.warning != nil, "a newer-than-supported version is reported as invalid")
        try expect(future.recoveredFile != nil, "a newer-than-supported version is preserved for inspection")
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
        configuration.trustedPeerFingerprints = ["  AABB  ", "aabb"]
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

    /// 历史检索三开关矩阵（含 regex/词界）：HistoryFilter 纯函数语义逐项
    /// 锁定——大小写/全字/正则三开关全组合、方向、时间范围、六向排序与
    /// ID 稳定次序（同构于 Windows HistoryFilter 的检索语义）。
    private static func testHistoryFilterSearchMatrix() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: today)!
        }

        func fixture(
            _ id: UUID = UUID(),
            direction: TransferDirection,
            peer: String,
            files: [(name: String, sourcePath: String?, savedPath: String?, size: Int64)],
            preview: String? = nil,
            startedAt: Date
        ) -> TransferRecord {
            TransferRecord(
                id: id,
                direction: direction,
                source: direction == .outgoing ? .filePicker : .remotePeer,
                peer: PeerIdentity(id: peer, alias: peer),
                files: files.map { file in
                    TransferFileRecord(
                        id: UUID().uuidString,
                        name: file.name,
                        mimeType: "application/octet-stream",
                        size: file.size,
                        transferredBytes: file.size,
                        status: .completed,
                        sourcePath: file.sourcePath,
                        savedPath: file.savedPath
                    )
                },
                status: .completed,
                startedAt: startedAt,
                endedAt: startedAt.addingTimeInterval(60),
                previewText: preview
            )
        }

        let report = fixture(
            direction: .outgoing,
            peer: "Alice",
            files: [("Report.pdf", "/Users/me/Documents/Report.pdf", nil, 1_000)],
            startedAt: day(0).addingTimeInterval(3_600)
        )
        let notes = fixture(
            direction: .outgoing,
            peer: "bob",
            files: [
                ("notes.txt", "/Users/me/Documents/notes.txt", nil, 200),
                ("extra.md", "/Users/me/Documents/extra.md", nil, 100),
            ],
            startedAt: day(-3)
        )
        let annual = fixture(
            direction: .incoming,
            peer: "Carol",
            files: [("annualreport.pdf", nil, "/Users/me/Downloads/annualreport.pdf", 3_000)],
            preview: "Annual summary text",
            startedAt: day(-40)
        )
        let data = fixture(
            direction: .incoming,
            peer: "Dave",
            files: [("data.bin", nil, "/Users/me/Downloads/data.bin", 500)],
            startedAt: day(-1)
        )
        let records = [report, notes, annual, data]

        func ids(_ result: HistoryFilterResult<TransferRecord>) -> [UUID] {
            result.entries.map(\.id)
        }

        func filtered(_ filter: HistoryFilter) -> HistoryFilterResult<TransferRecord> {
            filter.applied(to: records, today: today, calendar: calendar)
        }

        // 三开关矩阵——空过滤器：全量保留并按最新优先排序。
        try expect(
            ids(filtered(HistoryFilter())) == [report.id, data.id, notes.id, annual.id],
            "an inactive filter must keep every record in newest-first order"
        )

        // 纯文本默认不区分大小写：子串命中文件名（含 annualreport 的内嵌
        // report）。
        try expect(
            ids(filtered(HistoryFilter(searchText: "REPORT"))) == [report.id, annual.id],
            "a plain search must match file names case-insensitively"
        )

        // 区分大小写：大写 REPORT 命中 0 条，首字母大写 Report 仅命中
        // Report.pdf。
        try expect(
            ids(filtered(HistoryFilter(searchText: "Report", matchCase: true))) == [report.id],
            "a case-sensitive search must only match exact-case substrings"
        )
        try expect(
            filtered(HistoryFilter(searchText: "REPORT", matchCase: true)).entries.isEmpty,
            "a case-sensitive search must not match differently-cased names"
        )

        // 全字匹配（词界语义）：report 在 Report.pdf 命中（词界为串首与
        // 句点），在 annualreport.pdf 不命中（前后均为字母）。
        try expect(
            ids(filtered(HistoryFilter(searchText: "report", wholeWord: true))) == [report.id],
            "a whole-word search must honor word boundaries"
        )
        try expect(
            ids(filtered(HistoryFilter(searchText: "notes", wholeWord: true))) == [notes.id],
            "a whole-word search must match a name before its extension"
        )
        try expect(
            ids(filtered(HistoryFilter(searchText: "data", wholeWord: true))) == [data.id],
            "a whole-word search must match the first token of a name"
        )

        // 会话级多文件记录：第二个文件名同样可搜（不截断到首文件）。
        try expect(
            ids(filtered(HistoryFilter(searchText: "extra"))) == [notes.id],
            "every file name of a multi-file record must be searchable"
        )

        // 正则开关：行锚 ^、串锚 $、大小写与预览文本各一。
        try expect(
            ids(filtered(HistoryFilter(searchText: "^ann", useRegex: true))) == [annual.id],
            "a regex search must support line anchors on names"
        )
        try expect(
            ids(filtered(HistoryFilter(searchText: "pdf$", matchCase: true, useRegex: true))) == [report.id, annual.id],
            "a case-sensitive regex must match names ending with the pattern"
        )
        try expect(
            ids(filtered(HistoryFilter(searchText: "SUMMARY", useRegex: true))) == [annual.id],
            "a case-insensitive regex must match the preview text"
        )
        try expect(
            ids(filtered(HistoryFilter(searchText: "summar(?:y|ies)", useRegex: true))) == [annual.id],
            "a regex search must support alternation groups"
        )

        // 非法正则：isSearchValid 为假，apply 返回 invalidPattern 与空集。
        let invalidPattern = HistoryFilter(searchText: "(", useRegex: true)
        try expect(!invalidPattern.isSearchValid, "an unclosed group must invalidate the search pattern")
        let invalidResult = invalidPattern.applied(to: records, today: today, calendar: calendar)
        try expect(
            invalidResult.error == .invalidPattern && invalidResult.entries.isEmpty,
            "an invalid pattern must yield an empty result with the invalidPattern error"
        )
        try expect(
            HistoryFilter(searchText: "[", useRegex: true).applied(
                to: records,
                today: today,
                calendar: calendar
            ).error == .invalidPattern,
            "an unclosed character class must invalidate the search pattern"
        )

        // 正则+全字叠加：词界包裹转义后的 pattern。
        try expect(
            ids(filtered(HistoryFilter(searchText: "report", wholeWord: true, useRegex: true))) == [report.id],
            "a regex wrapped in word boundaries must not match embedded words"
        )

        // 非正则输入做首尾空白裁剪；正则模式保留空白原样。
        try expect(
            ids(filtered(HistoryFilter(searchText: "  report  "))) == [report.id, annual.id],
            "a plain search must trim surrounding whitespace"
        )
        try expect(
            filtered(HistoryFilter(searchText: " report", useRegex: true)).entries.isEmpty,
            "a regex search must keep the pattern's whitespace as written"
        )

        // 仅开关、无搜索词：不构成过滤条件。
        try expect(
            filtered(HistoryFilter(matchCase: true, wholeWord: true, useRegex: true)).entries.count == 4,
            "switches without a search term must not filter anything"
        )

        // 会话标题（"N items"）不是匹配目标——匹配面是文件名/对端/路径/
        // 预览，标题只作排序键。
        try expect(
            filtered(HistoryFilter(searchText: "items")).entries.isEmpty,
            "the synthesized session title must not be a search target"
        )

        // 方向过滤（对齐双 tab 语义）。
        try expect(
            ids(filtered(HistoryFilter(direction: .incoming))) == [data.id, annual.id],
            "the direction filter must keep only incoming records"
        )
        try expect(
            ids(filtered(HistoryFilter(direction: .outgoing))) == [report.id, notes.id],
            "the direction filter must keep only outgoing records"
        )
        try expect(
            ids(filtered(HistoryFilter(searchText: "report", direction: .incoming))) == [annual.id],
            "the direction filter must compose with the text search"
        )

        // 时间范围（本地日历日粒度）。
        try expect(
            ids(filtered(HistoryFilter(timeRange: .today))) == [report.id],
            "the today range must keep only same-day records"
        )
        try expect(
            ids(filtered(HistoryFilter(timeRange: .lastSevenDays))) == [report.id, data.id, notes.id],
            "the seven-day range must cover the trailing week"
        )
        try expect(
            ids(filtered(HistoryFilter(timeRange: .lastThirtyDays))) == [report.id, data.id, notes.id],
            "the thirty-day range must exclude the 40-day-old record"
        )
        try expect(
            ids(filtered(HistoryFilter(timeRange: .custom, customFrom: day(-2), customTo: day(0)))) == [report.id, data.id],
            "a custom range must bound both ends by local calendar days"
        )
        try expect(
            ids(filtered(HistoryFilter(timeRange: .custom, customFrom: day(-5)))) == [report.id, data.id, notes.id],
            "a custom range without an end date must stay open-ended"
        )
        let invalidRange = HistoryFilter(timeRange: .custom, customFrom: day(-1), customTo: day(-2))
        try expect(!invalidRange.isDateRangeValid, "a reversed custom range must be flagged invalid")
        try expect(
            invalidRange.applied(to: records, today: today, calendar: calendar).entries.isEmpty,
            "a reversed custom range must match nothing"
        )

        // 排序六向 + ID 稳定次序。
        try expect(
            ids(filtered(HistoryFilter(sortOrder: .oldest))) == [annual.id, notes.id, data.id, report.id],
            "the oldest-first sort must reverse the newest order"
        )
        try expect(
            ids(filtered(HistoryFilter(sortOrder: .nameAscending))) == [notes.id, annual.id, data.id, report.id],
            "the name sort must order titles case-insensitively"
        )
        try expect(
            ids(filtered(HistoryFilter(sortOrder: .nameDescending))) == [report.id, data.id, annual.id, notes.id],
            "the descending name sort must mirror the ascending order"
        )
        try expect(
            ids(filtered(HistoryFilter(sortOrder: .sizeAscending))) == [notes.id, data.id, report.id, annual.id],
            "the size sort must order by the total transfer size"
        )
        try expect(
            ids(filtered(HistoryFilter(sortOrder: .sizeDescending))) == [annual.id, report.id, data.id, notes.id],
            "the descending size sort must mirror the ascending order"
        )

        let tieA = fixture(
            UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
            direction: .outgoing,
            peer: "Tie",
            files: [("tie-a.bin", nil, nil, 100)],
            startedAt: day(-10)
        )
        let tieB = fixture(
            UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!,
            direction: .outgoing,
            peer: "Tie",
            files: [("tie-b.bin", nil, nil, 100)],
            startedAt: day(-10)
        )
        try expect(
            HistoryFilter(sortOrder: .newest).applied(
                to: [tieB, tieA],
                today: today,
                calendar: calendar
            ).entries.map(\.id) == [tieA.id, tieB.id],
            "equal sort keys must fall back to id order for a deterministic sequence"
        )
    }

    /// 历史检索落库链路：list() 解码后按 HistoryFilter 内存过滤，schema
    /// 零迁移（版本仍为 1），非法正则以 invalidSearchPattern 抛出。
    private static func testHistoryStoreFilteredListing() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-history-filter-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try TransferHistoryStore(
            fileURL: directory.appendingPathComponent("history.sqlite3"),
            retentionLimitPerDirection: 30
        )
        try expect(
            TransferHistoryStore.schemaVersion == 1,
            "the history schema must stay at version 1 (zero migration for in-memory filtering)"
        )

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: today)!
        }

        func persistedFixture(
            direction: TransferDirection,
            peer: String,
            name: String,
            sourcePath: String?,
            savedPath: String?,
            startedAt: Date
        ) -> TransferRecord {
            TransferRecord(
                direction: direction,
                source: direction == .outgoing ? .filePicker : .remotePeer,
                peer: PeerIdentity(id: peer, alias: peer),
                files: [
                    TransferFileRecord(
                        id: UUID().uuidString,
                        name: name,
                        mimeType: "application/octet-stream",
                        size: 100,
                        transferredBytes: 100,
                        status: .completed,
                        sourcePath: sourcePath,
                        savedPath: savedPath
                    )
                ],
                status: .completed,
                startedAt: startedAt,
                endedAt: startedAt.addingTimeInterval(30)
            )
        }

        let invoice = persistedFixture(
            direction: .outgoing,
            peer: "Buyer",
            name: "Invoice-2026.pdf",
            sourcePath: "/Users/me/Documents/Invoice-2026.pdf",
            savedPath: nil,
            startedAt: day(-2)
        )
        let photo = persistedFixture(
            direction: .incoming,
            peer: "Alice",
            name: "photo.jpg",
            sourcePath: nil,
            savedPath: "/Users/me/Downloads/photo.jpg",
            startedAt: day(-1)
        )
        let note = persistedFixture(
            direction: .incoming,
            peer: "Bob",
            name: "notes.txt",
            sourcePath: nil,
            savedPath: "/Users/me/Downloads/notes.txt",
            startedAt: day(-4)
        )
        try await store.persist(invoice)
        try await store.persist(photo)
        try await store.persist(note)

        let invoiceMatches = try await store.list(limit: 30, filter: HistoryFilter(searchText: "INVOICE"))
        try expect(
            invoiceMatches.map(\.id) == [invoice.id],
            "post-decode filtering must match persisted file names case-insensitively"
        )

        let incoming = try await store.list(limit: 30, filter: HistoryFilter(direction: .incoming))
        try expect(
            incoming.map(\.id) == [photo.id, note.id],
            "the direction filter must narrow decoded records"
        )

        let oldest = try await store.list(limit: 30, filter: HistoryFilter(sortOrder: .oldest))
        try expect(
            oldest.map(\.id) == [note.id, invoice.id, photo.id],
            "the sort order must reorder decoded records"
        )

        do {
            _ = try await store.list(limit: 30, filter: HistoryFilter(searchText: "(", useRegex: true))
            throw TestFailure.assertion("an invalid regex must fail the filtered listing")
        } catch TransferHistoryError.invalidSearchPattern {
        }

        let unfiltered = try await store.list(limit: 30)
        try expect(
            unfiltered.count == 3,
            "a nil filter must keep the pre-existing unfiltered listing behavior"
        )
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
                == "boom",
            "a send-side failure with its own wording must present that wording verbatim"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "send_failed", message: "")
                == FailureReasonPresentation.unknownKey,
            "an unmatched code with no message must fall back to the generic phrase"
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
                == "Declined by recipient",
            "a present non-refusal code must suppress wording reclassification yet still present the raw message"
        )
        // 接收侧结构化失败码与默认拒绝码的归类钉住：未知码保留原文
        // （对端/接收侧描述携带映射短语无法覆盖的细节）；接收侧默认
        // 拒绝码不入映射表——「Declined by recipient」从接收方视角描述
        // 本机用户的拒绝动作，直显原文而非改判成发送方视角的拒绝短
        // 语。
        try expect(
            FailureReasonPresentation.messageKey(
                code: "size_mismatch",
                message: "Declared upload size does not match prepared file size"
            ) == "Declared upload size does not match prepared file size",
            "an unmatched receiver-side code must keep its own message"
        )
        try expect(
            FailureReasonPresentation.messageKey(
                code: "declined",
                message: "Declined by recipient"
            ) == "Declined by recipient",
            "the receiver-side default declined code must present its own wording verbatim"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "declined", message: nil)
                == FailureReasonPresentation.unknownKey,
            "the receiver-side default declined code without a message must fall back to the generic phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "whatever", message: nil)
                == FailureReasonPresentation.unknownKey,
            "an unknown code without a message must fall back to the generic phrase"
        )
    }

    /// 策略拒绝原因线上值与解析口径：rawValue 以字符串字面量钉死两枚
    /// kebab-case 线上值（枚举名派生不得偏离）；解析宽容口径——修剪首
    /// 尾空白、大小写不敏感、全字匹配，nil/空/未知值一律按无头处理。
    private static func testPolicyDeclineReasonWireParsing() throws {
        try expect(
            PolicyDeclineReason.untrusted.rawValue == "untrusted",
            "the untrusted raw value must be pinned to its wire literal"
        )
        try expect(
            PolicyDeclineReason.receivingOff.rawValue == "receiving-off",
            "the receiving-off raw value must be pinned to its kebab-case wire literal"
        )
        try expect(
            PolicyDeclineReason.headerName == "X-AirLane-Decline-Reason",
            "the decline-reason header name must be pinned to its literal"
        )
        try expect(
            PolicyDeclineReason(wireValue: "untrusted") == .untrusted,
            "an exact untrusted wire value must parse"
        )
        try expect(
            PolicyDeclineReason(wireValue: "  Untrusted \n") == .untrusted,
            "case and surrounding whitespace must not defeat parsing"
        )
        try expect(
            PolicyDeclineReason(wireValue: "RECEIVING-OFF") == .receivingOff,
            "an uppercase receiving-off wire value must parse"
        )
        try expect(
            PolicyDeclineReason(wireValue: " receiving-off ") == .receivingOff,
            "whitespace around receiving-off must not defeat parsing"
        )
        try expect(PolicyDeclineReason(wireValue: nil) == nil, "a missing header must not parse")
        try expect(PolicyDeclineReason(wireValue: "") == nil, "an empty header must not parse")
        try expect(PolicyDeclineReason(wireValue: "   ") == nil, "a blank header must not parse")
        try expect(
            PolicyDeclineReason(wireValue: "receivingoff") == nil,
            "a value missing the hyphen is unknown and reads as no header"
        )
        try expect(
            PolicyDeclineReason(wireValue: "untrusted, receiving-off") == nil,
            "a compound value is unknown and reads as no header"
        )
        try expect(
            PolicyDeclineReason(wireValue: "not-a-reason") == nil,
            "an unrelated value reads as no header"
        )
    }

    /// 四档接收策略 × {空指纹, 未信任, 信任} 全组合的裁决矩阵：矩阵语义
    /// 与档位定义不变，三态输出替代既有 Bool?（declined 携带原因码）。
    private static func testIncomingAdmissionVerdict() throws {
        let matrix: [(policy: ReceivePolicy, fingerprint: String, isTrusted: Bool, expected: IncomingAdmission)] = [
            (.fullAccess, "", false, .accepted),
            (.fullAccess, "aabbcc", false, .accepted),
            (.fullAccess, "aabbcc", true, .accepted),
            (.off, "", false, .declined(.receivingOff)),
            (.off, "aabbcc", false, .declined(.receivingOff)),
            (.off, "aabbcc", true, .declined(.receivingOff)),
            (.trustedOnly, "", false, .declined(.untrusted)),
            (.trustedOnly, "aabbcc", false, .declined(.untrusted)),
            (.trustedOnly, "aabbcc", true, .accepted),
            (.ask, "", false, .needsConfirmation),
            (.ask, "aabbcc", false, .needsConfirmation),
            (.ask, "aabbcc", true, .accepted),
        ]
        for entry in matrix {
            try expect(
                IncomingAdmissionPolicy.verdict(
                    policy: entry.policy,
                    senderFingerprint: entry.fingerprint,
                    isTrusted: entry.isTrusted
                ) == entry.expected,
                "verdict matrix mismatch for \(entry.policy) with fingerprint '\(entry.fingerprint)' trusted=\(entry.isTrusted)"
            )
        }
    }

    /// 有原因优先落原因码、无原因回落既有 message 判定（指纹不匹配文
    /// 案仍命中）、原无原因形态保持等价。
    private static func testPeerRefusalFailureCodeWithDeclineReason() throws {
        try expect(
            PeerRefusal.failureCode(message: "Declined by recipient", declineReason: .untrusted)
                == PeerRefusal.untrustedCode,
            "a present decline reason must win over message wording"
        )
        try expect(
            PeerRefusal.failureCode(message: nil, declineReason: .receivingOff)
                == PeerRefusal.receivingOffCode,
            "a body-less refusal with a reason must carry the reason code"
        )
        try expect(
            PeerRefusal.failureCode(message: "The client certificate fingerprint does not match.", declineReason: .untrusted)
                == PeerRefusal.untrustedCode,
            "the decline reason outranks a fingerprint-mismatch message"
        )
        try expect(
            PeerRefusal.failureCode(message: "The client certificate fingerprint does not match.", declineReason: nil)
                == PeerRefusal.fingerprintMismatchCode,
            "a reason-less refusal must still classify by message wording"
        )
        try expect(
            PeerRefusal.failureCode(message: "Declined by recipient", declineReason: nil)
                == PeerRefusal.declinedCode,
            "a reason-less ordinary decline keeps its plain decline code"
        )
        try expect(
            PeerRefusal.failureCode(message: nil, declineReason: nil) == PeerRefusal.declinedCode,
            "a fully unspecified refusal stays a plain decline"
        )
        try expect(
            PeerRefusal.failureCode(message: "Declined by recipient") == PeerRefusal.declinedCode,
            "the message-only entry point keeps its existing behavior"
        )
        try expect(
            PeerRefusal.untrustedCode == "peer_declined_untrusted",
            "the untrusted failure code must be pinned to its literal"
        )
        try expect(
            PeerRefusal.receivingOffCode == "peer_declined_receiving_off",
            "the receiving-off failure code must be pinned to its literal"
        )
    }

    /// 两新失败码到发送端引导文案键的归类（含裸字符串字面量钉住），
    /// 既有码归类不受影响。
    private static func testFailureReasonPresentationPolicyDecline() throws {
        try expect(
            FailureReasonPresentation.messageKey(code: PeerRefusal.untrustedCode, message: nil)
                == FailureReasonPresentation.untrustedKey,
            "an untrusted refusal must map to the trusted-devices guidance phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: PeerRefusal.receivingOffCode, message: nil)
                == FailureReasonPresentation.receivingOffKey,
            "a receiving-off refusal must map to the receiving-turned-off guidance phrase"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "peer_declined_untrusted", message: nil)
                == FailureReasonPresentation.untrustedKey,
            "the persisted untrusted failure code must map by its literal value"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: "peer_declined_receiving_off", message: nil)
                == FailureReasonPresentation.receivingOffKey,
            "the persisted receiving-off failure code must map by its literal value"
        )
        try expect(
            FailureReasonPresentation.messageKey(code: PeerRefusal.declinedCode, message: nil)
                == FailureReasonPresentation.declinedKey,
            "the generic declined code must keep its existing phrase"
        )
    }

    /// 策略拒绝通知节流：同键（归一化指纹+原因）600 秒窗内只通知一次
    /// （恰 600 秒边界放行、含等号）、跨窗再放行、异原因独立计数、空
    /// 指纹哨兵键、门控关闭不记账、字典上限 256 淘汰最旧键。
    private static func testPolicyDeclineNoticeThrottle() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        var throttle = PolicyDeclineNoticeThrottle()
        try expect(
            throttle.shouldNotify(fingerprint: "aabbcc", reason: .untrusted, notificationsEnabled: true, now: start),
            "the first refusal for a key must notify"
        )
        try expect(
            !throttle.shouldNotify(fingerprint: "aabbcc", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(599)),
            "a second refusal within the window must be suppressed"
        )
        try expect(
            throttle.shouldNotify(fingerprint: "aabbcc", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(600)),
            "a refusal exactly 600 seconds after the last notice must notify"
        )
        try expect(
            !throttle.shouldNotify(fingerprint: "aabbcc", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(600).addingTimeInterval(1)),
            "the window restarts from the latest notice"
        )
        try expect(
            throttle.shouldNotify(fingerprint: "aabbcc", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(2_000)),
            "a refusal past the window must notify again"
        )

        // 异原因独立计数：同一指纹的另一原因首见即放行。
        try expect(
            throttle.shouldNotify(fingerprint: "aabbcc", reason: .receivingOff, notificationsEnabled: true, now: start.addingTimeInterval(2_001)),
            "a different reason counts on its own key"
        )
        try expect(
            !throttle.shouldNotify(fingerprint: "aabbcc", reason: .receivingOff, notificationsEnabled: true, now: start.addingTimeInterval(2_002)),
            "the second reason must be throttled independently"
        )

        // 空指纹哨兵键：空串与纯空白归一化后同键。
        try expect(
            throttle.shouldNotify(fingerprint: "", reason: .untrusted, notificationsEnabled: true, now: start),
            "an empty fingerprint must notify through the sentinel key"
        )
        try expect(
            !throttle.shouldNotify(fingerprint: "   ", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(1)),
            "a blank fingerprint shares the sentinel key with the empty one"
        )

        // 门控关闭不记账：关闭期不占用通知名额，重开后首见即放行。
        try expect(
            !throttle.shouldNotify(fingerprint: "112233", reason: .untrusted, notificationsEnabled: false, now: start),
            "a gated-off call must not notify"
        )
        try expect(
            throttle.shouldNotify(fingerprint: "112233", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(1)),
            "a gated-off call must not consume the window slot"
        )

        // 字典上限 256：写入 256 个键后，第 257 个键写入时淘汰最旧键；
        // 被淘汰键的窗内状态随之消失（再查即放行），最新键仍受窗约束。
        var capped = PolicyDeclineNoticeThrottle()
        capped.shouldNotify(fingerprint: "000001", reason: .untrusted, notificationsEnabled: true, now: start)
        for index in 2...256 {
            try expect(
                capped.shouldNotify(
                    fingerprint: String(format: "%06d", index),
                    reason: .untrusted,
                    notificationsEnabled: true,
                    now: start
                ),
                "key \(index) within the cap must notify"
            )
        }
        try expect(
            !capped.shouldNotify(fingerprint: "000001", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(1)),
            "the oldest key must still be tracked before the cap overflows"
        )
        try expect(
            capped.shouldNotify(fingerprint: "000257", reason: .untrusted, notificationsEnabled: true, now: start),
            "a key beyond the cap must notify"
        )
        try expect(
            capped.shouldNotify(fingerprint: "000001", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(2)),
            "the overflow must evict the oldest key so its window state is gone"
        )
        try expect(
            !capped.shouldNotify(fingerprint: "000256", reason: .untrusted, notificationsEnabled: true, now: start.addingTimeInterval(3)),
            "the most recent keys must keep their window state"
        )

        // 过期键在访问时惰性清理：单键窗口过期后放行（前文已证），此处
        // 验证淘汰判定与过期判定同边界（≥ 600 秒）。
        var stale = PolicyDeclineNoticeThrottle()
        stale.shouldNotify(fingerprint: "abcdef", reason: .receivingOff, notificationsEnabled: true, now: start)
        try expect(
            stale.shouldNotify(fingerprint: "abcdef", reason: .receivingOff, notificationsEnabled: true, now: start.addingTimeInterval(599.9)) == false,
            "just inside the window stays suppressed"
        )
        try expect(
            stale.shouldNotify(fingerprint: "abcdef", reason: .receivingOff, notificationsEnabled: true, now: start.addingTimeInterval(600)),
            "at the 600-second boundary the key is expired and notifies"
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
