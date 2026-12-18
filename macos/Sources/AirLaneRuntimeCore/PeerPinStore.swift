import Foundation
import Security

// MARK: - 指纹归一化

/// 对端指纹键归一化（trim + lowercased）：与设备身份判定的指纹匹配
/// 同一归一化形态（空串即无指纹）。记忆条目的 Keychain account 与内
/// 存键统一走此归一化，指纹大小写与空白差异不产生重复条目。
public enum PeerPinIdentity {
    public static func normalizedFingerprint(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

// MARK: - 记忆存储协议

/// 发送侧对端 PIN 的设备级记忆存储：按对端指纹逐设备存取，`savePin
/// (nil)` 即删除（对齐自身接收 PIN 语义），删除不存在的键不报错（幂
/// 等）。PIN 值永不进入日志、快照与通知正文——管理面与诊断只携带指
/// 纹与别名。生产实现走 Keychain（service 与自身接收 PIN 隔离），
/// 测试与自动化走内存实现。
public protocol PeerPinStoring: Sendable {
    /// 读取对端 PIN：条目不存在是正常「未记忆」形态返回 nil；其余失
    /// 阅（钥匙串不可用等）抛出，由调用侧按记忆降级口径处理（读取失
    /// 败视同无记忆，不阻断发送）。
    func loadPin(fingerprint: String) async throws -> String?

    /// 写入对端 PIN：nil 或纯空白按「清除」处理（删除条目）；已有条
    /// 目即覆盖。空指纹（归一化后为空串）无合法记忆键，抛出。
    func savePin(fingerprint: String, pin: String?) async throws

    /// 删除记忆条目：幂等，条目不存在不报错。
    func deletePin(fingerprint: String) async throws

    /// 全部已记忆指纹（归一化形态，升序）：管理面列表与存储探针的
    /// 数据源；永不携带 PIN 值。
    func listPinnedFingerprints() async throws -> [String]
}

public extension PeerPinStoring {
    /// 存储可用性探针：`listPinnedFingerprints()` 一次真实调用，返回
    /// false 仅当底层操作抛错（锁屏态 errSecInteractionNotAllowed、
    /// ACL 拒绝等统一归不可用）。不可用时记忆功能整体降级——手动链
    /// 路回到无记住勾选的弹窗，自动链路回到静默失败；管理面显示存
    /// 储不可用状态行。
    func storageAvailable() async -> Bool {
        do {
            _ = try await listPinnedFingerprints()
            return true
        } catch {
            return false
        }
    }
}

// MARK: - 错误面

/// 对端 PIN 记忆存储的失败面：描述只含错误码与无效键语义，永不携带
/// PIN 值。
public enum PeerPinStoreError: Error, Sendable, CustomStringConvertible {
    /// 归一化后为空串的指纹没有合法记忆键（仅写入路径拒绝；读取与
    /// 删除按幂等无操作处理）。
    case invalidFingerprint
    case loadFailed(OSStatus)
    case saveFailed(OSStatus)
    case deleteFailed(OSStatus)
    case listFailed(OSStatus)

    public var description: String {
        switch self {
        case .invalidFingerprint:
            "peer pin store rejected an empty fingerprint"
        case let .loadFailed(status):
            "peer pin keychain read failed (OSStatus \(status))"
        case let .saveFailed(status):
            "peer pin keychain write failed (OSStatus \(status))"
        case let .deleteFailed(status):
            "peer pin keychain delete failed (OSStatus \(status))"
        case let .listFailed(status):
            "peer pin keychain list failed (OSStatus \(status))"
        }
    }
}

// MARK: - Keychain 实现

/// 对端 PIN 的 Keychain 存储（login keychain，SecItem generic
/// password）：account = 归一化对端指纹、service 与自身接收 PIN 的条
/// 目隔离，多设备各自独立条目。accessible 取
/// AfterFirstUnlockThisDeviceOnly：发送侧后台常驻（自动剪贴板/截图
/// 同步随时发起），锁屏期间保持可读；ThisDeviceOnly 阻断 iCloud 钥
/// 匙串同步与他机备份恢复——对端 PIN 是本机对对端的记忆，不跨设备
/// 流转。写语义：存在即更新、不存在即新增；删除幂等（条目不存在视
/// 为未记忆而非错误）。
public actor KeychainPeerPinStore: PeerPinStoring {
    /// 生产 service 串：固定值，无 bundle id 依赖——`swift run` 调试
    /// 形态无签名 bundle，service 串是条目唯一稳定锚。
    public static let defaultService = "airlane.peer-pin.v1"
    /// 真 Keychain round-trip 用例专用 service（环境开关门控启用），
    /// 与生产条目隔离。
    public static let selfTestService = "airlane.peer-pin.selftests.v1"

    private let service: String

    public init(service: String = KeychainPeerPinStore.defaultService) {
        self.service = service
    }

    public func loadPin(fingerprint: String) throws -> String? {
        let account = PeerPinIdentity.normalizedFingerprint(fingerprint)
        guard !account.isEmpty else { return nil }
        var query = baseQuery
        query[kSecAttrAccount as String] = account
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
            throw PeerPinStoreError.loadFailed(status)
        }
    }

    public func savePin(fingerprint: String, pin: String?) throws {
        let account = PeerPinIdentity.normalizedFingerprint(fingerprint)
        guard !account.isEmpty else { throw PeerPinStoreError.invalidFingerprint }
        let trimmed = (pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try deleteEntry(account: account)
            return
        }
        let secret = Data(trimmed.utf8)
        let updateStatus = SecItemUpdate(
            entryQuery(account: account) as CFDictionary,
            [kSecValueData as String: secret] as CFDictionary
        )
        if updateStatus == errSecItemNotFound {
            var add = entryQuery(account: account)
            add[kSecValueData as String] = secret
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw PeerPinStoreError.saveFailed(addStatus)
            }
            return
        }
        guard updateStatus == errSecSuccess else {
            throw PeerPinStoreError.saveFailed(updateStatus)
        }
    }

    public func deletePin(fingerprint: String) throws {
        let account = PeerPinIdentity.normalizedFingerprint(fingerprint)
        guard !account.isEmpty else { return }
        try deleteEntry(account: account)
    }

    public func listPinnedFingerprints() throws -> [String] {
        var query = baseQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var items: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &items)
        switch status {
        case errSecSuccess:
            guard let attributes = items as? [[String: Any]] else { return [] }
            return attributes
                .compactMap { $0[kSecAttrAccount as String] as? String }
                .filter { !$0.isEmpty }
                .sorted()
        case errSecItemNotFound:
            return []
        default:
            throw PeerPinStoreError.listFailed(status)
        }
    }

    private func deleteEntry(account: String) throws {
        let status = SecItemDelete(entryQuery(account: account) as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            return
        default:
            throw PeerPinStoreError.deleteFailed(status)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
    }

    private func entryQuery(account: String) -> [String: Any] {
        var query = baseQuery
        query[kSecAttrAccount as String] = account
        return query
    }
}

// MARK: - 内存实现

/// 对端 PIN 记忆存储的内存实现：语义与 Keychain 实现对齐（覆盖写、
/// nil/空白清除、删除幂等、指纹归一化），并支持注入各操作失败与写
/// 计数——401 作废分流、记忆降级与幂等矩阵全部经此实现覆盖，测试不
/// 触碰真 Keychain。
public actor InMemoryPeerPinStore: PeerPinStoring {
    private var pins: [String: String] = [:]
    private var loadFailure: (any Error)?
    private var saveFailure: (any Error)?
    private var deleteFailure: (any Error)?
    private var listFailure: (any Error)?
    /// 写调用计数（幂等断言：重跑零操作 = 计数不增）。
    public private(set) var writeCount = 0

    public init() {}

    public func loadPin(fingerprint: String) throws -> String? {
        if let loadFailure { throw loadFailure }
        return pins[PeerPinIdentity.normalizedFingerprint(fingerprint)]
    }

    public func savePin(fingerprint: String, pin: String?) throws {
        if let saveFailure { throw saveFailure }
        let account = PeerPinIdentity.normalizedFingerprint(fingerprint)
        guard !account.isEmpty else { throw PeerPinStoreError.invalidFingerprint }
        writeCount += 1
        let trimmed = (pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            pins.removeValue(forKey: account)
        } else {
            pins[account] = trimmed
        }
    }

    public func deletePin(fingerprint: String) throws {
        if let deleteFailure { throw deleteFailure }
        pins.removeValue(forKey: PeerPinIdentity.normalizedFingerprint(fingerprint))
    }

    public func listPinnedFingerprints() throws -> [String] {
        if let listFailure { throw listFailure }
        return pins.keys.sorted()
    }

    public func injectLoadFailure(_ failure: (any Error)?) {
        loadFailure = failure
    }

    public func injectSaveFailure(_ failure: (any Error)?) {
        saveFailure = failure
    }

    public func injectDeleteFailure(_ failure: (any Error)?) {
        deleteFailure = failure
    }

    public func injectListFailure(_ failure: (any Error)?) {
        listFailure = failure
    }
}
