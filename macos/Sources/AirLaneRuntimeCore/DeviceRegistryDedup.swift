import Foundation

// MARK: - 设备注册表同设备去重

/// 设备注册表条目的去重键镜像（纯数据，零 AppKit 依赖）：id=注册表键
/// （指纹形态或 manual: 占位），compositeKey 与
/// `DeviceGroupKey.compositeKey` 同源产出（alias|model|type 归一化复
/// 合键），endpoint=归一化 ip+port。App 层从 Device 映射入本形态，策略
/// 层只消费键值与时间事实，SelfTest 无需 AppKit 即可覆盖矩阵。
public struct DeviceRegistryEntry: Sendable, Equatable {
    public let id: String
    public let compositeKey: String
    public let endpoint: String
    public let lastSeen: Date

    public init(id: String, compositeKey: String, endpoint: String, lastSeen: Date) {
        self.id = id
        self.compositeKey = compositeKey
        self.endpoint = endpoint
        self.lastSeen = lastSeen
    }
}

/// 设备注册表同设备去重策略（单源）：同一物理设备换指纹（重启换证
/// 书、HTTP 指纹跨启动漂移）入册时取代旧条目而非新增，离线残余不再
/// 堆积。取代判据只有两类键控语义可判定同设备的形态：
/// ① 同端点（归一化 ip+port 相等）：同机同端口只有一个监听者，端点
///    相等即同一物理设备——换证残余无条件被新条目取代，旧条目在线与
///    否不豁免（含 manual: 占位物化条目，其配置档由探测/物化链路自
///    愈）。
/// ② 同复合键（alias|model|type）且旧条目已过在线窗：同款同名的离线
///    旧指纹是换指纹残余；在线窗内的旧条目可能是同名同型号的兄弟设
///    备，保留（多候选分行呈现由菜单层承担）。
/// 注册表键控本身不动（键=Device.id 指纹形态），本策略只决定「新条目
/// 入册时哪些旧条目让位」，不参与协议宣告。
public enum DeviceRegistryDedup {
    /// 端点归一化：剥 IPv4-mapped IPv6 前缀（::ffff:）、trim、小写后与
    /// 端口拼键——同一监听端点的书写形态差异归到同一键值。
    public static func normalizedEndpoint(ip: String, port: Int) -> String {
        var value = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("::ffff:") {
            value = String(value.dropFirst("::ffff:".count))
        }
        return "\(value.lowercased())|\(port)"
    }

    /// 新条目入册时应被取代（移除）的现存条目 id 集合；同 id 不取代
    /// （那是原位更新而非堆积），异端点且异复合键的条目不涉。
    public static func supersededIDs(
        existing: [DeviceRegistryEntry],
        incoming: DeviceRegistryEntry,
        onlineTimeout: TimeInterval,
        now: Date
    ) -> Set<String> {
        var superseded = Set<String>()
        for entry in existing where entry.id != incoming.id {
            if entry.endpoint == incoming.endpoint {
                superseded.insert(entry.id)
                continue
            }
            let isOffline = now.timeIntervalSince(entry.lastSeen) > onlineTimeout
            if isOffline && entry.compositeKey == incoming.compositeKey {
                superseded.insert(entry.id)
            }
        }
        return superseded
    }

    /// 全量装载收敛（启动恢复持久化注册表时用）：按 lastSeen 升序逐条
    /// 入册（新条目后入、取代先入的陈旧条目），返回应保留的 id 集合——
    /// 历史版本堆积的换指纹残余在装载时一次性收敛为最新一条。
    public static func survivorIDs(
        entries: [DeviceRegistryEntry],
        onlineTimeout: TimeInterval,
        now: Date
    ) -> Set<String> {
        let ordered = entries.sorted { $0.lastSeen < $1.lastSeen }
        var survivors: [String: DeviceRegistryEntry] = [:]
        for entry in ordered {
            for id in supersededIDs(
                existing: Array(survivors.values),
                incoming: entry,
                onlineTimeout: onlineTimeout,
                now: now
            ) {
                survivors.removeValue(forKey: id)
            }
            survivors[entry.id] = entry
        }
        return Set(survivors.keys)
    }
}
