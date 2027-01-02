import AirLaneRuntimeCore
import Foundation
import UniformTypeIdentifiers

/// 会话级 PIN 策略：`.prompt`（默认）在接收端 401 时弹 `onPinRequired`
/// 重试一次；`.failFast` 不弹窗直接失败（多选批次零弹窗语义，失败归类
/// 走既有 401→`pin_rejected` 路径）；`.silent` 无人值守链路（自动剪贴
/// 板/截图同步）——401 先作废记忆后不弹窗静默失败，失败归类同
/// `pin_rejected`，由调用侧以单次去抖通知提示。
enum PinPromptPolicy: String, Sendable {
    case prompt
    case failFast
    case silent
}

/// submit 返回值（ticket）与执行单元启动之间的会合点：单元内部需要
/// ticket 注册取消句柄，而 ticket 由 submit 返回侧写入。submit 必然
/// 返回（入队/启动后即返回），等待方不会悬挂。
private final class QueueTicketSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var ticket: OutboundQueueTicket?
    private var waiters: [CheckedContinuation<OutboundQueueTicket, Never>] = []

    func fill(_ ticket: OutboundQueueTicket) {
        lock.lock()
        self.ticket = ticket
        let resumed = waiters
        waiters = []
        lock.unlock()
        resumed.forEach { $0.resume(returning: ticket) }
    }

    func awaitTicket() async -> OutboundQueueTicket {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let ticket {
                lock.unlock()
                continuation.resume(returning: ticket)
                return
            }
            waiters.append(continuation)
            lock.unlock()
        }
    }
}

actor FileSender {
    private struct SendContext: Sendable {
        let files: [String: FileDto]
        let fileURLs: [String: URL]
        let historySourceURLs: [String: URL]
        let temporaryURLs: [URL]
        let securityScopedURLs: [URL]
        let source: TransferSource
        /// 批代 token：dropZone 批次会话由发送入口透传当前批 UUID；重试
        /// 与批外路径不带（nil）——批外 dropZone 会话（控制台重试）凭
        /// nil 自然排除出批，面板挂点按 token 匹配当前批判会话归属。
        let batchScope: UUID?
        let previewText: String?
        let retrySpec: TransferRetrySpec?
        var pinPolicy: PinPromptPolicy = .prompt
    }

    private struct RemoteSession: Sendable {
        let sessionID: String
        let device: Device
        let scheme: String
    }

    private struct ActiveTransfer {
        var sessions: [ObjectIdentifier: URLSession] = [:]
        var remoteSession: RemoteSession?
        var accepted = false
        var cancelled = false
        let source: TransferSource
        /// 会话构造时的批代 token（SendContext.batchScope 透传）：批次
        /// 取消按它圈定批内会话，生命周期回调按它判会话归属当前批。
        let batchScope: UUID?
        let startedAt: Date
        let ticketSlot: QueueTicketSlot
        let temporaryURLs: [URL]
        let securityScopedURLs: [URL]
    }

    private struct HTTPResult: Sendable {
        let statusCode: Int
        let body: Data
        /// 响应头（头名小写折叠）：403 策略拒绝标记等结构化元数据经
        /// `HTTPURLResponse.allHeaderFields` 折叠而来。
        let headers: [String: String]

        init(statusCode: Int, body: Data, headers: [String: String] = [:]) {
            self.statusCode = statusCode
            self.body = body
            self.headers = headers
        }
    }

    private enum SenderError: LocalizedError, Sendable {
        case invalidURL
        case noFiles
        case declined(Int, String?, PolicyDeclineReason?)
        case pinRejected
        case unexpectedStatus(Int, String)
        case malformedResponse(String)
        case targetOffline

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "The peer address is invalid"
            case .noFiles:
                return "No readable files were selected"
            case let .declined(_, message, _):
                return message.map { "The receiver declined the transfer: \($0)" }
                    ?? "The receiver declined the transfer"
            case .pinRejected:
                return "The receiver rejected the PIN"
            case let .unexpectedStatus(status, body):
                return body.isEmpty ? "The receiver returned HTTP \(status)" : "HTTP \(status): \(body)"
            case let .malformedResponse(message):
                return message
            case .targetOffline:
                return "The target device is offline"
            }
        }
    }

    /// 对端可见的本机设备名（prepare-upload 请求 info 的 alias 字段——
    /// 协议自由取值字段）：装配层注入（配置自别名>电脑名），设置窗改名
    /// 经 `setAlias` 即时生效。
    private var alias: String
    private let deviceModel = "macOS"
    private let deviceType = DeviceType.desktop
    private let myFingerprint: String
    private let localProtocol: ProtocolType
    private let transferCoordinator: TransferCoordinator
    private let artifactStore: TransferArtifactStore?
    private let appVersion: String
    private let queue: OutboundTransferQueue

    private var activeTransfers: [UUID: ActiveTransfer] = [:]
    private var activeTransferOrder: [UUID] = []
    /// 队列桥接的调用方 continuation：独立于 activeTransfers 管理，因为
    /// 单元收尾的 cleanup 会先移除 activeTransfers，恢复必须在其后仍可达。
    private var resultContinuations: [UUID: CheckedContinuation<UUID, Error>] = [:]
    private var clientCredential: URLCredential?

    private var onAccepted: (@Sendable (UUID, TransferSource, UUID?) -> Void)?
    private var onCancelled: (@Sendable (UUID, TransferSource, UUID?) -> Void)?

    /// A peer that gated prepare-upload behind a PIN answers 401. The sender
    /// asks the UI layer for the PIN (device alias and fingerprint in, PIN and
    /// a remember choice out; nil means the user abandoned the prompt) and
    /// retries the request once with ?pin=. The remember flag is honored by
    /// this actor alone — the UI layer never touches the pin store.
    private var onPinRequired: (@Sendable (String, String, Bool) async -> (String?, Bool))?

    /// 对端 PIN 记忆存储（设备级，按指纹存）：装配侧经 `setPeerPinStore`
    /// 注入——网络栈重建逐次重注，store 本体是 App 级单例不随重建销毁。
    /// 记忆命中则首发即带 `?pin=`；401 到达先无条件作废记忆再按策略分
    /// 流。PIN 值永不入日志。
    private var peerPinStore: PeerPinStoring?

    /// 记忆落库通知（携带指纹，永不携带 PIN 值）：重试成功且勾选记住
    /// 的保存落地后触发一次，供装配侧即时刷新管理面（Trusted Devices
    /// 页 Remembered PINs 分区），无需等设置窗失焦再聚焦。
    private var onPeerPinRemembered: (@Sendable (String) -> Void)?

    /// 出队目标在场复查（装配层注入）：执行单元出队启动时核对目标是否
    /// 仍在发现注册表——排队等待期间目标离线过期被清理时，出队即快速
    /// 失败（`.targetOffline`），不做注定落空的连接尝试。nil＝不复查
    /// （直连构造的既有路径与自检零改动）。判据只看注册表在场不看
    /// lastSeen 在线窗：陈旧但仍在册的目标（手动对端、未再广播的对端）
    /// 照常尝试连接，不误杀。
    private let targetPresenceChecker: (@Sendable (Device) async -> Bool)?

    init(
        fingerprint: String,
        alias: String? = nil,
        localProtocol: ProtocolType = .https,
        transferCoordinator: TransferCoordinator = TransferCoordinator(),
        artifactStore: TransferArtifactStore? = nil,
        queue: OutboundTransferQueue = OutboundTransferQueue(),
        targetPresenceChecker: (@Sendable (Device) async -> Bool)? = nil
    ) {
        self.myFingerprint = fingerprint
        self.alias = alias ?? Host.current().localizedName ?? "AirLane"
        self.localProtocol = localProtocol
        self.transferCoordinator = transferCoordinator
        self.artifactStore = artifactStore
        self.queue = queue
        self.targetPresenceChecker = targetPresenceChecker
        self.appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    /// 本机设备名更新（设置窗改名路径）：后续发送请求的 info 即携带新
    /// 值。
    func setAlias(_ newAlias: String) {
        let trimmed = newAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        alias = trimmed
    }

    /// 进度消费走 RuntimeEventHub 事件驱动（transferChanged 按 ID 路
    /// 由），不设进度单回调——单回调在多会话批次下后设者覆盖前者（互
    /// 串缺陷），且除 dropZone 外无其他进度消费方。
    /// onAccepted/onCancelled 生命周期回调携带会话 ID、
    /// source（会话构造时的 SendContext.source）与批代 token
    /// （ActiveTransfer.batchScope）：归属身份由回调同步自带，消费方按
    /// 「source 为 dropZone 且 token 匹配当前批」判定路由（didPerformDrop
    /// 的会话相位与取消呈现按 dropZone 归属判归属），不依赖
    /// transferChanged 事件的消费时序——事件桥与回调通道无共享 FIFO，集
    /// 合成员判据在事件消费延迟时会静默漏判。token 在回调发起时随会话数
    /// 据捕获（排队取消回调晚于 cleanup 仍可达），批外 dropZone 会话
    /// （控制台重试，token 为 nil）凭 token 不匹配自然排除。
    func setOnAccepted(_ callback: @escaping @Sendable (UUID, TransferSource, UUID?) -> Void) {
        onAccepted = callback
    }

    func setOnCancelled(_ callback: @escaping @Sendable (UUID, TransferSource, UUID?) -> Void) {
        onCancelled = callback
    }

    func setOnPinRequired(_ callback: (@Sendable (String, String, Bool) async -> (String?, Bool))?) {
        onPinRequired = callback
    }

    /// 注入对端 PIN 记忆存储：网络栈重建后随 `setOnPinRequired` 同点位
    /// 逐次注入（store 为 App 级单例，生命周期跨重建）。
    func setPeerPinStore(_ store: PeerPinStoring?) {
        peerPinStore = store
    }

    /// 注入记忆落库通知回调（网络栈重建逐次重注，与 store 注入同点位）。
    func setOnPeerPinRemembered(_ callback: (@Sendable (String) -> Void)?) {
        onPeerPinRemembered = callback
    }

    /// Outbound HTTPS identity: peers that request a client certificate
    /// during the TLS handshake receive this device credential; peers that
    /// never ask see no change.
    func setClientIdentity(_ credential: URLCredential?) {
        clientCredential = credential
    }

    @discardableResult
    func sendFiles(
        _ urls: [URL],
        to device: Device,
        source: TransferSource = .filePicker,
        pinPolicy: PinPromptPolicy = .prompt,
        batchScope: UUID? = nil
    ) async throws -> UUID {
        var context = try await prepareFileContext(urls: urls, source: source, batchScope: batchScope)
        context.pinPolicy = pinPolicy
        return try await send(context: context, to: device)
    }

    @discardableResult
    func sendData(
        _ data: Data,
        fileName: String,
        mimeType: String,
        previewText: String?,
        source: TransferSource,
        to device: Device,
        pinPolicy: PinPromptPolicy = .prompt,
        batchScope: UUID? = nil
    ) async throws -> UUID {
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-payload-\(UUID().uuidString)", isDirectory: false)
        try data.write(to: temporaryURL, options: .atomic)
        let fileID = UUID().uuidString
        let dto = FileDto(
            id: fileID,
            fileName: fileName,
            size: Int64(data.count),
            fileType: mimeType,
            sha256: nil,
            preview: previewText
        )
        let retrySpec = source == .clipboard
            ? TransferRetrySpec(targetID: device.id, source: source, textPayload: previewText)
            : nil
        var context = SendContext(
            files: [fileID: dto],
            fileURLs: [fileID: temporaryURL],
            historySourceURLs: [fileID: temporaryURL],
            temporaryURLs: [temporaryURL],
            securityScopedURLs: [],
            source: source,
            batchScope: batchScope,
            previewText: previewText,
            retrySpec: retrySpec
        )
        context.pinPolicy = pinPolicy
        return try await send(context: context, to: device)
    }

    /// Retry with retrySpec.source (including .dropZone): no batch token is
    /// carried on rebuild — a retried dropZone session is a batch-external
    /// session and is naturally excluded from membership judgments for the
    /// current drop batch.
    func retry(_ record: TransferRecord, to device: Device) async throws -> UUID {
        guard let retrySpec = record.retrySpec else {
            throw SenderError.malformedResponse("This transfer no longer has a retryable source")
        }
        if let text = retrySpec.textPayload {
            return try await sendData(
                Data(text.utf8),
                fileName: "clipboard.txt",
                mimeType: "text/plain",
                previewText: text,
                source: retrySpec.source,
                to: device
            )
        }
        let urls = retrySpec.sourcePaths.map { URL(fileURLWithPath: $0) }
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw SenderError.malformedResponse("One or more original files are no longer available")
        }
        return try await sendFiles(urls, to: device, source: retrySpec.source)
    }

    /// 无参取消（非批路径）：取消最近一笔在途会话，转发分档返回值；无
    /// 在途会话返回 `.unknown`（未知/已结束的凭据无从取消）。
    @discardableResult
    func cancelCurrentTransfer() async -> OutboundCancelOutcome {
        guard let transferID = activeTransferOrder.last else { return .unknown }
        return await cancelTransfer(transferID)
    }

    /// 批次取消：按批代 token 圈定批内全部活跃/排队会话逐笔取消——多
    /// 目标批的取消语义是整批收束，只取消最后一笔会留下其余挂起会话使
    /// 批次任务继续悬挂。逐会话走 cancelTransfer 同一分档路径（排队项
    /// 本地终态、执行中本地令牌+远端 cancel），幂等由各会话 cancelled
    /// 标记保证；批次归属圈定在调用时快照，取消推进中新建的会话不属
    /// 于本批（dropZone 批次重入已被上层拒绝）。
    func cancelBatchTransfers(scope: UUID) async {
        let batchTransferIDs = activeTransferOrder.filter { activeTransfers[$0]?.batchScope == scope }
        for transferID in batchTransferIDs {
            _ = await cancelTransfer(transferID)
        }
    }

    /// 会话批代 token 查询（事件桥消费）：transferChanged 事件不带 token，
    /// 新出现的 dropZone 出站会话是否入批由本查询判定——重试会话（nil）
    /// 与非当前批会话不入聚合集合。会话已收尾（activeTransfers 已清）返
    /// 回 nil，与批外会话同判：聚合只统计活跃会话，终态会话缺席无影响。
    func sessionBatchScope(of transferID: UUID) -> UUID? {
        activeTransfers[transferID]?.batchScope
    }

    /// 分档取消：队列内未启动（`queue.cancel` → `removedFromQueue`）→ 本地
    /// `finishCancelled`，不调 work、不发远端 cancel（协议语义：远端会话
    /// 不存在）；执行中 → 现行为（本地令牌 + URLSession invalidateAndCancel +
    /// `POST /cancel`）——队列侧取消句柄与这里的直调指向同一路径，幂等由
    /// `cancelled` 标记保证；已结束 → 终态已定，无事可做。分档结果外抛
    /// 供文案判据（`isQueuedCancellation`）；guard 失败路径
    /// （`activeTransfers` 无该 id）返回 `.unknown`——与「未知/已结束的
    /// 凭据无从取消」的分档语义对位。
    func cancelTransfer(_ transferID: UUID) async -> OutboundCancelOutcome {
        guard let active = activeTransfers[transferID] else { return .unknown }
        let ticket = await active.ticketSlot.awaitTicket()
        let outcome = await queue.cancel(ticket)
        switch outcome {
        case .removedFromQueue:
            await finishQueuedCancellation(transferID)
        case .forwardedCancel, .unknown:
            await performInFlightCancellation(transferID)
        }
        return outcome
    }

    /// 执行中取消的现行为路径（执行单元内注册的取消句柄指向这里）：
    /// 本地令牌 + 会话中断 + 远端 POST /cancel + 取消回调。
    private func performInFlightCancellation(_ transferID: UUID) async {
        guard var active = activeTransfers[transferID], !active.cancelled else { return }
        active.cancelled = true
        activeTransfers[transferID] = active
        _ = try? await transferCoordinator.requestCancellation(id: transferID)
        active.sessions.values.forEach { $0.invalidateAndCancel() }
        if let remoteSession = active.remoteSession {
            Task { [weak self] in
                await self?.sendRemoteCancellation(remoteSession)
            }
        }
        onCancelled?(transferID, active.source, active.batchScope)
    }

    /// 排队项取消：单元永不被执行，本地终态与资源清理（临时文件、安全
    /// 作用域）、调用方 continuation 以取消错误收尾。
    private func finishQueuedCancellation(_ transferID: UUID) async {
        guard let active = activeTransfers[transferID] else { return }
        _ = try? await transferCoordinator.requestCancellation(id: transferID)
        _ = try? await transferCoordinator.finishCancelled(id: transferID)
        for url in active.temporaryURLs {
            try? FileManager.default.removeItem(at: url)
        }
        active.securityScopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
        resumeResult(transferID, with: .failure(CancellationError()))
        cleanupTransfer(transferID)
        // active 绑定在 cleanup 前已捕获，source 与 batchScope 于会话数
        // 据移除后仍可达（查询式接口此时已返回 nil，token 随回调捕获是
        // 排队取消回调的可达性形态）。
        onCancelled?(transferID, active.source, active.batchScope)
    }

    private func setResultContinuation(
        _ transferID: UUID,
        _ continuation: CheckedContinuation<UUID, Error>
    ) {
        resultContinuations[transferID] = continuation
    }

    private func resumeResult(_ transferID: UUID, with result: Result<UUID, Error>) {
        let continuation = resultContinuations.removeValue(forKey: transferID)
        continuation?.resume(with: result)
    }

    /// 出站经队列：注册 TransferRecord（`queued`）后提交执行单元（席位满
    /// 时排队，FIFO）；单元内走既有发送流程（状态推进、终态、资源清理），
    /// 单元结束（返回或抛错）即出队。调用方经 continuation 桥拿到最终
    /// 会话 ID 或错误。
    private func send(context: SendContext, to device: Device) async throws -> UUID {
        guard !context.files.isEmpty else { throw SenderError.noFiles }
        let transferID = UUID()
        let historySourcePaths = await historySourcePaths(for: context, transferID: transferID)
        let coreFiles = context.files.values.map {
            TransferFileRecord(
                id: $0.id,
                name: $0.fileName,
                mimeType: $0.fileType,
                size: $0.size,
                sourcePath: historySourcePaths[$0.id]
            )
        }.sorted { $0.id < $1.id }
        // 会话记账（含批代 token）先于 register：transferChanged 首事件随
        // register 发布，事件桥的归属查询（sessionBatchScope）可在事件到
        // 达后的任意时点进入本 actor——记账先于首事件发布使查询必中，
        // 「查询先于记账」的入批竞态不存在。
        let ticketSlot = QueueTicketSlot()
        activeTransfers[transferID] = ActiveTransfer(
            source: context.source,
            batchScope: context.batchScope,
            startedAt: Date(),
            ticketSlot: ticketSlot,
            temporaryURLs: context.temporaryURLs,
            securityScopedURLs: context.securityScopedURLs
        )
        activeTransferOrder.append(transferID)
        await transferCoordinator.register(
            id: transferID,
            direction: .outgoing,
            source: context.source,
            peer: PeerIdentity(
                id: device.id,
                alias: device.alias,
                fingerprint: device.id,
                address: "\(device.ip):\(device.port)"
            ),
            files: coreFiles,
            status: .queued,
            previewText: context.previewText,
            retrySpec: context.retrySpec.map {
                TransferRetrySpec(
                    targetID: device.id,
                    source: $0.source,
                    sourcePaths: $0.sourcePaths,
                    textPayload: $0.textPayload
                )
            }
        )

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UUID, Error>) in
            setResultContinuation(transferID, continuation)
            Task {
                let ticket = await queue.submit {
                    await self.executeQueuedTransfer(
                        transferID: transferID,
                        context: context,
                        device: device,
                        ticketSlot: ticketSlot
                    )
                }
                ticketSlot.fill(ticket)
            }
        }
    }

    /// 执行单元体：单元启动即 inFlight，等待 ticket 就绪并注册取消句柄
    /// （指向现行为取消路径），随后走既有发送流程并恢复调用方。
    private func executeQueuedTransfer(
        transferID: UUID,
        context: SendContext,
        device: Device,
        ticketSlot: QueueTicketSlot
    ) async {
        let ticket = await ticketSlot.awaitTicket()
        await queue.registerCancelHandler(ticket) { [weak self] in
            await self?.performInFlightCancellation(transferID)
        }
        do {
            // 出队目标在场复查：排队等待期间目标从注册表消失（离线过期
            // 清理）时快速失败，`.queued` 直落 `.failed` 终态，不做注定
            // 落空的连接尝试——避免出站席位被必败单元占用拖慢队列推进。
            try await verifyTargetPresence(transferID: transferID, device: device)
            let sessionID = try await performTransferBody(
                transferID: transferID,
                context: context,
                device: device
            )
            resumeResult(transferID, with: .success(sessionID))
        } catch {
            resumeResult(transferID, with: .failure(error))
        }
    }

    /// 出队在场复查：注入了复查闭包且判定目标已不在注册表时，把仍处
    /// `.queued` 的记录直落失败终态（`.queued → .failed` 为合法迁移）
    /// 并抛 `.targetOffline`——错误经调用方既有失败路径恢复，记录侧
    /// 在此就地收口（performTransferBody 的失败收口在此之前不运行）。
    private func verifyTargetPresence(transferID: UUID, device: Device) async throws {
        guard let targetPresenceChecker else { return }
        let isPresent = await targetPresenceChecker(device)
        guard !isPresent else { return }
        _ = try? await transferCoordinator.finishFailed(
            id: transferID,
            code: Self.failureCode(from: SenderError.targetOffline),
            message: SenderError.targetOffline.localizedDescription,
            retryable: true
        )
        throw SenderError.targetOffline
    }

    private func performTransferBody(
        transferID: UUID,
        context: SendContext,
        device: Device
    ) async throws -> UUID {
        _ = try? await transferCoordinator.transition(id: transferID, to: .awaitingAcceptance)

        defer {
            for url in context.temporaryURLs {
                try? FileManager.default.removeItem(at: url)
            }
            context.securityScopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
            cleanupTransfer(transferID)
        }

        do {
            try await performDirectTransfer(
                transferID: transferID,
                context: context,
                device: device
            )

            _ = try await transferCoordinator.finishCompleted(id: transferID)
            return transferID
        } catch {
            if isCancellation(error, transferID: transferID) {
                _ = try? await transferCoordinator.finishCancelled(id: transferID)
                throw CancellationError()
            }
            if isDecline(error) {
                _ = try? await transferCoordinator.finishDeclined(
                    id: transferID,
                    code: declineFailureCode(for: error),
                    message: declineMessage(for: error) ?? "Declined by recipient"
                )
            } else {
                _ = try? await transferCoordinator.finishFailed(
                    id: transferID,
                    code: Self.failureCode(from: error),
                    message: error.localizedDescription,
                    retryable: Self.isRetryable(error)
                )
            }
            throw error
        }
    }

    private func historySourcePaths(
        for context: SendContext,
        transferID: UUID
    ) async -> [String: String] {
        var paths = context.historySourceURLs.mapValues(\.path)
        guard let artifactStore else { return paths }

        let temporaryPaths = Set(context.temporaryURLs.map { $0.standardizedFileURL.path })
        let candidates = context.historySourceURLs.compactMap { fileID, url -> TransferArtifactCandidate? in
            guard temporaryPaths.contains(url.standardizedFileURL.path),
                  let file = context.files[fileID] else { return nil }
            return TransferArtifactCandidate(
                fileID: fileID,
                fileName: file.fileName,
                sourceURL: url
            )
        }
        guard !candidates.isEmpty else { return paths }

        do {
            let preservedPaths = try await artifactStore.preserve(
                transferID: transferID,
                candidates: candidates
            )
            paths.merge(preservedPaths) { _, preserved in preserved }
        } catch {
            logTransfer("⚠️ Could not preserve transfer preview: \(error.localizedDescription)")
        }
        return paths
    }

    private func performDirectTransfer(
        transferID: UUID,
        context: SendContext,
        device: Device
    ) async throws {
        let scheme = device.https ? "https" : "http"
        let requestDTO = PrepareUploadRequestDto(
            info: RegisterDto(
                alias: alias,
                version: appVersion,
                deviceModel: deviceModel,
                deviceType: deviceType.rawValue,
                fingerprint: myFingerprint,
                macAddress: LocalNetworkIdentity.primaryHardwareAddress(),
                port: Int(NetworkPorts.transferPort),
                protocolType: localProtocol.rawValue,
                download: true
            ),
            files: context.files
        )
        let body = try JSONEncoder().encode(requestDTO)
        // 记忆命中才带 ?pin=：发出前查对端 PIN 记忆，读取失败或无记忆
        // 按无记忆发送（存储不可用时记忆整体降级），401 到达仍走下方
        // 策略分流。对端关 PIN 后 LocalSend 服务端忽略该参数，无害。
        let rememberedPin = await loadRememberedPin(for: device)
        var request = URLRequest(url: try prepareUploadURL(device: device, scheme: scheme, pin: rememberedPin))
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("LocalSend/\(appVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("close", forHTTPHeaderField: "Connection")

        var result = try await performWithOneRetry(
            transferID: transferID,
            request: request,
            device: device,
            timeout: 30
        )
        if result.statusCode == 401 {
            // 无条件作废先于策略 guard：带记忆 PIN 发送仍 401 即记忆已证
            // 伪，failFast/silent 同样作废（失败后指纹不再出现在记忆列
            // 表），prompt 场景随后的弹窗按重记路径走。删除幂等，失败
            // 只影响记忆残留（下次 401 会再作废一次收敛）。
            if let peerPinStore {
                try? await peerPinStore.deletePin(fingerprint: device.id)
            }
            // failFast/silent：不弹 PIN 直接失败，归类走既有
            // pin_rejected 路径（isPinRejection 涵盖 401），多选批次与
            // 无人值守链路零弹窗语义。
            guard context.pinPolicy == .prompt else {
                throw SenderError.pinRejected
            }
            let (submittedPin, rememberPin) = try await resolvePeerPin(
                device: device,
                isRepinning: rememberedPin != nil,
                rejectedBody: result.body
            )
            request.url = try prepareUploadURL(device: device, scheme: scheme, pin: submittedPin)
            result = try await performWithOneRetry(
                transferID: transferID,
                request: request,
                device: device,
                timeout: 30
            )
            if result.statusCode == 401 { throw SenderError.pinRejected }
            // 重试成功且勾选记住才存记忆（保存动作归属发送侧经 store
            // 完成，UI 层只回值）：保存失败仅意味着下次发送回到无记忆
            // 形态，不影响本次传输；日志只含失败原因不含 PIN 值。落库
            // 成功后经回调通知装配侧（管理面即时刷新）。
            if rememberPin, result.statusCode == 200 || result.statusCode == 204 {
                do {
                    try await peerPinStore?.savePin(fingerprint: device.id, pin: submittedPin)
                    onPeerPinRemembered?(device.id)
                } catch {
                    logTransfer("⚠️ Could not remember the PIN for \(device.alias) [\(device.id)]: \(error)")
                }
            }
        }
        if result.statusCode == 403 {
            let peerMessage = PeerRefusal.message(fromResponseBody: result.body)
            // 策略拒绝标记头宽容解析（修剪空白→小写→全字匹配）：读到
            // 标记按原因落码走引导文案，读不到（ask 手点拒绝、官方
            // LocalSend、旧版对端）维持通用拒绝归类。
            let declineReason = PolicyDeclineReason(
                wireValue: result.headers[PolicyDeclineReason.headerName.lowercased()]
            )
            logTransfer("🚫 [FileSender] Peer \(device.alias) answered HTTP 403\(peerMessage.map { ": \($0)" } ?? "")\(declineReason.map { " (policy: \($0.rawValue))" } ?? "")")
            throw SenderError.declined(result.statusCode, peerMessage, declineReason)
        }
        guard result.statusCode == 200 || result.statusCode == 204 else {
            throw SenderError.unexpectedStatus(
                result.statusCode,
                String(data: result.body, encoding: .utf8) ?? ""
            )
        }

        await markAccepted(transferID)
        if result.statusCode == 204 { return }

        let response: PrepareUploadResponseDto
        do {
            response = try JSONDecoder().decode(PrepareUploadResponseDto.self, from: result.body)
        } catch {
            throw SenderError.malformedResponse("The receiver returned an invalid prepare response")
        }
        guard Set(response.files.keys) == Set(context.files.keys) else {
            throw SenderError.malformedResponse("The receiver did not return an upload token for every file")
        }
        setRemoteSession(
            RemoteSession(sessionID: response.sessionId, device: device, scheme: scheme),
            transferID: transferID
        )

        let entries = response.files.sorted { $0.key < $1.key }
        try await withThrowingTaskGroup(of: Void.self) { group in
            var iterator = entries.makeIterator()
            for _ in 0..<min(3, entries.count) {
                if let entry = iterator.next() {
                    group.addTask { try await self.upload(entry, transferID: transferID, context: context, device: device, scheme: scheme, sessionID: response.sessionId) }
                }
            }
            while try await group.next() != nil {
                if let entry = iterator.next() {
                    group.addTask { try await self.upload(entry, transferID: transferID, context: context, device: device, scheme: scheme, sessionID: response.sessionId) }
                }
            }
        }
    }

    private func prepareUploadURL(device: Device, scheme: String, pin: String? = nil) throws -> URL {
        var components = URLComponents(
            url: try endpointURL(device: device, scheme: scheme, path: "/api/localsend/v2/prepare-upload"),
            resolvingAgainstBaseURL: false
        )!
        if let pin, !pin.isEmpty {
            components.queryItems = [URLQueryItem(name: "pin", value: pin)]
        }
        guard let url = components.url else { throw SenderError.invalidURL }
        return url
    }

    /// The receiver answered prepare-upload with 401. Ask the UI layer for
    /// the PIN and retry once with ?pin= — a PIN the receiver still rejects
    /// becomes .pinRejected, while an abandoned prompt cancels the transfer
    /// (memory stays empty; the next send repeats the no-memory flow).
    /// `isRepinning` marks the repin scenario — the first request carried a
    /// remembered PIN the receiver rejected, and the memory is already
    /// invalidated by the caller — so the prompt presents the replacement
    /// wording. The returned remember flag is honored by the caller (the
    /// store save lives there), never by the UI layer.
    private func resolvePeerPin(
        device: Device,
        isRepinning: Bool,
        rejectedBody: Data
    ) async throws -> (pin: String, remember: Bool) {
        guard let requestPin = onPinRequired else {
            throw SenderError.unexpectedStatus(401, String(data: rejectedBody, encoding: .utf8) ?? "")
        }
        let (rawPin, remember) = await requestPin(device.alias, device.id, isRepinning)
        guard let submittedPin = rawPin,
              !submittedPin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CancellationError()
        }
        return (submittedPin.trimmingCharacters(in: .whitespacesAndNewlines), remember)
    }

    /// 读取对端 PIN 记忆：抛错按无记忆处理（存储不可用时记忆整体降
    /// 级——发送照常进行，401 仍走策略分流），日志只含失败原因不含
    /// PIN 值。
    private func loadRememberedPin(for device: Device) async -> String? {
        guard let peerPinStore else { return nil }
        do {
            return try await peerPinStore.loadPin(fingerprint: device.id)
        } catch {
            logTransfer("⚠️ Could not read the remembered PIN for \(device.alias) [\(device.id)]: \(error)")
            return nil
        }
    }

    private func upload(
        _ entry: (key: String, value: String),
        transferID: UUID,
        context: SendContext,
        device: Device,
        scheme: String,
        sessionID: String
    ) async throws {
        guard let file = context.files[entry.key], let fileURL = context.fileURLs[entry.key] else {
            throw SenderError.malformedResponse("A prepared file is no longer available")
        }
        try checkCancellation(transferID)
        var components = URLComponents(
            url: try endpointURL(device: device, scheme: scheme, path: "/api/localsend/v2/upload"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "sessionId", value: sessionID),
            URLQueryItem(name: "fileId", value: entry.key),
            URLQueryItem(name: "token", value: entry.value),
        ]
        guard let uploadURL = components.url else { throw SenderError.invalidURL }
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        request.timeoutInterval = max(180, Double(file.size) / 1_000_000)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("LocalSend/\(appVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("close", forHTTPHeaderField: "Connection")

        let result = try await performUpload(
            transferID: transferID,
            fileID: file.id,
            size: file.size,
            request: request,
            fileURL: fileURL,
            device: device
        )
        guard 200..<300 ~= result.statusCode else {
            throw SenderError.unexpectedStatus(
                result.statusCode,
                String(data: result.body, encoding: .utf8) ?? ""
            )
        }
        await reportProgress(transferID: transferID, fileID: file.id, bytes: file.size, force: true)
    }

    private func performWithOneRetry(
        transferID: UUID,
        request: URLRequest,
        device: Device,
        timeout: TimeInterval
    ) async throws -> HTTPResult {
        var lastError: Error?
        for attempt in 1...2 {
            try checkCancellation(transferID)
            do {
                return try await performRequest(
                    transferID: transferID,
                    request: request,
                    device: device,
                    timeout: timeout
                )
            } catch {
                lastError = error
                guard attempt == 1, Self.isRetryable(error), !Self.isCertificateFailure(error) else { throw error }
                try await Task.sleep(nanoseconds: 350_000_000)
            }
        }
        throw lastError ?? SenderError.malformedResponse("The request failed")
    }

    private func performRequest(
        transferID: UUID,
        request: URLRequest,
        device: Device,
        timeout: TimeInterval
    ) async throws -> HTTPResult {
        let delegate = SessionDelegate(
            expectedFingerprint: device.https ? device.id : nil,
            host: device.ip,
            clientCredential: clientCredential
        )
        let session = makeSession(delegate: delegate, timeout: timeout)
        try register(session: session, transferID: transferID)
        defer {
            unregister(session: session, transferID: transferID)
            session.finishTasksAndInvalidate()
        }
        let (data, response) = try await session.data(for: request)
        return HTTPResult(
            statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1,
            body: data,
            headers: Self.foldedHeaderFields(of: response as? HTTPURLResponse)
        )
    }

    private func performUpload(
        transferID: UUID,
        fileID: String,
        size: Int64,
        request: URLRequest,
        fileURL: URL,
        device: Device
    ) async throws -> HTTPResult {
        let delegate = SessionDelegate(
            expectedFingerprint: device.https ? device.id : nil,
            host: device.ip,
            onProgress: { [weak self] _, sent, _ in
                Task {
                    await self?.reportProgress(
                        transferID: transferID,
                        fileID: fileID,
                        bytes: min(size, sent),
                        force: false
                    )
                }
            },
            clientCredential: clientCredential
        )
        let session = makeSession(delegate: delegate, timeout: request.timeoutInterval)
        try register(session: session, transferID: transferID)
        defer {
            unregister(session: session, transferID: transferID)
            session.finishTasksAndInvalidate()
        }
        let (data, response) = try await session.upload(for: request, fromFile: fileURL)
        return HTTPResult(
            statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1,
            body: data,
            headers: Self.foldedHeaderFields(of: response as? HTTPURLResponse)
        )
    }

    /// 响应头折叠（头名小写）：`allHeaderFields` 的键大小写不定，
    /// 统一小写后按头名取值，避免对端大小写差异把可识别的拒绝降级成
    /// 通用文案。
    private static func foldedHeaderFields(of response: HTTPURLResponse?) -> [String: String] {
        guard let response else { return [:] }
        var folded: [String: String] = [:]
        for (name, value) in response.allHeaderFields {
            guard let name = name as? String, let value = value as? String else { continue }
            folded[name.lowercased()] = value
        }
        return folded
    }

    private func makeSession(delegate: SessionDelegate, timeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.waitsForConnectivity = false
        configuration.httpShouldUsePipelining = false
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    private func endpointURL(device: Device, scheme: String, path: String) throws -> URL {
        let host = device.ip.contains(":") && !device.ip.hasPrefix("[") ? "[\(device.ip)]" : device.ip
        guard let url = URL(string: "\(scheme)://\(host):\(device.port)\(path)") else {
            throw SenderError.invalidURL
        }
        return url
    }

    private func markAccepted(_ transferID: UUID) async {
        guard var active = activeTransfers[transferID], !active.accepted else { return }
        active.accepted = true
        activeTransfers[transferID] = active
        if let record = await transferCoordinator.record(id: transferID), record.status == .awaitingAcceptance {
            _ = try? await transferCoordinator.transition(id: transferID, to: .preparing)
        }
        onAccepted?(transferID, active.source, active.batchScope)
    }

    private func reportProgress(
        transferID: UUID,
        fileID: String,
        bytes: Int64,
        force: Bool
    ) async {
        guard activeTransfers[transferID] != nil else { return }
        // 进度事件的消费统一走 RuntimeEventHub（transferChanged，节流发
        // 布），无单回调旁路。
        _ = try? await transferCoordinator.updateFileProgress(
            transferID: transferID,
            fileID: fileID,
            transferredBytes: bytes,
            forceEvent: force
        )
    }

    private func register(session: URLSession, transferID: UUID) throws {
        try checkCancellation(transferID)
        guard var active = activeTransfers[transferID] else { throw CancellationError() }
        active.sessions[ObjectIdentifier(session)] = session
        activeTransfers[transferID] = active
    }

    private func unregister(session: URLSession, transferID: UUID) {
        guard var active = activeTransfers[transferID] else { return }
        active.sessions.removeValue(forKey: ObjectIdentifier(session))
        activeTransfers[transferID] = active
    }

    private func setRemoteSession(_ remoteSession: RemoteSession, transferID: UUID) {
        guard var active = activeTransfers[transferID] else { return }
        active.remoteSession = remoteSession
        activeTransfers[transferID] = active
    }

    private func cleanupTransfer(_ transferID: UUID) {
        activeTransfers.removeValue(forKey: transferID)
        activeTransferOrder.removeAll { $0 == transferID }
    }

    private func checkCancellation(_ transferID: UUID) throws {
        guard let active = activeTransfers[transferID], !active.cancelled else { throw CancellationError() }
    }

    private func isCancellation(_ error: Error, transferID: UUID) -> Bool {
        error is CancellationError
            || (error as NSError).code == NSURLErrorCancelled
            || activeTransfers[transferID]?.cancelled == true
            || activeTransfers[transferID] == nil
    }

    private func isDecline(_ error: Error) -> Bool {
        if case SenderError.declined = error { return true }
        return false
    }

    /// A 403 answer is persisted with its distinct cause — the peer's policy
    /// decline marker first, a client-identity rejection second — so history
    /// reflects what the peer actually refused.
    private func declineFailureCode(for error: Error) -> String {
        if case let SenderError.declined(_, message, declineReason) = error {
            return PeerRefusal.failureCode(message: message, declineReason: declineReason)
        }
        return PeerRefusal.declinedCode
    }

    private func declineMessage(for error: Error) -> String? {
        if case let SenderError.declined(_, message, _) = error { return message }
        return nil
    }

    /// A PIN rejection is the receiver's deliberate answer, not a connectivity
    /// failure — the sender must not route around the peer's PIN gate.
    /// Exposed for consumers and self-tests that only see the Error value.
    static func isPinRejection(_ error: Error) -> Bool {
        if case SenderError.pinRejected = error { return true }
        if case let SenderError.unexpectedStatus(status, _) = error, status == 401 { return true }
        return false
    }

    private static func isCertificateFailure(_ error: Error) -> Bool {
        let code = (error as NSError).code
        return [
            NSURLErrorServerCertificateUntrusted,
            NSURLErrorServerCertificateHasBadDate,
            NSURLErrorServerCertificateNotYetValid,
            NSURLErrorServerCertificateHasUnknownRoot,
            NSURLErrorClientCertificateRejected,
        ].contains(code)
    }

    private static func isRetryable(_ error: Error) -> Bool {
        // 出队在场复查的快速失败与连接超时同属「目标暂不可达」：设备回
        // 网后重试有意义，失败记录保持可重试形态。
        if case SenderError.targetOffline = error { return true }
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else {
            return false
        }
        return [
            NSURLErrorTimedOut,
            NSURLErrorCannotConnectToHost,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorNotConnectedToInternet,
            NSURLErrorCannotFindHost,
        ].contains(nsError.code)
    }

    /// Persisted failure code for a send attempt — the same code transfer
    /// history stores, exposed so notification surfaces can present a
    /// readable cause instead of the raw error text. A 403 refusal
    /// classifies by the peer's policy decline marker first, then by its
    /// message wording, so notifications and history agree on the cause.
    static func failureCode(from error: Error) -> String {
        if isCertificateFailure(error) { return "certificate_mismatch" }
        if Self.isPinRejection(error) { return "pin_rejected" }
        if isRetryable(error) { return "network_unavailable" }
        if case SenderError.malformedResponse = error { return "invalid_peer_response" }
        if case let SenderError.declined(_, message, declineReason) = error {
            return PeerRefusal.failureCode(message: message, declineReason: declineReason)
        }
        return "send_failed"
    }

    private func sendRemoteCancellation(_ remote: RemoteSession) async {
        do {
            var components = URLComponents(
                url: try endpointURL(device: remote.device, scheme: remote.scheme, path: "/api/localsend/v2/cancel"),
                resolvingAgainstBaseURL: false
            )!
            components.queryItems = [URLQueryItem(name: "sessionId", value: remote.sessionID)]
            guard let url = components.url else { return }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 4
            request.setValue("0", forHTTPHeaderField: "Content-Length")
            let delegate = SessionDelegate(
                expectedFingerprint: remote.device.https ? remote.device.id : nil,
                host: remote.device.ip,
                clientCredential: clientCredential
            )
            let session = makeSession(delegate: delegate, timeout: 4)
            defer { session.finishTasksAndInvalidate() }
            _ = try await session.data(for: request)
        } catch {
            logTransfer("⚠️ Could not notify peer about cancellation: \(error.localizedDescription)")
        }
    }

    private func prepareFileContext(
        urls: [URL],
        source: TransferSource,
        batchScope: UUID?
    ) async throws -> SendContext {
        guard !urls.isEmpty, urls.count <= 512 else { throw SenderError.noFiles }
        var files: [String: FileDto] = [:]
        var fileURLs: [String: URL] = [:]
        var historySourceURLs: [String: URL] = [:]
        var temporaryURLs: [URL] = []
        var securityScopedURLs: [URL] = []

        do {
            for sourceURL in urls {
                if sourceURL.startAccessingSecurityScopedResource() {
                    securityScopedURLs.append(sourceURL)
                }
                let values = try sourceURL.resourceValues(forKeys: [.isDirectoryKey])
                let finalURL: URL
                if values.isDirectory == true {
                    finalURL = try await Self.archiveDirectory(sourceURL)
                    temporaryURLs.append(finalURL)
                } else {
                    finalURL = sourceURL
                }

                let finalValues = try finalURL.resourceValues(forKeys: [.fileSizeKey, .nameKey, .contentTypeKey])
                let fileID = UUID().uuidString
                let fileName = finalValues.name ?? finalURL.lastPathComponent
                let mimeType = finalURL.pathExtension.lowercased() == "zip"
                    ? "application/zip"
                    : (finalValues.contentType?.preferredMIMEType ?? "application/octet-stream")
                let file = FileDto(
                    id: fileID,
                    fileName: fileName,
                    size: Int64(finalValues.fileSize ?? 0),
                    fileType: mimeType,
                    sha256: nil,
                    preview: nil
                )
                files[fileID] = file
                fileURLs[fileID] = finalURL
                historySourceURLs[fileID] = sourceURL
            }
        } catch {
            temporaryURLs.forEach { try? FileManager.default.removeItem(at: $0) }
            securityScopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
            throw error
        }

        let retrySpec = TransferRetrySpec(
            targetID: "",
            source: source,
            sourcePaths: urls.map(\.path)
        )
        return SendContext(
            files: files,
            fileURLs: fileURLs,
            historySourceURLs: historySourceURLs,
            temporaryURLs: temporaryURLs,
            securityScopedURLs: securityScopedURLs,
            source: source,
            batchScope: batchScope,
            previewText: nil,
            retrySpec: retrySpec
        )
    }

    nonisolated private static func archiveDirectory(_ sourceURL: URL) async throws -> URL {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(sourceURL.lastPathComponent)-\(UUID().uuidString).zip")
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", sourceURL.path, destination.path]
            let errorPipe = Pipe()
            process.standardError = errorPipe
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let message = String(data: data, encoding: .utf8) ?? "Directory archive failed"
                throw SenderError.malformedResponse(message)
            }
            return destination
        }.value
    }
}
