import Foundation
import Security

// MARK: - 秘密存储协议

/// 接收 PIN 的秘密存储抽象：生产实现走 Keychain（SecItem generic
/// password），测试与自动化走内存实现。秘密值永不进入日志、快照与通
/// 知正文——消费侧只取「比对结果」或「是否已设置」。
public protocol PinSecretStoring: Sendable {
    /// 读取接收 PIN：条目不存在是正常「未设置」形态，返回 nil；其余
    /// 失败（钥匙串不可用、重启后首次解锁前、ACL 拒绝）抛出，由调用
    /// 侧按 fail-open 口径处理（读取失败视同未配置，不锁死接收）。
    func loadPin() async throws -> String?

    /// 写入接收 PIN：nil 或纯空白按「清除」处理（删除条目）；已有条
    /// 目即覆盖。迁移路径以配置明文为唯一权威（覆盖收敛半迁移态）依
    /// 赖此覆盖语义。
    func savePin(_ pin: String?) async throws
}

// MARK: - Keychain 实现

/// Keychain 条目读写的 OSStatus 失败面：描述只含错误码，永不携带
/// 秘密值。
public enum KeychainPinSecretStoreError: Error, Sendable, CustomStringConvertible {
    case loadFailed(OSStatus)
    case saveFailed(OSStatus)
    case deleteFailed(OSStatus)

    public var description: String {
        switch self {
        case let .loadFailed(status): "keychain read failed (OSStatus \(status))"
        case let .saveFailed(status): "keychain write failed (OSStatus \(status))"
        case let .deleteFailed(status): "keychain delete failed (OSStatus \(status))"
        }
    }
}

/// 接收 PIN 的 Keychain 存储（login keychain，SecItem generic
/// password）。accessible 取 AfterFirstUnlockThisDeviceOnly：接收闸后
/// 台常驻工作（对端随时可发 prepare-upload），锁屏期间保持可读；重启
/// 后首次解锁前的窗口不可读（该窗口按未配置口径，fail-open 不锁
/// 死）；ThisDeviceOnly 阻断 iCloud 钥匙串同步与他机备份恢复。更新语
/// 义：写 PIN 走「存在即更新、不存在即新增」；清除走删除，条目不存
/// 在视为未设置而非错误。
public actor KeychainPinSecretStore: PinSecretStoring {
    /// 生产 service 串：固定值，无 bundle id 依赖——`swift run` 调试形
    /// 态无签名 bundle，service 串是条目唯一稳定锚。
    public static let defaultService = "com.airlane.runtime"
    /// 真 Keychain round-trip 用例专用 service（环境开关门控启用），
    /// 与生产条目隔离。
    public static let selfTestService = "com.airlane.selftests"

    private let service: String
    private let account = "receiver-pin"

    public init(service: String = KeychainPinSecretStore.defaultService) {
        self.service = service
    }

    public func loadPin() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainPinSecretStoreError.loadFailed(status)
        }
    }

    public func savePin(_ pin: String?) throws {
        let trimmed = (pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let status = SecItemDelete(baseQuery as CFDictionary)
            switch status {
            case errSecSuccess, errSecItemNotFound:
                return
            default:
                throw KeychainPinSecretStoreError.deleteFailed(status)
            }
        }
        let secret = Data(trimmed.utf8)
        var status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: secret] as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData as String] = secret
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw KeychainPinSecretStoreError.saveFailed(status)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

// MARK: - 内存实现

/// 秘密存储的内存实现：语义与 Keychain 实现对齐（覆盖写、nil/空白清
/// 除、条目不存在返回 nil），并支持注入读写失败与写计数——fail-open、
/// 写失败保留旧值与迁移幂等矩阵全部经此实现覆盖，测试不触碰真
/// Keychain。
public actor InMemoryPinSecretStore: PinSecretStoring {
    private var pin: String?
    private var loadFailure: (any Error)?
    private var saveFailure: (any Error)?
    /// 写调用计数（幂等断言：重跑零操作 = 计数不增）。
    public private(set) var writeCount = 0

    public init(pin: String? = nil) {
        self.pin = pin
    }

    public func loadPin() throws -> String? {
        if let loadFailure { throw loadFailure }
        return pin
    }

    public func savePin(_ pin: String?) throws {
        if let saveFailure { throw saveFailure }
        writeCount += 1
        let trimmed = (pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.pin = trimmed.isEmpty ? nil : trimmed
    }

    public func injectLoadFailure(_ failure: (any Error)?) {
        loadFailure = failure
    }

    public func injectSaveFailure(_ failure: (any Error)?) {
        saveFailure = failure
    }
}

// MARK: - 接收闸判定

/// 接收闸判定核心（纯函数）：闸关放行；启用且存储返回非空码则比对；
/// 启用但码不可得（nil/空——读取失败按未配置处理的 fail-open 口径，
/// 与「启用未设码」的防锁死口径共用此分支）放行。
public enum ReceiverPinGate {
    public static func shouldAdmit(
        pinEnabled: Bool,
        storedPin: String?,
        submittedPin: String?
    ) -> Bool {
        guard pinEnabled, let storedPin, !storedPin.isEmpty else { return true }
        return submittedPin == storedPin
    }
}

// MARK: - 启动迁移

/// 启动迁移结果：装配序列据此决定 console 活动与操作日志动作；描述
/// 字段永不携带 PIN 值。
public struct ReceiverPinMigrationOutcome: Sendable, Equatable {
    /// 本次启动完成了一次明文→秘密存储迁移（Keychain 写入与配置重写
    /// 两步皆成）。
    public let didMigrate: Bool
    /// 迁移未完成的原因描述；nil = 无失败（含无需迁移的稳态）。
    public let failureDetail: String?
    /// corrupt 备份档清理失败描述；nil = 清理完成或本次未执行（迁移
    /// 未成功的启动跳过清理，随重试收敛）。
    public let cleanupFailureDetail: String?
}

/// 接收 PIN 的启动一次性迁移（幂等）：读 runtime-config.json 原始档
/// 的 `pinCode` 明文，非空则先写秘密存储、再重写配置剥离该键（顺序是
/// 结构性的——两步之间崩溃时配置明文仍在场，下次启动重迁并以明文覆
/// 盖 Keychain 收敛半迁移态，秘密不会无处可寻）。迁移成功判定满足
/// （本次两步皆成，或明文已空/无档的已完成稳态）时清理
/// runtime-config.corrupt-*.json 备份档；迁移未成功当次启动跳过清理；
/// 全程失败不阻断启动。
public enum ReceiverPinMigration {
    public static func run(
        configurationStore: RuntimeConfigurationStore,
        secretStore: PinSecretStoring,
        fileManager: FileManager = .default
    ) async -> ReceiverPinMigrationOutcome {
        let fileURL = configurationStore.fileURL
        let data: Data
        do {
            guard fileManager.fileExists(atPath: fileURL.path) else {
                // 无档：无需迁移（判定满足，含从未配置的稳态），清理照跑。
                return ReceiverPinMigrationOutcome(
                    didMigrate: false,
                    failureDetail: nil,
                    cleanupFailureDetail: removeCorruptBackups(
                        in: fileURL.deletingLastPathComponent(),
                        fileManager: fileManager
                    )
                )
            }
            data = try Data(contentsOf: fileURL)
        } catch {
            // 读档 IO 失败：迁移未成功，跳过清理；后续配置加载会给出
            // 「Configuration unavailable」警示。
            return ReceiverPinMigrationOutcome(
                didMigrate: false,
                failureDetail: "Receiver PIN migration could not read the configuration: \(error.localizedDescription)",
                cleanupFailureDetail: nil
            )
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // 档不可解析：明文不可得，本次跳过清理；后续配置加载会把
            // 损坏档转入 corrupt 备份并重写安全默认，下次启动收敛清理。
            return ReceiverPinMigrationOutcome(didMigrate: false, failureDetail: nil, cleanupFailureDetail: nil)
        }
        let plaintext = (object["pinCode"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !plaintext.isEmpty else {
            // 明文为空（无键或空值）：零操作（幂等），判定满足，清理照跑。
            return ReceiverPinMigrationOutcome(
                didMigrate: false,
                failureDetail: nil,
                cleanupFailureDetail: removeCorruptBackups(
                    in: fileURL.deletingLastPathComponent(),
                    fileManager: fileManager
                )
            )
        }

        // 先秘密、后明文：两步之间崩溃时配置明文仍在场，下次启动重迁以
        // 明文覆盖 Keychain 收敛半迁移态，秘密不会无处可寻。
        do {
            try await secretStore.savePin(plaintext)
        } catch {
            return ReceiverPinMigrationOutcome(
                didMigrate: false,
                failureDetail: "Receiver PIN could not be stored in the secret store: \(error)",
                cleanupFailureDetail: nil
            )
        }
        do {
            let configuration = try JSONDecoder().decode(AirLaneRuntimeConfiguration.self, from: data)
            try await configurationStore.save(configuration)
        } catch {
            // Keychain 已写、配置重写失败：原子写失败不改原档，明文保留，
            // 下次启动以明文覆盖重迁（重试收敛）。
            return ReceiverPinMigrationOutcome(
                didMigrate: false,
                failureDetail: "Receiver PIN migrated to the secret store but the configuration rewrite failed: \(error.localizedDescription)",
                cleanupFailureDetail: nil
            )
        }
        return ReceiverPinMigrationOutcome(
            didMigrate: true,
            failureDetail: nil,
            cleanupFailureDetail: removeCorruptBackups(
                in: fileURL.deletingLastPathComponent(),
                fileManager: fileManager
            )
        )
    }

    /// 删除目录内全部 runtime-config.corrupt-*.json 备份档：损坏档不可
    /// 恢复使用（仅诊断残留价值），明文秘密残留不可接受。返回失败描述
    /// （只含文件名，永不携带秘密值）；nil = 清理完成或目录无备份档。
    private static func removeCorruptBackups(in directory: URL, fileManager: FileManager) -> String? {
        guard let entries = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
            return "Corrupt configuration backups could not be listed for removal."
        }
        var failures: [String] = []
        for entry in entries
        where entry.hasPrefix("runtime-config.corrupt-") && entry.hasSuffix(".json") {
            do {
                try fileManager.removeItem(at: directory.appendingPathComponent(entry))
            } catch {
                failures.append(entry)
            }
        }
        guard !failures.isEmpty else { return nil }
        return "Corrupt configuration backups could not be removed: \(failures.joined(separator: ", "))"
    }
}
