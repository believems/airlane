import Foundation

// MARK: - 指纹归一化

/// 对端指纹归一化的单一实现（五面共用：设备组键、本地别名、信任指纹、
/// PIN 记忆、收藏）。取值规则：trim 空白 + 小写——同一指纹的大写与前后
/// 空白形态差异归到同一键值，各消费面不再出现键族分裂；非 hex 随机指
/// 纹原样保留为键（不剥字符，存量记忆条目零失联）。空输入归一化为空
/// 串。
public enum PeerFingerprintNormalization {
    /// 归一化指纹键值（空串即无指纹）。
    public static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 可选值归一化：nil 或归一化后为空的输入返回 nil。
    public static func normalizedOptional(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = normalized(value)
        return normalized.isEmpty ? nil : normalized
    }

    /// 两个指纹是否指向同一设备：双方归一化后非空且相等（空指纹恒不
    /// 匹配）。
    public static func fingerprintsMatch(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalized(lhs)
        let right = normalized(rhs)
        return !left.isEmpty && left == right
    }
}

// MARK: - 设备组键

/// 设备分组的组键（决策 25+29）：HTTPS 对端按归一化指纹成键——对端
/// 改名/换机型宣告不再导致组键漂移（收藏、多选、历史的记忆随之稳定）；
/// HTTP 对端的指纹跨启动随机漂移，降级 `alias|model|type` 复合键保持
/// 跨启动稳定。复合键组件归一化：trim + 小写 + 连续空白折叠，空组件
/// 落 "unknown"。
public enum DeviceGroupKey {
    /// 组键判据中指纹形态的最小长度：证书指纹（SHA-256 hex）为 64 字
    /// 符；设备名等短串即使全 hex 也不会被误判为指纹键。
    public static let fingerprintFormMinimumLength = 16

    /// 设备组键。`https` 对端取归一化指纹；HTTP 对端取复合键。
    public static func key(
        fingerprint: String,
        alias: String?,
        deviceModel: String?,
        deviceType: String?,
        https: Bool
    ) -> String {
        if https {
            let normalized = PeerFingerprintNormalization.normalized(fingerprint)
            if !normalized.isEmpty {
                return normalized
            }
        }
        return compositeKey(alias: alias, deviceModel: deviceModel, deviceType: deviceType)
    }

    /// `alias|model|type` 复合键（HTTP 对端组键与迁移匹配的对照形态）。
    public static func compositeKey(alias: String?, deviceModel: String?, deviceType: String?) -> String {
        "\(component(alias))|\(component(deviceModel))|\(component(deviceType))"
    }

    /// 复合键解回三组件；非复合形态（指纹键、分隔不足）返回 nil。
    public static func compositeComponents(_ key: String) -> (alias: String, model: String, type: String)? {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        return (String(parts[0]), String(parts[1]), String(parts[2]))
    }

    /// 键是否已是指纹形态：不含复合分隔符且足够长。复合键恒含两个
    /// "|"（组件归一化后非空）；短串（设备名撞形）按复合形态处理。迁
    /// 移器用本判据做幂等短路。
    public static func isFingerprintForm(_ key: String) -> Bool {
        guard !key.contains("|") else { return false }
        return key.count >= fingerprintFormMinimumLength
    }

    private static func component(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "unknown" }
        return trimmed.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
}

// MARK: - 显示名链

/// 设备显示名的单源决策：本地别名 > 对端 alias。键为设备组键（HTTPS
/// 对端即归一化指纹、HTTP 对端即复合键），与组键、收藏、多选、历史同
/// 族——对端改名不改键，本地别名跨改名稳定。
public enum DeviceDisplayName {
    public static func resolve(aliasTable: [String: String], groupKey: String, peerAlias: String) -> String {
        if let localAlias = aliasTable[groupKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !localAlias.isEmpty {
            return localAlias
        }
        return peerAlias
    }
}
