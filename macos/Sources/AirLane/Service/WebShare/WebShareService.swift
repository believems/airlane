import Foundation

/// Host-side state of a browser share link: offered files, browser sessions
/// awaiting a decision, the PIN gate with its attempt lockout, and the
/// auto-accept preference. All transitions notify `onStateChanged` so the
/// menu bar and settings window can refresh their request cards.
actor WebShareService {
    /// PIN gate contract: three consecutive wrong attempts lock the remote
    /// address out for the cooldown window (mirrors the reference values).
    nonisolated static let maximumPinAttempts = 3
    nonisolated static let pinLockoutDuration: TimeInterval = 60
    /// How long a browser waits for the host's accept/decline decision
    /// before the request times out and is declined.
    nonisolated static let decisionTimeout: TimeInterval = 120

    private struct OfferedFile {
        let file: WebShareFile
        let url: URL
    }

    private struct PinAttempts {
        var count: Int = 0
        var lockedUntil: Date? = nil
    }

    /// One-shot boolean signal equivalent to the reference implementation's
    /// TaskCompletionSource: waiters park until the host decides (or the
    /// session is cancelled, which decides `false`).
    final class DecisionWaiter: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Bool?
        private var waiters: [CheckedContinuation<Bool, Never>] = []

        var isResolved: Bool {
            lock.lock()
            defer { lock.unlock() }
            return result != nil
        }

        var currentResult: Bool? {
            lock.lock()
            defer { lock.unlock() }
            return result
        }

        func complete(_ value: Bool) {
            lock.lock()
            let parked = waiters
            waiters = []
            if result == nil {
                result = value
            }
            let resolved = result!
            lock.unlock()
            parked.forEach { $0.resume(returning: resolved) }
        }

        func awaitResult() async -> Bool {
            await withCheckedContinuation { continuation in
                lock.lock()
                if let result {
                    lock.unlock()
                    continuation.resume(returning: result)
                    return
                }
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    private final class BrowserSession: @unchecked Sendable {
        let sessionId: String
        let deviceInfo: String
        let ip: String
        let createdAt: Date
        let decision = DecisionWaiter()

        init(sessionId: String, deviceInfo: String, ip: String) {
            self.sessionId = sessionId
            self.deviceInfo = deviceInfo
            self.ip = ip
            self.createdAt = Date()
        }
    }

    /// Session minted for a browser that asked to download: the identifier
    /// shown on the host's request card plus the decision signal the request
    /// parks on outside the actor.
    struct BrowserHandle: Sendable {
        let sessionId: String
        let deviceInfo: String
        let ip: String
        fileprivate let decision: DecisionWaiter

        /// Waits for the host decision; `nil` means the decision window
        /// elapsed without an answer.
        func awaitDecision(timeout: TimeInterval) async -> Bool? {
            await withTaskGroup(of: Bool?.self) { group in
                group.addTask { await decision.awaitResult() }
                group.addTask {
                    try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
        }
    }

    private var active = false
    private var mode: WebShareMode = .send
    private var offered: [OfferedFile] = []
    private var autoAccept = false
    private var pin: String?
    private var sessions: [String: BrowserSession] = [:]
    private var pinAttemptsByAddress: [String: PinAttempts] = [:]

    private var onStateChanged: (@Sendable () -> Void)?

    /// Installs the change callback fired on every state transition; the
    /// owner re-reads the snapshot from it.
    func setOnStateChanged(_ callback: (@Sendable () -> Void)?) {
        onStateChanged = callback
    }

    // MARK: Lifecycle

    func start(files: [(url: URL, contentType: String)], options: WebShareOptions) throws {
        guard !files.isEmpty else {
            throw NSError(
                domain: "WebShareService",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "At least one file is required to start a web share"]
            )
        }
        cancelPendingSessions()
        offered = files.map { item in
            let attributes = try? FileManager.default.attributesOfItem(atPath: item.url.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            return OfferedFile(
                file: WebShareFile(
                    id: UUID().uuidString,
                    fileName: item.url.lastPathComponent,
                    size: size,
                    contentType: item.contentType.isEmpty ? "application/octet-stream" : item.contentType
                ),
                url: item.url
            )
        }
        autoAccept = options.autoAccept
        pin = normalizedPin(options.pin)
        mode = .send
        active = true
        pinAttemptsByAddress.removeAll()
        notify()
    }

    func startReceive(options: WebShareOptions) {
        cancelPendingSessions()
        offered = []
        autoAccept = options.autoAccept
        pin = normalizedPin(options.pin)
        mode = .receive
        active = true
        pinAttemptsByAddress.removeAll()
        notify()
    }

    func stop() {
        guard active else { return }
        cancelPendingSessions()
        offered = []
        autoAccept = false
        pin = nil
        mode = .send
        active = false
        pinAttemptsByAddress.removeAll()
        notify()
    }

    func setAutoAccept(_ enabled: Bool) {
        autoAccept = enabled
        if enabled {
            for session in sessions.values where !session.decision.isResolved {
                _ = accept(sessionId: session.sessionId)
            }
        }
        notify()
    }

    func setPin(_ rawPin: String?) {
        pin = normalizedPin(rawPin)
        notify()
    }

    // MARK: Decisions

    func accept(sessionId: String) -> Bool {
        guard let session = sessions[sessionId], !session.decision.isResolved else { return false }
        session.decision.complete(true)
        notify()
        return true
    }

    func decline(sessionId: String) -> Bool {
        guard let session = sessions[sessionId] else { return false }
        session.decision.complete(false)
        sessions.removeValue(forKey: sessionId)
        notify()
        return true
    }

    // MARK: Browser session entry points

    /// Send mode: register a browser session and hand back the decision
    /// handle. PIN failures throw; an inactive share returns nil (403).
    func beginBrowserSession(address: String, userAgent: String?, pin submittedPin: String?) throws -> BrowserHandle? {
        guard active else { return nil }
        try pinAllowed(address: address, submittedPin: submittedPin)
        let session = BrowserSession(
            sessionId: UUID().uuidString,
            deviceInfo: WebShareUserAgent.describe(userAgent),
            ip: address
        )
        sessions[session.sessionId] = session
        if autoAccept {
            session.decision.complete(true)
        }
        notify()
        return BrowserHandle(
            sessionId: session.sessionId,
            deviceInfo: session.deviceInfo,
            ip: session.ip,
            decision: session.decision
        )
    }

    /// Send mode response once the host accepted: the session identifier with
    /// the offered file list. A declined session returns nil.
    func prepareDownloadResponse(sessionId: String) -> WebSharePrepareDownloadResponse? {
        guard let session = sessions[sessionId], session.decision.currentResult == true else { return nil }
        return WebSharePrepareDownloadResponse(
            sessionId: sessionId,
            files: offered.map { file in
                WebSharePrepareDownloadResponse.FileEntry(
                    id: file.file.id,
                    fileName: file.file.fileName,
                    size: file.file.size
                )
            }
        )
    }

    /// Send mode download route: validates the session is accepted and the
    /// PIN still passes, then resolves the offered file for streaming.
    func openFile(sessionId: String, fileId: String, address: String, pin submittedPin: String?) throws -> (file: WebShareFile, url: URL)? {
        guard active else { return nil }
        try pinAllowed(address: address, submittedPin: submittedPin)
        guard let session = sessions[sessionId], session.decision.currentResult == true else {
            return nil
        }
        guard let match = offered.first(where: { $0.file.id == fileId }) else { return nil }
        return (match.file, match.url)
    }

    /// Receive mode PIN gate for browser uploads: returns whether the host
    /// auto-accepts this upload. Throws PIN failures; an inactive link or a
    /// link in send mode returns nil (404).
    func authorizeBrowserUpload(address: String, pin submittedPin: String?) throws -> Bool? {
        guard active, mode == .receive else { return nil }
        try pinAllowed(address: address, submittedPin: submittedPin)
        return autoAccept
    }

    /// /t/{token} 路径令牌门（与表单/API 口令同一计数器）：token＝口
    /// 令本体，经 `pinAllowed` 同门验证——错 token 与表单错口令同计数
    /// 入 3 试锁定（锁定窗口内返回 rateLimited=true，命中页与 API 形
    /// 态同被 429 拒）；口令未启用恒放行（任意旧 token 视同根路径语
    /// 义）；命中清空该地址失败计数（与 API 口令命中同语义）。本方法
    /// 供路由层出页判定，不抛错（出页/429 由调用方映射）。
    func authorizeBrowserToken(address: String, token: String?) -> (authorized: Bool, rateLimited: Bool) {
        guard pin != nil else { return (authorized: true, rateLimited: false) }
        do {
            try pinAllowed(address: address, submittedPin: token)
            return (authorized: true, rateLimited: false)
        } catch WebSharePinFailure.rateLimited {
            return (authorized: false, rateLimited: true)
        } catch {
            return (authorized: false, rateLimited: false)
        }
    }

    // MARK: Snapshot

    func snapshot() -> WebShareState {
        guard active else { return .inactive }
        return WebShareState(
            active: true,
            mode: mode,
            files: offered.map(\.file),
            requests: sessions
                .values
                .sorted { $0.createdAt < $1.createdAt }
                .map { session in
                    WebShareRequest(
                        sessionId: session.sessionId,
                        deviceInfo: session.deviceInfo,
                        ip: session.ip,
                        pending: !session.decision.isResolved
                    )
                },
            autoAccept: autoAccept,
            pin: pin
        )
    }

    // MARK: Internals

    private func cancelPendingSessions() {
        for session in sessions.values {
            session.decision.complete(false)
        }
        sessions.removeAll()
    }

    /// Serialized PIN gate: mirrors the reference lock semantics — the wrong
    /// attempt count and cooldown are decided atomically per address so
    /// parallel wrong PINs cannot lose counts or overwrite an active lock.
    private func pinAllowed(address: String, submittedPin: String?) throws {
        guard let pin else { return }
        let now = Date()
        var attempts = pinAttemptsByAddress[address] ?? PinAttempts()
        if attempts.count >= Self.maximumPinAttempts, let lockedUntil = attempts.lockedUntil, lockedUntil > now {
            throw WebSharePinFailure.rateLimited
        }
        if attempts.count >= Self.maximumPinAttempts {
            attempts = PinAttempts()
        }
        if submittedPin == pin {
            pinAttemptsByAddress.removeValue(forKey: address)
            return
        }
        if let submittedPin, !submittedPin.isEmpty {
            attempts.count += 1
            attempts.lockedUntil = attempts.count >= Self.maximumPinAttempts
                ? now.addingTimeInterval(Self.pinLockoutDuration)
                : nil
            pinAttemptsByAddress[address] = attempts
        }
        throw WebSharePinFailure.unauthorized
    }

    private func notify() {
        onStateChanged?()
    }

    private func normalizedPin(_ rawPin: String?) -> String? {
        let trimmed = rawPin?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
