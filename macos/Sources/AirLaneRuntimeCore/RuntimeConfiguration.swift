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
    public var pinEnabled: Bool
    public var pinCode: String
    public var favoriteDevices: [String]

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
        pinEnabled: Bool = false,
        pinCode: String = "",
        favoriteDevices: [String] = []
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
        self.pinEnabled = pinEnabled
        self.pinCode = pinCode
        self.favoriteDevices = favoriteDevices
    }

    // Configurations persisted before the notifications, PIN, and favorite
    // device fields existed lack those keys; they decode with the defaults
    // instead of failing the strict decode and discarding the whole file.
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
        pinEnabled = try container.decodeIfPresent(Bool.self, forKey: .pinEnabled) ?? false
        pinCode = try container.decodeIfPresent(String.self, forKey: .pinCode) ?? ""
        favoriteDevices = try container.decodeIfPresent([String].self, forKey: .favoriteDevices) ?? []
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
        let pinCode = pinCode.trimmingCharacters(in: .whitespacesAndNewlines)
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
            pinEnabled: pinEnabled,
            pinCode: pinCode,
            favoriteDevices: favoriteDevices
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
