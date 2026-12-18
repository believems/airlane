import Foundation

public let airLaneConfigurationVersion = 1

public enum ReceivePolicy: String, Codable, Sendable, CaseIterable {
    case fullAccess = "full_access"
    // GUI sessions keep .ask intact across persistence (notification +
    // confirmation alert both adjudicate); headless/CLI consumers degrade it
    // via headlessAdapted() because there is no UI to ask.
    case ask
    case trustedOnly = "trusted_only"
    case off
}

/// Semantic tint of the menu capsule that states the receive status. The
/// AppKit color lookup stays in the view layer; this enum carries only the
/// pure data mapping.
public enum ReceiveStatusTint: String, Equatable, Sendable {
    case green
    case amber
    case accent
    case red
}

public extension ReceivePolicy {
    /// Copy for the menu capsule, worded as a state of its own — it is
    /// intentionally distinct from the settings segment titles, which read
    /// as option names rather than states.
    var menuStatusTextKey: String {
        switch self {
        case .fullAccess: "Auto accept"
        case .ask: "Ask first"
        case .trustedOnly: "Trusted only"
        case .off: "Receiving off"
        }
    }

    var menuStatusTint: ReceiveStatusTint {
        switch self {
        case .fullAccess: .green
        case .ask: .amber
        case .trustedOnly: .accent
        case .off: .red
        }
    }
}

public enum TransportPreference: String, Codable, Sendable, CaseIterable {
    case https
    case httpCompatibility = "http_compatibility"
}

public struct ManualPeer: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var alias: String
    public var address: String
    public var port: Int
    public var fingerprint: String?

    public init(id: String, alias: String, address: String, port: Int, fingerprint: String? = nil) {
        self.id = id
        self.alias = alias
        self.address = address
        self.port = port
        self.fingerprint = fingerprint
    }
}

/// 通知分类：每类覆盖一组通知发送点——接收请求（ask 档弹窗的系统
/// 通知通道）、传输结果（文件收发完成与失败）、剪贴板同步（设备间
/// 剪贴板文本/图片的收发与预检）、Web 分享（网页上传完成与网页剪贴
/// 板形态）。分类只决定门控归属，不承载发送逻辑。
public enum NotificationCategory: String, Codable, Sendable, CaseIterable {
    case incomingRequest
    case transferResult
    case clipboardSync
    case webShare
}

/// 四分类开关取值集合：配置持久化与设置窗快照各持一份拷贝，门控判
/// 定统一交 NotificationGate 汇合。
public struct NotificationCategoryFlags: Equatable, Sendable {
    public var incomingRequests: Bool
    public var transferResults: Bool
    public var clipboardSync: Bool
    public var webShare: Bool

    public init(
        incomingRequests: Bool = true,
        transferResults: Bool = true,
        clipboardSync: Bool = true,
        webShare: Bool = true
    ) {
        self.incomingRequests = incomingRequests
        self.transferResults = transferResults
        self.clipboardSync = clipboardSync
        self.webShare = webShare
    }
}

/// 通知门控矩阵（纯函数）：母闸关＝全关（分类取值保留不生效），母
/// 闸开＝按分类闸各自生效。全部通知发送点经此判定，不落任何一刀
/// 切的散置守卫。
public enum NotificationGate {
    public static func isEnabled(
        master: Bool,
        categoryFlags: NotificationCategoryFlags,
        category: NotificationCategory
    ) -> Bool {
        guard master else { return false }
        switch category {
        case .incomingRequest: return categoryFlags.incomingRequests
        case .transferResult: return categoryFlags.transferResults
        case .clipboardSync: return categoryFlags.clipboardSync
        case .webShare: return categoryFlags.webShare
        }
    }
}

public extension AirLaneRuntimeConfiguration {
    /// 四分类开关的快照取值（从配置字段映射，门控判定单源）。
    var notificationCategoryFlags: NotificationCategoryFlags {
        NotificationCategoryFlags(
            incomingRequests: incomingRequestNotificationsEnabled,
            transferResults: transferResultNotificationsEnabled,
            clipboardSync: clipboardSyncNotificationsEnabled,
            webShare: webShareNotificationsEnabled
        )
    }

    /// 通知发送点门控入口：母闸 && 分类闸。
    func isNotificationEnabled(_ category: NotificationCategory) -> Bool {
        NotificationGate.isEnabled(
            master: notificationsEnabled,
            categoryFlags: notificationCategoryFlags,
            category: category
        )
    }
}


public struct AirLaneRuntimeConfiguration: Codable, Equatable, Sendable {
    public var version: Int
    public var preferredTargetID: String?
    public var manualPeers: [ManualPeer]
    public var trustedPeerFingerprints: [String]
    public var receivePolicy: ReceivePolicy
    public var clipboardSyncEnabled: Bool
    public var clipboardImageSyncEnabled: Bool
    public var screenshotSyncEnabled: Bool
    public var launchAtLoginEnabled: Bool
    public var downloadDestination: String
    public var mediaDestination: String
    public var transportPreference: TransportPreference
    public var historyLimitPerDirection: Int
    public var notificationsEnabled: Bool
    public var incomingRequestNotificationsEnabled: Bool
    public var transferResultNotificationsEnabled: Bool
    public var clipboardSyncNotificationsEnabled: Bool
    public var webShareNotificationsEnabled: Bool
    public var pinEnabled: Bool
    public var favoriteDevices: [String]
    public var operationLogEnabled: Bool

    public init(
        version: Int = airLaneConfigurationVersion,
        preferredTargetID: String? = nil,
        manualPeers: [ManualPeer] = [],
        trustedPeerFingerprints: [String] = [],
        receivePolicy: ReceivePolicy = .fullAccess,
        clipboardSyncEnabled: Bool = false,
        clipboardImageSyncEnabled: Bool = false,
        screenshotSyncEnabled: Bool = false,
        launchAtLoginEnabled: Bool = false,
        downloadDestination: String = "~/Downloads",
        mediaDestination: String = "~/Downloads",
        transportPreference: TransportPreference = .https,
        historyLimitPerDirection: Int = 30,
        notificationsEnabled: Bool = true,
        incomingRequestNotificationsEnabled: Bool = true,
        transferResultNotificationsEnabled: Bool = true,
        clipboardSyncNotificationsEnabled: Bool = true,
        webShareNotificationsEnabled: Bool = true,
        pinEnabled: Bool = false,
        favoriteDevices: [String] = [],
        operationLogEnabled: Bool = true
    ) {
        self.version = version
        self.preferredTargetID = preferredTargetID
        self.manualPeers = manualPeers
        self.trustedPeerFingerprints = trustedPeerFingerprints
        self.receivePolicy = receivePolicy
        self.clipboardSyncEnabled = clipboardSyncEnabled
        self.clipboardImageSyncEnabled = clipboardImageSyncEnabled
        self.screenshotSyncEnabled = screenshotSyncEnabled
        self.launchAtLoginEnabled = launchAtLoginEnabled
        self.downloadDestination = downloadDestination
        self.mediaDestination = mediaDestination
        self.transportPreference = transportPreference
        self.historyLimitPerDirection = historyLimitPerDirection
        self.notificationsEnabled = notificationsEnabled
        self.incomingRequestNotificationsEnabled = incomingRequestNotificationsEnabled
        self.transferResultNotificationsEnabled = transferResultNotificationsEnabled
        self.clipboardSyncNotificationsEnabled = clipboardSyncNotificationsEnabled
        self.webShareNotificationsEnabled = webShareNotificationsEnabled
        self.pinEnabled = pinEnabled
        self.favoriteDevices = favoriteDevices
        self.operationLogEnabled = operationLogEnabled
    }

    // Configurations persisted before the notification master switch, its
    // four category flags, the PIN gate switch, and the favorite device
    // fields existed lack those keys; they decode with the defaults instead
    // of failing the strict decode and discarding the whole file. The PIN
    // secret itself lives in the keychain (PinSecretStoring), never in this
    // file; a legacy pinCode key is an unknown key and is ignored here.
    // All other keys stay strict.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        preferredTargetID = try container.decodeIfPresent(String.self, forKey: .preferredTargetID)
        manualPeers = try container.decode([ManualPeer].self, forKey: .manualPeers)
        trustedPeerFingerprints = try container.decode([String].self, forKey: .trustedPeerFingerprints)
        receivePolicy = try container.decode(ReceivePolicy.self, forKey: .receivePolicy)
        clipboardSyncEnabled = try container.decode(Bool.self, forKey: .clipboardSyncEnabled)
        clipboardImageSyncEnabled = try container.decode(Bool.self, forKey: .clipboardImageSyncEnabled)
        screenshotSyncEnabled = try container.decode(Bool.self, forKey: .screenshotSyncEnabled)
        launchAtLoginEnabled = try container.decode(Bool.self, forKey: .launchAtLoginEnabled)
        downloadDestination = try container.decode(String.self, forKey: .downloadDestination)
        mediaDestination = try container.decode(String.self, forKey: .mediaDestination)
        transportPreference = try container.decode(TransportPreference.self, forKey: .transportPreference)
        historyLimitPerDirection = try container.decode(Int.self, forKey: .historyLimitPerDirection)
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        incomingRequestNotificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .incomingRequestNotificationsEnabled) ?? true
        transferResultNotificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .transferResultNotificationsEnabled) ?? true
        clipboardSyncNotificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .clipboardSyncNotificationsEnabled) ?? true
        webShareNotificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .webShareNotificationsEnabled) ?? true
        pinEnabled = try container.decodeIfPresent(Bool.self, forKey: .pinEnabled) ?? false
        favoriteDevices = try container.decodeIfPresent([String].self, forKey: .favoriteDevices) ?? []
        operationLogEnabled = try container.decodeIfPresent(Bool.self, forKey: .operationLogEnabled) ?? true
    }

    public func normalized() throws -> AirLaneRuntimeConfiguration {
        guard version == airLaneConfigurationVersion else {
            throw RuntimeConfigurationError.unsupportedVersion(version)
        }
        guard (1...500).contains(historyLimitPerDirection) else {
            throw RuntimeConfigurationError.invalidHistoryLimit(historyLimitPerDirection)
        }

        let preferredTargetID = preferredTargetID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let downloadDestination = downloadDestination.trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaDestination = mediaDestination.trimmingCharacters(in: .whitespacesAndNewlines)
        let favoriteDevices = Set(
            favoriteDevices
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        ).sorted()
        guard !downloadDestination.isEmpty else {
            throw RuntimeConfigurationError.invalidDestination("downloadDestination")
        }
        guard !mediaDestination.isEmpty else {
            throw RuntimeConfigurationError.invalidDestination("mediaDestination")
        }

        var peersByEndpoint: [String: ManualPeer] = [:]
        for peer in manualPeers {
            let id = peer.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let alias = peer.alias.trimmingCharacters(in: .whitespacesAndNewlines)
            let address = peer.address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !alias.isEmpty, !address.isEmpty, (1...65_535).contains(peer.port) else {
                throw RuntimeConfigurationError.invalidManualPeer(peer.id)
            }
            let normalizedPeer = ManualPeer(
                id: id,
                alias: alias,
                address: address,
                port: peer.port,
                fingerprint: normalizeFingerprint(peer.fingerprint)
            )
            peersByEndpoint["\(address.lowercased()):\(peer.port)"] = normalizedPeer
        }

        let trusted = Set(trustedPeerFingerprints.compactMap { normalizeFingerprint($0) }).sorted()
        return AirLaneRuntimeConfiguration(
            preferredTargetID: preferredTargetID,
            manualPeers: peersByEndpoint.values.sorted { $0.id < $1.id },
            trustedPeerFingerprints: trusted,
            receivePolicy: receivePolicy,
            clipboardSyncEnabled: clipboardSyncEnabled,
            clipboardImageSyncEnabled: clipboardImageSyncEnabled,
            screenshotSyncEnabled: screenshotSyncEnabled,
            launchAtLoginEnabled: launchAtLoginEnabled,
            downloadDestination: downloadDestination,
            mediaDestination: mediaDestination,
            transportPreference: transportPreference,
            historyLimitPerDirection: historyLimitPerDirection,
            notificationsEnabled: notificationsEnabled,
            incomingRequestNotificationsEnabled: incomingRequestNotificationsEnabled,
            transferResultNotificationsEnabled: transferResultNotificationsEnabled,
            clipboardSyncNotificationsEnabled: clipboardSyncNotificationsEnabled,
            webShareNotificationsEnabled: webShareNotificationsEnabled,
            pinEnabled: pinEnabled,
            favoriteDevices: favoriteDevices,
            operationLogEnabled: operationLogEnabled
        )
    }

    /// Headless/CLI consumers have no UI to adjudicate an incoming request, so
    /// .ask degrades to accepting (the pre-ask behavior) at the consumption
    /// site. GUI callers use the configuration as-is.
    public func headlessAdapted() -> AirLaneRuntimeConfiguration {
        guard receivePolicy == .ask else { return self }
        var adapted = self
        adapted.receivePolicy = .fullAccess
        return adapted
    }
}

public enum RuntimeConfigurationError: Error, Equatable, Sendable {
    case unsupportedVersion(Int)
    case invalidHistoryLimit(Int)
    case invalidDestination(String)
    case invalidManualPeer(String)
}

public struct ConfigurationLoadOutcome: Sendable {
    public var configuration: AirLaneRuntimeConfiguration
    public var warning: String?
    public var recoveredFile: URL?

    public init(configuration: AirLaneRuntimeConfiguration, warning: String? = nil, recoveredFile: URL? = nil) {
        self.configuration = configuration
        self.warning = warning
        self.recoveredFile = recoveredFile
    }
}

public actor RuntimeConfigurationStore {
    public let fileURL: URL

    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.decoder = JSONDecoder()
    }

    public static func defaultFileURL(fileManager: FileManager = .default) -> URL {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("AirLane", isDirectory: true)
            .appendingPathComponent("runtime-config.json", isDirectory: false)
    }

    public func load(defaults: AirLaneRuntimeConfiguration = AirLaneRuntimeConfiguration()) throws -> ConfigurationLoadOutcome {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            let normalized = try defaults.normalized()
            try save(normalized)
            return ConfigurationLoadOutcome(configuration: normalized)
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try decoder.decode(AirLaneRuntimeConfiguration.self, from: data)
            let normalized = try decoded.normalized()
            if normalized != decoded {
                try save(normalized)
            }
            return ConfigurationLoadOutcome(configuration: normalized)
        } catch {
            let recoveredURL = recoveryURL()
            try fileManager.moveItem(at: fileURL, to: recoveredURL)
            let normalized = try defaults.normalized()
            try save(normalized)
            return ConfigurationLoadOutcome(
                configuration: normalized,
                warning: "Configuration was invalid and has been replaced with safe defaults: \(error.localizedDescription)",
                recoveredFile: recoveredURL
            )
        }
    }

    public func save(_ configuration: AirLaneRuntimeConfiguration) throws {
        let normalized = try configuration.normalized()
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let data = try encoder.encode(normalized)
        try data.write(to: fileURL, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private func recoveryURL() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        return fileURL.deletingLastPathComponent()
            .appendingPathComponent("runtime-config.corrupt-\(stamp).json", isDirectory: false)
    }
}

private func normalizeFingerprint(_ value: String?) -> String? {
    value?
        .lowercased()
        .filter(\.isHexDigit)
        .nilIfEmpty
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
