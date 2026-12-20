import Foundation

// MARK: - 迁移输入

/// 迁移器所需的设备事实（组键计算三源+分派+候选排序）：设备结构本身
/// 属于 app 层，这里只携带组键与匹配所需字段，保持纯函数可测。
public struct DeviceGroupKeyMigrationSource: Sendable, Equatable {
    public let fingerprint: String
    public let alias: String
    public let deviceModel: String?
    public let deviceType: String?
    public let https: Bool
    public let lastSeen: Date

    public init(
        fingerprint: String,
        alias: String,
        deviceModel: String?,
        deviceType: String?,
        https: Bool,
        lastSeen: Date
    ) {
        self.fingerprint = fingerprint
        self.alias = alias
        self.deviceModel = deviceModel
        self.deviceType = deviceType
        self.https = https
        self.lastSeen = lastSeen
    }

    /// 该设备的当前组键（键函数分派同源）。
    public var groupKey: String {
        DeviceGroupKey.key(
            fingerprint: fingerprint,
            alias: alias,
            deviceModel: deviceModel,
            deviceType: deviceType,
            https: https
        )
    }

    /// 该设备的复合键（迁移匹配对照形态；HTTPS 对端旧键即此形态）。
    public var compositeKey: String {
        DeviceGroupKey.compositeKey(alias: alias, deviceModel: deviceModel, deviceType: deviceType)
    }
}

// MARK: - 迁移结果

/// 一次迁移面（收藏/多选/历史等任一集合）的迁移结果。
public struct DeviceGroupKeyMigrationOutcome: Equatable, Sendable {
    /// 迁移后的键集合（保持输入次序、去重；已是新形态的键原样保留）。
    public let keys: [String]
    /// 无匹配设备而丢弃的旧键（如实丢弃，供一次性摘要与活动记录）。
    public let dropped: [String]
    /// 发生了实质形态变化的键对（旧键 → 新键）。
    public let remapped: [(oldKey: String, newKey: String)]

    public init(keys: [String], dropped: [String], remapped: [(oldKey: String, newKey: String)]) {
        self.keys = keys
        self.dropped = dropped
        self.remapped = remapped
    }

    /// 空结果（输入为空或全为新形态时的等价短路形态）。
    public init() {
        self.init(keys: [], dropped: [], remapped: [])
    }

    public static func == (lhs: DeviceGroupKeyMigrationOutcome, rhs: DeviceGroupKeyMigrationOutcome) -> Bool {
        lhs.keys == rhs.keys && lhs.dropped == rhs.dropped
            && lhs.remapped.map(\.oldKey) == rhs.remapped.map(\.oldKey)
            && lhs.remapped.map(\.newKey) == rhs.remapped.map(\.newKey)
    }
}

// MARK: - 迁移器

/// 旧组键（复合形态）到当前键形态（指纹/复合分派）的迁移纯函数。迁移
/// 规则：
/// 1. 键已是指纹形态（`DeviceGroupKey.isFingerprintForm`）→ 原样保留，
///    幂等短路，重复启动零重复迁移。
/// 2. 复合形态键按 alias|model|type 匹配当前设备源；命中取组内候选排序
///    首选（lastSeen 最新——组行主候选的排序语义），映射到该设备的当前
///    组键（HTTPS 对端即指纹键；HTTP 对端的当前键即同形态复合键，恒等
///    映射）。
/// 3. 匹配不上 → 如实丢弃（丢弃键随结果携带，由调用方生成一次性摘要
///    与持久活动）。
public enum DeviceGroupKeyMigration {
    public static func migrate(
        _ legacyKeys: [String],
        sources: [DeviceGroupKeyMigrationSource]
    ) -> DeviceGroupKeyMigrationOutcome {
        guard !legacyKeys.isEmpty else { return DeviceGroupKeyMigrationOutcome() }

        var keys: [String] = []
        var dropped: [String] = []
        var remapped: [(oldKey: String, newKey: String)] = []
        var seen = Set<String>()

        for legacyKey in legacyKeys {
            guard !legacyKey.isEmpty else { continue }
            if DeviceGroupKey.isFingerprintForm(legacyKey) {
                if seen.insert(legacyKey).inserted {
                    keys.append(legacyKey)
                }
                continue
            }
            guard let chosen = preferredSource(matchingCompositeKey: legacyKey, in: sources) else {
                dropped.append(legacyKey)
                continue
            }
            let newKey = chosen.groupKey
            // 恒等映射（HTTP 对端旧键即当前键）不是实质迁移——不记
            // remap，幂等判据自然短路。
            if newKey != legacyKey {
                remapped.append((legacyKey, newKey))
            }
            if seen.insert(newKey).inserted {
                keys.append(newKey)
            }
        }
        return DeviceGroupKeyMigrationOutcome(keys: keys, dropped: dropped, remapped: remapped)
    }

    /// 复合键匹配的组内候选排序：lastSeen 最新者优先（多候选组取排序
    /// 首选——组行主候选的组内排序语义）。
    private static func preferredSource(
        matchingCompositeKey compositeKey: String,
        in sources: [DeviceGroupKeyMigrationSource]
    ) -> DeviceGroupKeyMigrationSource? {
        sources
            .filter { $0.compositeKey == compositeKey }
            .max { $0.lastSeen < $1.lastSeen }
    }
}
