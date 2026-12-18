// The Swift Programming Language
// https://docs.swift.org/swift-book

import Cocoa
import AirLaneDragHandoff
import AirLaneConsoleSupport
import AirLaneDiscoverySupport
import AirLaneRuntimeCore
import ServiceManagement
import IOKit.pwr_mgt
import Network
import UniformTypeIdentifiers
import UserNotifications
import Darwin

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, DropTargetViewDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    private let appStartedAt = Date()
    
    // Persistent Fingerprint
    // Persistent Fingerprint (Will be overwritten by real cert fingerprint)
    var fingerprint: String = UUID().uuidString
    
    lazy var discoveryService = UDPDiscoveryService(fingerprint: fingerprint, protocolType: preferredLocalProtocol)
    let runtimeEvents = RuntimeEventHub()
    lazy var transferCoordinator = TransferCoordinator(events: runtimeEvents)
    let runtimeConfigurationStore = RuntimeConfigurationStore(
        fileURL: RuntimeConfigurationStore.defaultFileURL()
    )
    /// 接收 PIN 秘密存储（生产 Keychain 实现）：协议注入形态，测试与
    /// 自动化换内存实现。秘密值永不进入日志、快照与通知正文。
    let pinSecretStore: PinSecretStoring = KeychainPinSecretStore()
    /// 对端 PIN 记忆存储（App 级单例，跨网络栈重建存活）：发送侧按对
    /// 端指纹记忆 PIN——FileSender 每次重建经 setPeerPinStore 重注入。
    /// PIN 值永不进入日志、快照与通知正文。
    let peerPinStore: PeerPinStoring = KeychainPeerPinStore()
    /// 自动链路（.silent）PIN 拒绝的单次去抖通知状态：键=归一化指纹，
    /// 内存态（不进快照不进配置）；同键会话内只提醒一次，该设备任一
    /// 发送成功后清除可再提醒。
    private var peerPinNoticeDebounce = PeerPinNoticeDebounce()
    /// 对端 PIN 记忆列表（设置窗 Trusted Devices 页 Remembered PINs 分
    /// 区数据源缓存）：异步读 store 后缓存，快照同步消费；值永不入快
    /// 照——只带指纹与别名与状态。
    private var rememberedPinSummaries: [AirLaneRememberedPinSummary] = []
    /// 对端 PIN 记忆存储可用性缓存（storageAvailable 探针）：不可用时
    /// Trusted Devices 页显示状态行并禁列清单。
    private var isPeerPinStorageAvailable = true
    /// 接收 PIN 存储状态（设置页三态内联渲染的数据源；秘密值永不在此
    /// 出现）。读取失败置 unavailable 并经 console 活动留痕——fail-open
    /// 的强制可见底线，不依赖任何通知门控。
    private var receiverPinStatus: AirLaneReceiverPinStatus = .notSet
    lazy var transferHistoryStore: TransferHistoryStore? = try? TransferHistoryStore(
        fileURL: TransferHistoryStore.defaultFileURL()
    )
    let transferArtifactStore = TransferArtifactStore(
        directoryURL: TransferArtifactStore.defaultDirectoryURL()
    )
    var runtimeConfiguration = AirLaneRuntimeConfiguration()
    let notificationService = NotificationService()
    private var pendingIncomingRequest: TransferRequest?
    /// 最近一次到达的剪贴板文本：写入剪贴板时暂存，接收完成通知消费后清空。
    private var recentIncomingClipboardText: String?
    /// 最近一次到达的剪贴板图片：接收侧短路写回时暂存，接收完成通知
    /// 消费后清空（对齐文本侧模式）。
    private var recentIncomingClipboardImage: Data?
    private var hasBootstrappedRuntimePersistence = false
    private var runtimeEventTask: Task<Void, Never>?
    private var runtimeConfigurationSaveTask: Task<Void, Never>?
    var runtimeTransfersByID: [UUID: TransferRecord] = [:]
    /// 活跃拖放批次句柄：批次任务存活期间，经 transferChanged 事件按
    /// ID 收集的批内会话集合与最新有进度事件的焦点会话——驱动 dropZone
    /// 批次聚合进度（进度消费为事件驱动按 ID 路由，规避单回调在多会话
    /// 下后设者覆盖前者的互串缺陷）。
    private var dropBatchSessionIDs: Set<UUID> = []
    private var dropBatchFocusSessionID: UUID?
    private var isDropBatchRunning = false
    /// 当前拖放批次的批代 token：didPerformDrop 生成、批次收尾清空——
    /// 非 nil ⟺ isDropBatchRunning。批内会话构造时透传该 token，DropZone
    /// 面板挂点（接受/取消回调门、事件桥入批）以「source 为 dropZone 且
    /// token 匹配当前批」判会话归属：批外 dropZone 会话（控制台重试，
    /// token 为 nil）不再误入当前批——不误取消批次计时器、不误置接受
    /// 位、不误弹 Cancelled、不污染聚合进度。
    private var dropBatchScope: UUID?
    /// 拖放批次接受位（批次专属）：8s 宽限计时只读本位，不读收发共用
    /// 状态——接收会话进行不阻断拖放批次的面板后台化。
    private var isDropBatchAccepted = false
    private var runtimeHistory: [TransferRecord] = []
    private var runtimeLogTail: [String] = []
    private var transferServerHealth = TransferServerHealthSnapshot(
        isListening: false,
        isHTTPS: false,
        activeSessionCount: 0,
        listenerState: "stopped",
        effectivePort: nil
    )
    /// 传输监听终态失败分类（可见化文案二形判据）：端口候选全耗尽
    /// （EADDRINUSE 连败）与其他失败（证书/参数/EACCES 类非端口错
    /// 误）——两类处置指引不同，菜单短文案与设置页长指引按类派生。
    /// nil＝无终态失败。
    var transferListenFailureKind: TransferListenFailureKind?
    /// 已回写到发现宣告的传输端口（Int?，nil＝未回写/终态停发）：
    /// 健康快照流经此状态对齐 UDPDiscoveryService.announcedPort，发现
    /// 服务重启时按此恢复回写值防宣告端口漂移。
    private var lastAnnouncedTransferPort: Int?
    private var notificationAuthorizationDenied = false
    private var isNetworkPathSatisfied = true
    private var lastDiagnosticsAt: Date?
    private var isDiagnosticsRunning = false
    private var diagnosticsError: String?
    /// 诊断结果 sheet 呈现位：诊断完成置 true 经快照透传驱动设置窗内
    /// sheet 弹出（窗内模态，不锁全 app）；关闭经 dismissDiagnosticsResult
    /// action 复位。双入口（状态页总览胶囊+设置诊断工具区行）同链。
    private var isDiagnosticsResultPresented = false
    private var activePowerAssertionReasons: Set<String> = []
    lazy var transferServer = HTTPTransferServer(
        fingerprint: fingerprint,
        transferCoordinator: transferCoordinator
    )
    let webShareService = WebShareService()
    private var webShareServer: WebShareServer?
    var webShareStateCache = WebShareState.inactive
    var webShareListenError: String?
    private var webShareAutoAccept = false
    private var webSharePin: String?
    /// 出站传输队列（K=3 全局约束）：FileSender 与多目标编排器共用同一
    /// 实例，出站会话并发上限与批次派发受同一席位约束。
    let outboundTransferQueue = OutboundTransferQueue()
    lazy var fileSender = FileSender(
        fingerprint: fingerprint,
        localProtocol: preferredLocalProtocol,
        transferCoordinator: transferCoordinator,
        artifactStore: transferArtifactStore,
        queue: outboundTransferQueue
    )
    /// 多选批次编排器（sendToSelectedGroups 消费）：与 FileSender
    /// 共享出站队列，失败码归类复用 FileSender.failureCode。
    lazy var multiTargetSendCoordinator = MultiTargetSendCoordinator(
        queue: outboundTransferQueue,
        failureCodeResolver: { FileSender.failureCode(from: $0) }
    )
    lazy var clipboardSender = ClipboardSender(fileSender: fileSender)
    let clipboardService = ClipboardService()
    let screenshotWatcher = ScreenshotWatcher()
    
    // UI Components
    var dropZoneWindow: DropZoneWindow!
    var isRequestingInBackground = false
    var isStatusMenuOpen = false
    var pendingStatusMenuRefresh = false
    /// 拖放会话作用域的状态栏按钮拖放目标（会话开始挂载、清理时配
    /// 对移除）——常驻子视图会把 NSStatusBarButton 的系统 replicant
    /// 快照锁死在高成本子视图合成路径上，自维持重绘风暴。
    private var transientDropTargetView: DropTargetView?
    private var settingsWindowController: AirLaneSettingsWindowController?
    private var sharingServicePicker: NSSharingServicePicker?
    private let quickLookController = AirLaneQuickLookController()
    private var settingsWindowRelativeTimeTimer: Timer?
    private var recentConsoleActivities: [AirLaneActivitySummary] = []
    private let maxRecentConsoleActivities = 5
    private let connectivityConsoleActivityTitles: Set<String> = [
        "Device reachable",
        "Device registered",
        "Device discovered",
        "Device updated",
    ]
    /// PIN 存储状态警示的去重集合：接收闸高频路径每次 prepare-upload
    /// 都可能读取失败，同条目替换（同 title+detail 只保最新一条）避免
    /// 活动列表被同一警示刷屏。
    private let pinStatusConsoleActivityTitles: Set<String> = [
        "PIN storage unavailable",
    ]
    /// 终止序列已启动标志：置位与 quit 行落盘同点发生（菜单 quit() 先
    /// 置位后落盘，兜底路径经 recordQuitActionIfTerminationNotStarted
    /// 置位即落盘）。applicationShouldTerminate 与终止信号 handler 见
    /// true 即跳过记录——多路径并发到达时 quit 行只落一次。
    private var isQuitting = false
    /// 终止信号源（SIGTERM/SIGINT）：持有引用防 dispatch source 释放
    /// 停摆；进程级常驻，不 cancel。
    private var terminationSignalSources: [DispatchSourceSignal] = []
    
    // 🔋 功耗优化：广播与清理定时器（连接设备后停止）
    private var broadcastTimer: Timer?
    private var cleanupTimer: Timer?
    private var selectedTargetFreshnessTimer: Timer?
    private var selectedTargetRecoveryTimer: Timer?
    private var discoveryRefreshCompletionWorkItem: DispatchWorkItem?
    private var isDiscoveryRefreshing = false
    private var discoveryRefreshSummary = "Ready to refresh devices"
    private let networkPathMonitor = NWPathMonitor()
    private let networkPathMonitorQueue = DispatchQueue(label: "com.airlane.network-path", qos: .utility)
    private var lastNetworkPathSignature: String?
    private var wakeObserver: NSObjectProtocol?
    private var appActivationObserver: NSObjectProtocol?
    private var notificationAuthorizationRecheckTask: Task<Void, Never>?
    private var hasStartedNetworkingStack = false
    private var isPublishingPreferredDiscoveryHosts = false
    private var isRestartingDiscovery = false
    private var manualPeerProbeTask: Task<Void, Never>?
    private var lastDiscoveryRestartAt: Date = .distantPast
    private let discoveryRestartCooldown: TimeInterval = 2.0
    
    // Wakelock & Launch at Login
    private var wakelockAssertionID: IOPMAssertionID = 0
    // 开机启动态缓存：SMAppService().status 是主线程同步 XPC（采样实锤
    // 的阻塞源），而设置窗快照高频读取；启动后台回填一次，开关变更点
    // 失效后异步回填并刷设置窗。缓存未就绪（nil）按未启用呈现。
    private var launchAtLoginEnabledCache: Bool?
    private var isLaunchAtLoginEnabled: Bool {
        launchAtLoginEnabledCache ?? false
    }

    /// 后台回填开机启动态缓存：XPC 查询离开主线程，完成后回主线程写
    /// 缓存并刷设置窗。启动一次 + 开关变更点/激活补查各触发。回填携带
    /// 代数序号：快切场景（变更点连续触发两次回填）下仅最新序号的结果
    /// 落缓存——先发出的旧查询后返回时不覆盖新查询已写入的值。
    private var launchAtLoginStatusGeneration = 0
    private func refreshLaunchAtLoginStatusCache() {
        guard #available(macOS 13.0, *) else { return }
        launchAtLoginStatusGeneration += 1
        let generation = launchAtLoginStatusGeneration
        Task.detached(priority: .utility) { [weak self] in
            let enabled = SMAppService().status == SMAppService.Status.enabled
            await MainActor.run { [weak self] in
                guard let self, generation == self.launchAtLoginStatusGeneration else { return }
                self.launchAtLoginEnabledCache = enabled
                self.refreshSettingsWindowIfNeeded()
            }
        }
    }
    
    // Auto Update Preference
    private var isAutoUpdateEnabled: Bool {
        get { UpdateService.savedAutoUpdatePreference }
        set {
            UserDefaults.standard.set(newValue, forKey: UpdateService.autoUpdateDefaultsKey)
            UpdateService.shared.configureAutoUpdate(enabled: newValue)
            updateMenu()
        }
    }
    
    // Auto clipboard sync is disabled by default.
    private var isAutoClipboardSyncEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "auto_clipboard_sync_enabled") }
        set {
            UserDefaults.standard.set(newValue, forKey: "auto_clipboard_sync_enabled")
            if hasBootstrappedRuntimePersistence {
                runtimeConfiguration.clipboardSyncEnabled = newValue
                persistRuntimeConfiguration()
            }
            updateMenu()
        }
    }

    private let autoScreenshotSyncStorage = "auto_screenshot_sync_enabled_v1"
    private var isAutoScreenshotSyncEnabled: Bool {
        get {
            let defaults = UserDefaults.standard
            if defaults.object(forKey: autoScreenshotSyncStorage) == nil {
                return isAutoClipboardSyncEnabled
            }
            return defaults.bool(forKey: autoScreenshotSyncStorage)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: autoScreenshotSyncStorage)
            if hasBootstrappedRuntimePersistence {
                runtimeConfiguration.clipboardImageSyncEnabled = newValue
                persistRuntimeConfiguration()
            }
            updateMenu()
        }
    }

    private var isScreenshotFileSyncEnabled: Bool {
        runtimeConfiguration.screenshotSyncEnabled
    }

    private var isUnifiedClipboardSyncEnabled: Bool {
        isAutoClipboardSyncEnabled && isAutoScreenshotSyncEnabled
    }

    private var preferredLocalProtocol: ProtocolType {
        get {
            if let override = ProcessInfo.processInfo.environment["AIRLANE_LOCAL_PROTOCOL"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               let protocolType = ProtocolType(rawValue: override) {
                return protocolType
            }
            guard let rawValue = UserDefaults.standard.string(forKey: localProtocolPreferenceStorage),
                  let protocolType = ProtocolType(rawValue: rawValue) else {
                return .https
            }
            return protocolType
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: localProtocolPreferenceStorage)
            if hasBootstrappedRuntimePersistence {
                runtimeConfiguration.transportPreference = newValue == .http ? .httpCompatibility : .https
                persistRuntimeConfiguration()
            }
            updateMenu()
        }
    }
    
    let broadcastSelectionKey = "broadcast"
    private let selectedGroupKeyStorage = "selected_device_group_key_v2"
    private let selectedGroupKeysStorage = "selected_device_group_keys_v3"
    private let historyGroupKeysStorage = "history_device_group_keys_v2"
    private let preferredGroupCandidateStorage = "preferred_device_ids_by_group_v2"
    private let localProtocolPreferenceStorage = "local_protocol_preference_v2"
    private let knownDiscoveryHostsStorage = "known_discovery_hosts_v1"
    let deviceConflictOnlineWindow: TimeInterval = 90.0
    let deviceOnlineTimeout: TimeInterval = 75.0
    private let offlineDeviceTimeout: TimeInterval = 120.0
    private let selectedTargetRecoveryInterval: TimeInterval = 30.0
    private let maximumPreferredDiscoveryHosts = 12
    private let knownHostRetentionInterval: TimeInterval = 900.0
    // 上游 AirSend 的 Android 伴生仓（vendored fork 指向来源，非 AirLane 自有仓）
    private let androidCompanionRepository = "https://github.com/Avi7ii/AirSend"
    
    var devices: [String: Device] = [:] {
        didSet {
            saveDevices()
            dropStalePreferredDeviceIds()
            publishPreferredDiscoveryHostsIfActive()
            updateDiscoveryTimers()
            refreshSettingsWindowIfNeeded()
        }
    }
    
    // Legacy keys kept for one compatibility cycle.
    private var legacyHistoryDeviceIds: Set<String> {
        get {
            let array = UserDefaults.standard.stringArray(forKey: "history_device_ids") ?? []
            return Set(array)
        }
        set {
            UserDefaults.standard.set(Array(newValue), forKey: "history_device_ids")
        }
    }
    
    var historyDeviceGroupKeys: Set<String> {
        get {
            let array = UserDefaults.standard.stringArray(forKey: historyGroupKeysStorage) ?? []
            return Set(array)
        }
        set {
            UserDefaults.standard.set(Array(newValue), forKey: historyGroupKeysStorage)
        }
    }
    
    var preferredDeviceIdsByGroup: [String: String] = {
        UserDefaults.standard.dictionary(forKey: "preferred_device_ids_by_group_v2") as? [String: String] ?? [:]
    }() {
        didSet {
            UserDefaults.standard.set(preferredDeviceIdsByGroup, forKey: preferredGroupCandidateStorage)
        }
    }

    private var knownDiscoveryHosts: [String] {
        get {
            UserDefaults.standard.stringArray(forKey: knownDiscoveryHostsStorage) ?? []
        }
        set {
            UserDefaults.standard.set(newValue, forKey: knownDiscoveryHostsStorage)
            publishPreferredDiscoveryHostsIfActive()
        }
    }
    
    // Selection state: 多选集合（v3 键，"broadcast" 是合法成员）。启动时
    // 经 DeviceSelectionMigration 迁移：v3 数组非空原样读取；否则旧 v2
    // 单选键包单元素集合，命中即回写 v3 并清 v2 键；两者皆无保持广播
    // 默认（等价现状 ?? "broadcast"）。
    var selectedDeviceGroupKeys: Set<String> = {
        // 属性初始化早于 self 可用，键名用字面量（与原 v2 读法一致）。
        let defaults = UserDefaults.standard
        let v3Value = defaults.stringArray(forKey: "selected_device_group_keys_v3")
        let legacyValue = defaults.string(forKey: "selected_device_group_key_v2")
        let migrated = DeviceSelectionMigration.migratedKeys(v3Value: v3Value, legacyValue: legacyValue)
        let v3IsAuthoritative = !(v3Value ?? []).isEmpty
        let legacyMigrationHit = !v3IsAuthoritative && legacyValue != nil
        if legacyMigrationHit {
            // 迁移命中：回写 v3 数组并清 v2 键——v2 键不再写入。
            defaults.set(migrated, forKey: "selected_device_group_keys_v3")
            defaults.removeObject(forKey: "selected_device_group_key_v2")
        }
        return migrated.isEmpty ? ["broadcast"] : Set(migrated)
    }() {
        didSet {
            UserDefaults.standard.set(Array(selectedDeviceGroupKeys), forKey: selectedGroupKeysStorage)
            let selectedGroups = selectedDeviceGroupKeys.filter { $0 != broadcastSelectionKey }
            if !selectedGroups.isEmpty {
                var current = historyDeviceGroupKeys
                current.formUnion(selectedGroups)
                historyDeviceGroupKeys = current
            }
            if hasBootstrappedRuntimePersistence {
                runtimeConfiguration.preferredTargetID = selectedDeviceGroupKey
                persistRuntimeConfiguration()
            }
            updateMenu()
            refreshOpenMenuRowStates()
            updateWindowStatus()
            updateDiscoveryTimers()
            refreshSettingsWindowIfNeeded()
        }
    }

    /// 单选派生属性（集合口径的单目标视图）：菜单快照与点击路径消费
    /// 集合口径（`selectedDeviceGroupKeys`），本派生供非菜单单目标语境
    /// ——设置窗目标摘要（makeSettingsSnapshot）、
    /// runtimeConfiguration.preferredTargetID 持久化、截图信任守卫、发现定
    /// 时器与主机优先级策略。读按集合派生（含 broadcast 或空集 →
    /// broadcast、单成员直取、多成员取排序首个）；写镜像为单元素集合
    /// （迁移与忘记设备兜底写入路径）。
    var selectedDeviceGroupKey: String {
        get {
            if selectedDeviceGroupKeys.contains(broadcastSelectionKey) {
                return broadcastSelectionKey
            }
            let sorted = selectedDeviceGroupKeys.filter { $0 != broadcastSelectionKey }.sorted()
            return sorted.first ?? broadcastSelectionKey
        }
        set {
            selectedDeviceGroupKeys = [newValue]
        }
    }
    
    // Track connection state
    var connectingSelectionKey: String? = nil {
        didSet {
            updateMenu()
            refreshOpenMenuRowStates()
        }
    }
    
    func normalizeGroupComponent(_ raw: String?) -> String {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty {
            return "unknown"
        }
        let collapsed = value.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return collapsed
    }
    
    func shortFingerprint(_ id: String) -> String {
        String(id.suffix(6))
    }

    private func mergeKnownDiscoveryHosts(_ hosts: [String]) {
        var merged: [String] = []
        var seen = Set<String>()

        for host in hosts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !host.isEmpty {
            if seen.insert(host).inserted {
                merged.append(host)
            }
        }

        for host in knownDiscoveryHosts where seen.insert(host).inserted {
            merged.append(host)
        }

        if merged.count > 32 {
            merged = Array(merged.prefix(32))
        }

        knownDiscoveryHosts = merged
    }

    private func recordKnownDiscoveryHost(_ host: String) {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        mergeKnownDiscoveryHosts([normalized])
    }

    private func prioritizedDiscoveryHosts() -> [String] {
        var ordered: [String] = []
        var seen = Set<String>()

        let selectedHosts = devices.values
            .filter { deviceGroupKey(for: $0) == selectedDeviceGroupKey }
            .sorted { $0.lastSeen > $1.lastSeen }
            .map(\.ip)
        let liveHosts = devices.values
            .sorted { $0.lastSeen > $1.lastSeen }
            .map(\.ip)
        let gatewayHosts = LocalNetworkIdentity.defaultIPv4Gateway().map { [$0] } ?? []

        for host in selectedHosts + gatewayHosts + liveHosts + knownDiscoveryHosts {
            let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            ordered.append(normalized)
            if ordered.count == maximumPreferredDiscoveryHosts {
                break
            }
        }

        return ordered
    }

    private func publishPreferredDiscoveryHostsIfActive() {
        guard isPublishingPreferredDiscoveryHosts else { return }
        discoveryService.updatePreferredProbeHosts(prioritizedDiscoveryHosts())
    }

    private func probePreferredDiscoveryHosts(
        trigger: PreferredHostProbeTrigger,
        reason: String
    ) {
        guard PreferredHostProbePolicy.shouldProbe(for: trigger) else { return }
        discoveryService.probePreferredHosts(reason: reason)
    }

    private func retentionInterval(for device: Device) -> TimeInterval {
        if isConfiguredManualDevice(device) {
            return .infinity
        }
        if preferredLocalProtocol == .http && knownDiscoveryHosts.contains(device.ip) {
            return knownHostRetentionInterval
        }
        return offlineDeviceTimeout
    }

    private func isConfiguredManualDevice(_ device: Device) -> Bool {
        runtimeConfiguration.manualPeers.contains { peer in
            let configured = manualDevice(for: peer)
            return configured.id == device.id || (configured.ip == device.ip && configured.port == device.port)
        }
    }
    
    func isAndroidModuleDevice(_ device: Device) -> Bool {
        let alias = device.alias.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let type = (device.deviceType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // 双匹配：对端伴生模块存在 airlane/airsend 新旧两态别名，均需识别
        let isCompanionModuleAlias = alias.contains("airlane") || alias.contains("airsend")
        if isCompanionModuleAlias && (alias.contains("module") || alias.contains("android mod")) {
            return true
        }
        return isCompanionModuleAlias && type == "headless"
    }
    
    private func normalizedAndroidModuleModelName(_ rawModel: String?) -> String {
        let value = (rawModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            return "Android Device"
        }

        let lower = value.lowercased()
        if lower == "ossi" || lower == "pkx110" || lower == "op60f5l1" {
            return "OnePlus 13T"
        }
        
        var normalized = value.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        normalized = normalized.replacingOccurrences(of: "一加", with: "OnePlus")
        if normalized.hasPrefix("OnePlus"), normalized != "OnePlus" {
            let suffix = normalized.dropFirst("OnePlus".count).trimmingCharacters(in: .whitespaces)
            if !suffix.isEmpty {
                normalized = "OnePlus \(suffix)"
            }
        }
        
        return normalized
    }
    
    func displayName(for device: Device) -> String {
        if isAndroidModuleDevice(device) {
            return normalizedAndroidModuleModelName(device.deviceModel)
        }
        return device.alias
    }
    
    /// 规范化后的原始设备类型：图标匹配等与展示语言无关的消费方使用。
    private func settingsDeviceTypeRaw(for device: Device) -> String {
        (device.deviceType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 设备类型的用户可见名称：设备行副标题以 "\(type) • \(model)" 拼接渲染，
    /// 组合串无法查表，本地化必须在构造端完成。
    private func settingsDeviceTypeLabel(for device: Device) -> String {
        let label: String
        switch settingsDeviceTypeRaw(for: device) {
        case "mobile":
            label = "Phone"
        case "desktop":
            label = "Computer"
        case "tablet":
            label = "Tablet"
        case "server":
            label = "Server"
        case "web":
            label = "Web"
        case "headless":
            label = "Headless"
        default:
            label = "Device"
        }
        return AirLaneLocalization.localized(label)
    }

    private func makeSettingsDeviceSummaries(from groups: [DeviceGroupViewModel]) -> [AirLaneSettingsDeviceSummary] {
        groups.map { group in
            let primary = group.primary
            let model = isAndroidModuleDevice(primary)
                ? normalizedAndroidModuleModelName(primary.deviceModel)
                : ((primary.deviceModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            let version = primary.version.trimmingCharacters(in: .whitespacesAndNewlines)

            return AirLaneSettingsDeviceSummary(
                id: group.key,
                title: displayTitle(for: group),
                model: model.isEmpty ? settingsDeviceTypeLabel(for: primary) : model,
                deviceType: settingsDeviceTypeLabel(for: primary),
                deviceTypeRaw: settingsDeviceTypeRaw(for: primary),
                ipAddress: primary.ip,
                port: primary.port,
                protocolLabel: primary.https ? "HTTPS" : "HTTP",
                versionLabel: version,
                fingerprintSuffix: shortFingerprint(primary.id),
                peerCount: group.candidates.count,
                isSelected: selectedDeviceGroupKey == group.key,
                isManual: group.candidates.contains(where: isConfiguredManualDevice),
                isOnline: isDeviceOnline(primary)
            )
        }
    }

    private func makeTrustedPeerSummaries(from groups: [DeviceGroupViewModel]) -> [AirLaneTrustedPeerSummary] {
        runtimeConfiguration.trustedPeerFingerprints.map { trustedFingerprint in
            let matchedGroup = groups.first { group in
                group.candidates.contains {
                    DiscoveryIdentity.fingerprintsMatch($0.id, trustedFingerprint)
                }
            }
            let matchedDevice = matchedGroup?.candidates.first {
                DiscoveryIdentity.fingerprintsMatch($0.id, trustedFingerprint)
            }
            return AirLaneTrustedPeerSummary(
                id: trustedFingerprint,
                title: matchedGroup.map { displayTitle(for: $0) } ?? "Unknown device",
                fingerprintSuffix: shortFingerprint(trustedFingerprint),
                isOnline: matchedDevice.map { isDeviceOnline($0) } ?? false
            )
        }
        .sorted {
            if $0.isOnline != $1.isOnline {
                return $0.isOnline && !$1.isOnline
            }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// 传输记录字节串共享格式化器：ByteCountFormatter 逐条创建成本
    /// 不低且实例非线程安全，快照构建对历史逐条调用——主线程共享单一
    /// 实例（makeSettingsSnapshot/transferSummary 全程主线程调用，
    /// 线程限定在此声明，禁止跨线程复用）。
    private static let transferByteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private func transferSummary(_ record: TransferRecord) -> AirLaneTransferSummary {
        let fileTitle: String
        if record.files.count == 1 {
            fileTitle = record.files[0].name
        } else {
            fileTitle = "\(record.files.count) items"
        }
        let firstFile = record.files.first
        let fileKind = AirLaneTransferFileClassifier.classify(
            name: firstFile?.name ?? "",
            mimeType: firstFile?.mimeType ?? "",
            fileCount: record.files.count
        )
        let transferred = Self.transferByteFormatter.string(fromByteCount: record.transferredBytes)
        let total = Self.transferByteFormatter.string(fromByteCount: record.totalBytes)
        return AirLaneTransferSummary(
            id: record.id.uuidString,
            direction: record.direction.rawValue,
            source: record.source.rawValue,
            peerTitle: record.peer.alias,
            fileTitle: fileTitle,
            detail: record.files.prefix(3).map(\.name).joined(separator: ", "),
            fileKind: fileKind,
            status: record.status.rawValue,
            progress: record.progress,
            byteProgress: "\(transferred) of \(total)",
            startedAt: record.startedAt,
            savedPaths: record.files.compactMap(\.savedPath),
            previewText: record.previewText,
            failureMessage: record.failure?.message,
            canCancel: !record.status.isTerminal,
            canRetry: record.isRetryable,
            hasAvailableFiles: !transferURLs(for: record).isEmpty
        )
    }

    private func makeDiagnosticSummaries() -> [AirLaneDiagnosticSummary] {
        let downloadReady = FileManager.default.isWritableFile(atPath: configuredDownloadDirectory.path)
        let mediaReady = FileManager.default.isWritableFile(atPath: configuredMediaDirectory.path)
        let automationRunning = clipboardService.isRunning || isScreenshotFileSyncEnabled
        let screenshotStatus: (String, AirLaneConsoleHealthTone)
        switch screenshotWatcher.state {
        case .stopped:
            screenshotStatus = (isScreenshotFileSyncEnabled ? "Unavailable" : "Off", isScreenshotFileSyncEnabled ? .warning : .neutral)
        case .watching:
            screenshotStatus = ("Watching", .good)
        case .failed:
            screenshotStatus = ("Unavailable", .warning)
        }

        return [
            AirLaneDiagnosticSummary(
                id: "network",
                title: "Network path",
                value: isNetworkPathSatisfied ? "Available" : "Unavailable",
                detail: lastNetworkPathSignature,
                symbolName: isNetworkPathSatisfied ? "network" : "wifi.exclamationmark",
                tone: isNetworkPathSatisfied ? .good : .warning,
                action: nil
            ),
            AirLaneDiagnosticSummary(
                id: "receiver",
                title: "Receiver",
                value: transferServerHealth.isListening ? "Listening" : "Stopped",
                detail: receiverDiagnosticDetail,
                symbolName: "antenna.radiowaves.left.and.right",
                tone: transferServerHealth.isListening ? .good : .warning,
                action: nil
            ),
            AirLaneDiagnosticSummary(
                id: "tls",
                title: "TLS identity",
                value: transferServerHealth.isHTTPS && !fingerprint.isEmpty ? "Ready" : (preferredLocalProtocol == .http ? "Compatibility mode" : "Unavailable"),
                detail: shortFingerprint(fingerprint),
                symbolName: "checkmark.shield",
                tone: transferServerHealth.isHTTPS && !fingerprint.isEmpty ? .good : (preferredLocalProtocol == .http ? .neutral : .warning),
                action: nil
            ),
            AirLaneDiagnosticSummary(
                id: "storage",
                title: "Storage",
                value: downloadReady && mediaReady ? "Writable" : "Needs attention",
                detail: "Downloads and media destinations",
                symbolName: "externaldrive",
                tone: downloadReady && mediaReady ? .good : .warning,
                action: nil
            ),
            AirLaneDiagnosticSummary(
                id: "notifications",
                title: "Notifications",
                value: !runtimeConfiguration.notificationsEnabled
                    ? "Off"
                    : (notificationAuthorizationDenied ? "Denied by system" : "Allowed"),
                detail: notificationAuthorizationDenied
                    ? "Allow AirLane in System Settings notifications"
                    : "Incoming requests, transfer results, clipboard sync, and web share",
                symbolName: notificationAuthorizationDenied ? "bell.slash" : "bell",
                tone: runtimeConfiguration.notificationsEnabled && notificationAuthorizationDenied ? .warning : .good,
                action: notificationAuthorizationDenied ? .openNotificationSystemSettings : nil
            ),
            AirLaneDiagnosticSummary(
                id: "automation",
                title: "Automation",
                value: automationRunning ? "Active" : "Idle",
                detail: "Clipboard \(clipboardService.isRunning ? "on" : "off") · Screenshots \(screenshotStatus.0.lowercased())",
                symbolName: "bolt.horizontal.circle",
                tone: screenshotStatus.1,
                action: nil
            ),
            AirLaneDiagnosticSummary(
                id: "runtime",
                title: "Runtime",
                value: "Protocol v\(AirLaneRuntimeCapabilities.protocolVersion) · Config v\(airLaneConfigurationVersion) · History v\(TransferHistoryStore.schemaVersion)",
                detail: "Ports \(NetworkPorts.discoveryPort) / \(NetworkPorts.transferPort) · up \(AirLaneRelativeTimeFormatter.label(since: appStartedAt))",
                symbolName: "memorychip",
                tone: .good,
                action: nil
            )
        ]
    }

    // 操作日志门控（UserDefaults 持久化，循 airlane.ui.language.v1 先例
    // 即时读写）：无值默认开，GUI 侧开关以此处 UserDefaults 值为单一
    // 真相源。RuntimeConfiguration.operationLogEnabled 为配置镜像字段：
    // 开关变更（setOperationLogEnabled）与启动对齐
    // （bootstrapRuntimePersistence）时随真相源同步并落盘，持久化配置
    // 文件与 GUI 状态保持一致。
    private let operationLogStorage = "airlane.ui.operation-log.v1"
    private var isOperationLogEnabled: Bool {
        if UserDefaults.standard.object(forKey: operationLogStorage) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: operationLogStorage)
    }

    /// 用户动作日志单一入口：仅动作名（发布最小字段口径——不带文件
    /// 名/内容/设备名），时间戳由记录层自动附加；走 FileLogStore（与
    /// 网络日志同仓同轮转策略），开关关闭仅停操作日志、网络日志不受
    /// 影响。
    private func logUserAction(_ name: String) {
        Task {
            await UserActionLog.record(
                name,
                isEnabled: isOperationLogEnabled,
                store: FileLogStore.shared
            )
        }
    }

    private func recordConsoleActivity(
        title: String,
        detail: String,
        symbolName: String,
        tone: AirLaneConsoleHealthTone = .neutral
    ) {
        let item = AirLaneActivitySummary(
            id: UUID().uuidString,
            title: title,
            detail: detail,
            createdAt: Date(),
            symbolName: symbolName,
            tone: tone
        )
        if connectivityConsoleActivityTitles.contains(title),
           let existingIndex = recentConsoleActivities.firstIndex(where: {
               connectivityConsoleActivityTitles.contains($0.title) && $0.detail == detail
           }) {
            recentConsoleActivities.remove(at: existingIndex)
        }
        if pinStatusConsoleActivityTitles.contains(title),
           let existingIndex = recentConsoleActivities.firstIndex(where: {
               pinStatusConsoleActivityTitles.contains($0.title) && $0.detail == detail
           }) {
            recentConsoleActivities.remove(at: existingIndex)
        }
        recentConsoleActivities.insert(item, at: 0)
        if recentConsoleActivities.count > maxRecentConsoleActivities {
            recentConsoleActivities.removeLast(recentConsoleActivities.count - maxRecentConsoleActivities)
        }
        refreshSettingsWindowIfNeeded()
        scheduleNextSettingsWindowRelativeTimeRefresh()
    }

    private func consoleHealth(for visibleCount: Int) -> (title: String, detail: String, tone: AirLaneConsoleHealthTone) {
        let state = AirLaneLiveConnectionHealthPolicy.evaluate(
            networkAvailable: isNetworkPathSatisfied,
            receiverReady: transferServerHealth.isListening,
            activeTransferCount: runtimeTransfersByID.values.filter { !$0.status.isTerminal }.count,
            visibleDeviceCount: visibleCount
        )

        switch state {
        case .networkUnavailable:
            return ("Network unavailable", "Waiting for a usable network path", .warning)
        case .receiverStopped:
            return ("Receiver stopped", transferServerHealth.listenerState, .warning)
        case let .transferring(activeCount):
            return ("Transferring", "\(activeCount) active transfer\(activeCount == 1 ? "" : "s")", .good)
        case let .ready(visibleDeviceCount):
            if visibleDeviceCount > 0 {
                return ("Ready", "\(visibleDeviceCount) device\(visibleDeviceCount == 1 ? "" : "s") visible", .good)
            }
            return ("Ready", "Waiting for devices", .good)
        }
    }

    private var consolePreflightSummary: String {
        let mode = transferServerHealth.isHTTPS ? "HTTPS" : "HTTP compatibility"
        guard let lastDiagnosticsAt else { return "\(mode) · live state pending" }
        return "\(mode) · checked \(AirLaneRelativeTimeFormatter.label(since: lastDiagnosticsAt))"
    }

    /// 接收诊断行细节：在听显示「协议 · port 实际端口」（备选生效即
    /// 实际值，端口可见化消费面）；非在听显示监听状态串（failed 终态
    /// 原文可查）。
    private var receiverDiagnosticDetail: String {
        let mode = transferServerHealth.isHTTPS ? "HTTPS" : "HTTP"
        if transferServerHealth.isListening, let effectivePort = transferServerHealth.effectivePort {
            return "\(mode) · port \(effectivePort)"
        }
        return "\(mode) · \(transferServerHealth.listenerState)"
    }

    private func makeSettingsSnapshot() -> AirLaneSettingsSnapshot {
        let groups = buildDeviceGroups()
        let visibleGroupCount = groups.filter { group in
            group.candidates.contains { isDeviceOnline($0) }
        }.count
        let selectedGroup = groups.first(where: { $0.key == selectedDeviceGroupKey })
        let canSendToSelectedTarget: Bool
        let selectedTitle: String
        let selectedSubtitle: String

        if selectedDeviceGroupKey == broadcastSelectionKey {
            selectedTitle = "All Devices"
            selectedSubtitle = "Broadcast to every online device"
            canSendToSelectedTarget = visibleGroupCount > 0
        } else if let selectedGroup {
            selectedTitle = displayTitle(for: selectedGroup)
            selectedSubtitle = displaySubtitle(for: selectedGroup)
            canSendToSelectedTarget = selectedGroup.candidates.contains { isDeviceOnline($0) }
        } else {
            selectedTitle = "Target Offline"
            selectedSubtitle = "Choose another device or rescan"
            canSendToSelectedTarget = false
        }
        let health = consoleHealth(for: visibleGroupCount)
        let activeRecords = runtimeTransfersByID.values
            .filter { !$0.status.isTerminal }
            .sorted { $0.startedAt > $1.startedAt }
            .map(transferSummary)
        let sentHistory = runtimeHistory.filter { $0.direction == .outgoing }.map(transferSummary)
        let receivedHistory = runtimeHistory.filter { $0.direction == .incoming }.map(transferSummary)
        let screenshotStatus: String
        switch screenshotWatcher.state {
        case .stopped: screenshotStatus = "Off"
        case .watching: screenshotStatus = "Watching"
        case let .failed(message): screenshotStatus = message
        }

        return AirLaneSettingsSnapshot(
            clipboardSyncEnabled: isUnifiedClipboardSyncEnabled,
            screenshotSyncEnabled: isScreenshotFileSyncEnabled,
            launchAtLoginEnabled: isLaunchAtLoginEnabled,
            compatibilityModeEnabled: preferredLocalProtocol == .http,
            effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue,
            effectsSource: AirLaneVisualEffectsPreference.effectiveSource,
            silentLaunchEnabled: AirLaneSilentLaunchPreference.effectiveValue,
            discoveredDeviceCount: visibleGroupCount,
            rememberedDeviceCount: historyDeviceGroupKeys.count,
            isDiscoveryRefreshing: isDiscoveryRefreshing,
            discoveryRefreshSummary: discoveryRefreshSummary,
            selectedTargetTitle: selectedTitle,
            selectedTargetSubtitle: selectedSubtitle,
            selectedTargetIsBroadcast: selectedDeviceGroupKey == broadcastSelectionKey,
            canSendToSelectedTarget: canSendToSelectedTarget,
            protocolLabel: preferredLocalProtocol == .http ? "HTTP Compatibility" : "HTTPS Default",
            fingerprintSuffix: shortFingerprint(fingerprint),
            currentVersion: UpdateService.shared.currentVersion,
            nearbyDevices: makeSettingsDeviceSummaries(from: groups),
            healthTitle: health.title,
            healthDetail: health.detail,
            healthTone: health.tone,
            preflightSummary: consolePreflightSummary,
            recentActivities: recentConsoleActivities,
            activeTransfers: activeRecords,
            sentHistory: sentHistory,
            receivedHistory: receivedHistory,
            receivePolicy: runtimeConfiguration.receivePolicy.rawValue,
            notificationsEnabled: runtimeConfiguration.notificationsEnabled,
            incomingRequestNotificationsEnabled: runtimeConfiguration.incomingRequestNotificationsEnabled,
            transferResultNotificationsEnabled: runtimeConfiguration.transferResultNotificationsEnabled,
            clipboardSyncNotificationsEnabled: runtimeConfiguration.clipboardSyncNotificationsEnabled,
            webShareNotificationsEnabled: runtimeConfiguration.webShareNotificationsEnabled,
            operationLogEnabled: isOperationLogEnabled,
            notificationAuthorizationDenied: notificationAuthorizationDenied,
            pinEnabled: runtimeConfiguration.pinEnabled,
            receiverPinStatus: receiverPinStatus,
            downloadDestination: configuredDownloadDirectory.path,
            mediaDestination: configuredMediaDirectory.path,
            screenshotWatchFolder: ScreenshotWatcher.defaultCaptureDirectory().path,
            screenshotWatcherStatus: screenshotStatus,
            historyLimitPerDirection: runtimeConfiguration.historyLimitPerDirection,
            manualPeers: runtimeConfiguration.manualPeers.map {
                AirLaneManualPeerSummary(
                    id: $0.id,
                    alias: $0.alias,
                    endpoint: "\($0.address):\($0.port)",
                    fingerprintSuffix: $0.fingerprint.map(shortFingerprint)
                )
            },
            trustedPeers: makeTrustedPeerSummaries(from: groups),
            rememberedPins: rememberedPinSummaries,
            isPeerPinStorageAvailable: isPeerPinStorageAvailable,
            webShare: makeWebShareSummary(),
            transferListenError: transferListenFailureKind?.guidanceKey,
            diagnostics: makeDiagnosticSummaries(),
            diagnosticsUpdatedAt: lastDiagnosticsAt,
            isDiagnosticsRunning: isDiagnosticsRunning,
            isDiagnosticsResultPresented: isDiagnosticsResultPresented,
            logTail: runtimeLogTail
        )
    }

    private func makeWebShareSummary() -> AirLaneWebShareSummary {
        AirLaneWebShareSummary(
            active: webShareStateCache.active,
            mode: webShareStateCache.mode.rawValue,
            fileCount: webShareStateCache.files.count,
            totalBytes: webShareStateCache.files.reduce(0) { $0 + max(0, $1.size) },
            requests: webShareStateCache.requests.map { request in
                AirLaneWebShareRequestSummary(
                    id: request.sessionId,
                    deviceInfo: request.deviceInfo,
                    ip: request.ip,
                    pending: request.pending
                )
            },
            autoAccept: webShareStateCache.autoAccept,
            pin: webShareStateCache.pin,
            urls: webShareStateCache.active ? webShareLinkURLs : [],
            listenError: webShareListenError
        )
    }

    private func ensureSettingsWindowController() -> AirLaneSettingsWindowController {
        if let settingsWindowController {
            settingsWindowController.store.update(snapshot: makeSettingsSnapshot())
            scheduleRememberedPinRefreshOnWindowAccess()
            return settingsWindowController
        }

        let controller = makeSettingsWindowController()
        settingsWindowController = controller
        return controller
    }

    /// 构造新设置窗控制器（快照+Actions 装配+回调接线；不含挂主属性
    /// 与上屏——ensure 复用路径与 F3.1 热切换预建路径共用）。
    private func makeSettingsWindowController() -> AirLaneSettingsWindowController {
        let store = AirLaneSettingsStore(
            snapshot: makeSettingsSnapshot(),
            actions: .init(
                setClipboardSyncEnabled: { [weak self] enabled in
                    self?.setUnifiedClipboardSyncEnabled(enabled, showInfoIfEnabling: true)
                },
                setScreenshotSyncEnabled: { [weak self] enabled in
                    self?.setScreenshotFileSyncEnabled(enabled)
                },
                setLaunchAtLoginEnabled: { [weak self] enabled in
                    self?.setLaunchAtLoginEnabled(enabled)
                },
                setCompatibilityModeEnabled: { [weak self] enabled in
                    self?.setCompatibilityModeEnabled(enabled)
                },
                setLanguage: { [weak self] rawValue in
                    AirLaneLocalization.setCurrentLanguage(rawValue)
                    self?.notificationService.refreshCategories()
                    self?.installApplicationMainMenu()
                    self?.setupMenu()
                    self?.refreshSettingsWindowIfNeeded(forceRefresh: true)
                    self?.logUserAction("set-language")
                },
                setAppearance: { [weak self] rawValue in
                    AirLaneAppearance.setCurrentMode(rawValue)
                    AirLaneAppearance.applyStoredAppearance()
                    self?.logUserAction("set-appearance")
                },
                setEffectsEnabled: { [weak self] enabled in
                    self?.setVisualEffectsEnabled(enabled)
                },
                resetEffectsToSmartDefault: { [weak self] in
                    self?.resetVisualEffectsToSmartDefault()
                },
                setSilentLaunchEnabled: { [weak self] enabled in
                    self?.setSilentLaunchEnabled(enabled)
                },
                sendClipboardNow: { [weak self] in
                    self?.sendClipboard()
                },
                chooseFilesToSend: { [weak self] in
                    self?.chooseFilesToSend()
                },
                rescan: { [weak self] in
                    self?.performManualRescan(reopenMenu: false)
                },
                addDeviceByIP: { [weak self] in
                    self?.addDeviceByIP()
                },
                clearDiscoveredDevices: { [weak self] in
                    self?.clearDeviceHistory()
                },
                resetIdentity: { [weak self] in
                    self?.resetIdentity(nil)
                },
                selectBroadcastTarget: { [weak self] in
                    self?.selectedDeviceGroupKey = self?.broadcastSelectionKey ?? "broadcast"
                },
                selectDeviceTarget: { [weak self] groupKey in
                    self?.selectedDeviceGroupKey = groupKey
                },
                openAndroidRepository: { [weak self] in
                    self?.openAndroidRepository()
                },
                runDiagnostics: { [weak self] in
                    self?.runDiagnosticsFromConsole()
                },
                dismissDiagnosticsResult: { [weak self] in
                    self?.isDiagnosticsResultPresented = false
                    self?.refreshSettingsWindowIfNeeded()
                },
                setReceivePolicy: { [weak self] policy in
                    self?.setReceivePolicy(policy)
                },
                setNotificationsEnabled: { [weak self] enabled in
                    self?.setNotificationsEnabled(enabled)
                    self?.refreshNotificationAuthorizationStatus()
                },
                setIncomingRequestNotificationsEnabled: { [weak self] enabled in
                    self?.setIncomingRequestNotificationsEnabled(enabled)
                },
                setTransferResultNotificationsEnabled: { [weak self] enabled in
                    self?.setTransferResultNotificationsEnabled(enabled)
                },
                setClipboardSyncNotificationsEnabled: { [weak self] enabled in
                    self?.setClipboardSyncNotificationsEnabled(enabled)
                },
                setWebShareNotificationsEnabled: { [weak self] enabled in
                    self?.setWebShareNotificationsEnabled(enabled)
                },
                setOperationLogEnabled: { [weak self] enabled in
                    self?.setOperationLogEnabled(enabled)
                },
                openNotificationSystemSettings: { [weak self] in
                    self?.openNotificationSystemSettings()
                },
                setPinEnabled: { [weak self] enabled in
                    self?.setPinEnabled(enabled)
                },
                setPinCode: { [weak self] in
                    self?.showSetPinDialog()
                },
                setHistoryLimitPerDirection: { [weak self] limit in
                    self?.setHistoryLimitPerDirection(limit)
                },
                chooseWebShareFiles: { [weak self] in
                    self?.chooseWebShareFiles()
                },
                startWebReceive: { [weak self] in
                    self?.startWebReceive()
                },
                stopWebShare: { [weak self] in
                    self?.stopWebShare()
                },
                setWebShareAutoAccept: { [weak self] enabled in
                    self?.setWebShareAutoAccept(enabled)
                },
                setWebSharePin: { [weak self] in
                    self?.showSetWebSharePinDialog()
                },
                clearWebSharePin: { [weak self] in
                    self?.clearWebSharePin()
                },
                acceptWebShareRequest: { [weak self] sessionId in
                    self?.acceptWebShareRequest(sessionId)
                },
                declineWebShareRequest: { [weak self] sessionId in
                    self?.declineWebShareRequest(sessionId)
                },
                copyWebShareLink: { [weak self] url in
                    self?.copyWebShareLink(url)
                },
                trustKnownDevice: { [weak self] in
                    self?.showTrustDeviceDialog()
                },
                revokeTrustedPeer: { [weak self] fingerprint in
                    self?.revokeTrustedFingerprint(fingerprint)
                },
                clearRememberedPin: { [weak self] fingerprint in
                    self?.clearRememberedPin(fingerprint: fingerprint)
                },
                removeManualPeer: { [weak self] id in
                    self?.removeManualPeer(id: id)
                },
                selectDownloadDestination: { [weak self] in
                    self?.selectDestination(kind: .downloads)
                },
                selectMediaDestination: { [weak self] in
                    self?.selectDestination(kind: .media)
                },
                cancelTransfer: { [weak self] id in
                    self?.cancelTransfer(id: id)
                },
                retryTransfer: { [weak self] id in
                    self?.retryTransfer(id: id)
                },
                deleteHistory: { [weak self] id in
                    self?.deleteHistory(id: id)
                },
                clearHistory: { [weak self] direction in
                    self?.clearHistory(direction: direction)
                },
                previewTransfer: { [weak self] id, orderedIDs, sourceAnchors in
                    self?.previewTransfer(
                        id: id,
                        orderedIDs: orderedIDs,
                        sourceAnchors: sourceAnchors
                    )
                },
                revealTransfer: { [weak self] id in
                    self?.revealTransfer(id: id)
                },
                shareTransfer: { [weak self] id in
                    self?.shareTransfer(id: id)
                },
                exportLogs: { [weak self] in
                    self?.exportLogs()
                },
                clearLogs: { [weak self] in
                    self?.clearLogs()
                },
                restartRuntime: { [weak self] in
                    self?.restartRuntimeFromConsole()
                }
            )
        )
        let controller = AirLaneSettingsWindowController(store: store)
        controller.onWindowVisibilityChanged = { [weak self] isVisible in
            self?.setDockIconVisibleForSettingsWindow(isVisible)
        }
        controller.onWindowRenderingActivityChanged = { [weak self] isRendering in
            self?.updateSettingsWindowRelativeTimeTimer(isVisible: isRendering)
            if isRendering {
                self?.refreshSettingsWindowIfNeeded()
            }
        }
        controller.onWindowDidBecomeKey = { [weak self] in
            // 获焦只做即时补查，不加延迟二次查询：开窗通常伴随应用激活，激活路径已兜底，保持此路径最轻。
            self?.refreshNotificationAuthorizationStatus()
            // PIN 行内联状态强制可见底线：进入设置页即读一次秘密存储，
            // 不可用态（fail-open 的知情性要求）必现于当前页。
            // 对端 PIN 记忆列表同点位补查（Trusted Devices 页分区数据
            // 源——401 重记落地与孤儿在线态随获焦收敛）。
            if let self {
                Task {
                    await self.refreshReceiverPinStatus()
                    await self.refreshRememberedPinSummaries()
                }
            }
        }
        controller.onWindowRebuildRequested = { [weak self] preservedFrame in
            self?.rebuildSettingsWindow(preservingFrame: preservedFrame)
        }
        scheduleRememberedPinRefreshOnWindowAccess()
        return controller
    }

    /// 设置窗访问点（复用开窗/新建/换页重建）的对端 PIN 记忆列表补
    /// 装载：Keychain 读取是 actor 异步操作，快照构建是同步函数——
    /// 初始快照只能携带缓存态字段。冷启动装载（启动序列一次）后窗
    /// 外变化（别处落库/清除/外部删除）与获焦链未触达的形态（非激活
    /// 开窗不产生 become-key 等）由本点兜底收敛：fire-and-forget 装载
    /// 经 refreshSettingsWindowIfNeeded 的合并窗口推送（等值快照零渲
    /// 染代价）。
    private func scheduleRememberedPinRefreshOnWindowAccess() {
        Task { [weak self] in
            await self?.refreshRememberedPinSummaries()
        }
    }

    /// F3.1 双窗热切换换页重建（治深浅停摆+体感打磨——先建后切，消空
    /// 窗期与整窗消失感）：新窗 offscreen 预建（makeSettingsWindow-
    /// Controller 新建路径，不上屏）+预渲（prewarmOffscreen：v3 首帧
    /// 栅格置位+整窗强制渲——选中持久化先落保证新窗直渲目标页），
    /// ready 后同帧切换——旧窗摘回调+orderOut+close（释放链照旧）→
    /// 新窗上屏，观感=旧页瞬时替换（无双窗同屏、无空窗期）。预建同步
    /// 链内完成（重入窗口不存在：主线程独占，预建期间二次换页事件在
    /// 链后到达走新窗正常路径，选中最终态由持久化先落保证——通知合
    /// 并语义）；预建窗可控性异常退回关后建保底（fallbackCloseAnd-
    /// Rebuild）；热切换总耗时超 500ms 记日志（异常态观测锚，复测对
    /// 表）。reopen/静默启动/菜单入口走 ensure 路径零语义变化。
    private func rebuildSettingsWindow(preservingFrame preservedFrame: NSRect) {
        let startedAt = DispatchTime.now()

        let pendingController = makeSettingsWindowController()
        // 预建窗可控性判定：window 与 contentView 就绪（异常构造形态退
        // 回关后建保底——不卡死）。
        guard let pendingWindow = pendingController.window,
              pendingWindow.contentView != nil else {
            fallbackCloseAndRebuild(preservingFrame: preservedFrame)
            return
        }

        // 新窗 offscreen 预渲（不上屏）：首帧在栅格化置位形态下渲出。
        pendingController.prewarmOffscreen(preservingFrame: preservedFrame)

        // 同帧切换：旧窗摘回调（防关窗中间态，新窗 show 正回调恢复）
        // +close 释放，新窗上屏。
        let oldController = settingsWindowController
        if let oldController {
            oldController.onWindowVisibilityChanged = nil
            oldController.onWindowRenderingActivityChanged = nil
            oldController.onWindowDidBecomeKey = nil
            oldController.onWindowRebuildRequested = nil
        }
        settingsWindowController = pendingController
        oldController?.close()

        pendingController.showSettingsWindow(preservingFrame: preservedFrame)

        let elapsedMilliseconds = Double(
            DispatchTime.now().uptimeNanoseconds - startedAt.uptimeNanoseconds
        ) / 1_000_000
        if elapsedMilliseconds > 500 {
            logTransfer(
                "⚠️ [App] Settings window hot swap took \(Int(elapsedMilliseconds))ms (>500ms) — check for rendering anomalies"
            )
        }
    }

    /// 关后建保底路径（预建异常形态）：关旧窗→新建→上屏。
    private func fallbackCloseAndRebuild(preservingFrame preservedFrame: NSRect) {
        guard let oldController = settingsWindowController else { return }
        oldController.onWindowVisibilityChanged = nil
        oldController.onWindowRenderingActivityChanged = nil
        oldController.onWindowDidBecomeKey = nil
        oldController.onWindowRebuildRequested = nil
        settingsWindowController = nil
        oldController.close()

        let controller = ensureSettingsWindowController()
        controller.showSettingsWindow(preservingFrame: preservedFrame)
    }

    private func setDockIconVisibleForSettingsWindow(_ isVisible: Bool) {
        NSApp.setActivationPolicy(isVisible ? .regular : .accessory)
    }

    private func updateSettingsWindowRelativeTimeTimer(isVisible: Bool) {
        settingsWindowRelativeTimeTimer?.invalidate()
        settingsWindowRelativeTimeTimer = nil

        guard isVisible else { return }

        refreshSettingsWindowIfNeeded()
        scheduleNextSettingsWindowRelativeTimeRefresh()
    }

    private func scheduleNextSettingsWindowRelativeTimeRefresh(now: Date = Date()) {
        settingsWindowRelativeTimeTimer?.invalidate()
        settingsWindowRelativeTimeTimer = nil

        guard settingsWindowController?.window?.isVisible == true,
              let nextRefreshDate = AirLaneRelativeTimeFormatter.nextLabelChangeDate(
                for: recentConsoleActivities.map(\.createdAt)
                    + runtimeTransfersByID.values.map(\.startedAt)
                    + runtimeHistory.map(\.startedAt)
                    + [lastDiagnosticsAt].compactMap { $0 },
                now: now
              ) else {
            return
        }

        let interval = max(1, nextRefreshDate.timeIntervalSince(now))
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                // 跳变点刷新进 300ms 合并窗口：相对时间标签分钟粒度，
                // 300ms 合并延迟无感知；等值快照不再强发刷新（标签在
                // 快照数据不变时保持旧文案，至下次数据变化随快照更新）。
                self?.refreshSettingsWindowIfNeeded()
                self?.scheduleNextSettingsWindowRelativeTimeRefresh()
            }
        }
        timer.tolerance = min(3, interval * 0.2)
        settingsWindowRelativeTimeTimer = timer
    }

    private var settingsWindowRefreshCoalesceWorkItem: DispatchWorkItem?
    /// 快照刷新合并窗口：设置窗渲染期间的 40+ 刷新调用点（菜单动作、
    /// 设备上下线、活动入记录等）在 300ms 内合并为一次快照构建——快
    /// 照含设备分组重建与多表映射，高频风暴会与 UI 渲染争抢主线程。
    /// trailing 语义：窗口内最后状态在执行点一次性刷出，状态最终一致；
    /// 执行点重查渲染活动闸（窗口到期时窗可能已关闭）。
    private let settingsWindowRefreshCoalesceInterval: TimeInterval = 0.3

    func refreshSettingsWindowIfNeeded(forceRefresh: Bool = false) {
        guard let controller = settingsWindowController,
              controller.isActivelyRenderingContent else {
            return
        }
        // forceRefresh 直刷不节流：调用点仅语言切换（即刻生效语义），
        // 顺带取消待合并刷新避免重复构建；等值快照不再强发刷新——语
        // 言即时生效由视图层 language id 重建承担，相对时间标签分钟
        // 粒度、跳变点刷新进合并窗口（等值时标签保持旧文案，随下次快
        // 照变化更新）。
        if forceRefresh {
            settingsWindowRefreshCoalesceWorkItem?.cancel()
            settingsWindowRefreshCoalesceWorkItem = nil
            controller.store.update(snapshot: makeSettingsSnapshot())
            return
        }
        guard settingsWindowRefreshCoalesceWorkItem == nil else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.settingsWindowRefreshCoalesceWorkItem = nil
            guard let controller = self.settingsWindowController,
                  controller.isActivelyRenderingContent else { return }
            controller.store.update(snapshot: self.makeSettingsSnapshot())
        }
        settingsWindowRefreshCoalesceWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + settingsWindowRefreshCoalesceInterval,
            execute: workItem
        )
    }
    
    private func groupMap() -> [String: DeviceGroupViewModel] {
        Dictionary(uniqueKeysWithValues: buildDeviceGroups().map { ($0.key, $0) })
    }

    private func groupKeyComponents(_ key: String) -> (alias: String, model: String, type: String)? {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        return (String(parts[0]), String(parts[1]), String(parts[2]))
    }

    private func recoverSelectedGroupIfPossible(from groups: [DeviceGroupViewModel], reason: String) {
        // 集合化失效处理：消失的成员键逐键处理——按
        // alias+type 找重映射组，找到换成新键（保留选中意图），找不到从集
        // 合移除（广播键不参与失效处理）。全部成员被清掉且仅剩一个在线
        // 组时收养该组（沿用单选恢复兜底；仅在确有失效清理发生时触发，
        // 不打扰用户显式清空的空集合）。一次赋值回流，避免逐键 didSet 抖动。
        let onlineKeys = Set(groups.map(\.key))
        var recoveredKeys = selectedDeviceGroupKeys
        var removedAny = false
        for staleKey in selectedDeviceGroupKeys
        where staleKey != broadcastSelectionKey && !onlineKeys.contains(staleKey) {
            recoveredKeys.remove(staleKey)
            removedAny = true
            guard let selectedParts = groupKeyComponents(staleKey) else { continue }
            let aliasTypeMatches = groups
                .filter { group in
                    guard let parts = groupKeyComponents(group.key) else { return false }
                    return parts.alias == selectedParts.alias && parts.type == selectedParts.type
                }
                .sorted { $0.primary.lastSeen > $1.primary.lastSeen }
            if let remapped = aliasTypeMatches.first,
                remapped.key != staleKey,
                !recoveredKeys.contains(remapped.key) {
                logTransfer("🔁 Selection recovered (\(reason)): \(staleKey) -> \(remapped.key)")
                recoveredKeys.insert(remapped.key)
            }
        }
        if removedAny,
           !recoveredKeys.contains(broadcastSelectionKey),
           recoveredKeys.filter({ $0 != broadcastSelectionKey }).isEmpty,
           groups.count == 1,
           let only = groups.first {
            logTransfer("🔁 Selection recovered (\(reason)) to sole online target: \(only.key)")
            recoveredKeys = [only.key]
        }
        if removedAny {
            selectedDeviceGroupKeys = recoveredKeys
        }
    }
    
    private func selectedPrimaryDevice() -> Device? {
        guard selectedDeviceGroupKey != broadcastSelectionKey else { return nil }
        let groups = buildDeviceGroups()
        recoverSelectedGroupIfPossible(from: groups, reason: "selected-primary")
        return groups.first(where: { $0.key == selectedDeviceGroupKey })?.primary
    }
    
    private func targetGroupsForCurrentSelection() -> [DeviceGroupViewModel] {
        let groups = buildDeviceGroups().filter { group in
            group.candidates.contains { isDeviceOnline($0) }
        }
        recoverSelectedGroupIfPossible(from: groups, reason: "send-targets")
        // 集合含广播键 → 全部在线组（现状 broadcast 分支语义）；否则
        // 集合 ∩ 在线组（保持组排序、空集返回空）。自动同步目标与菜单
        // 多选共用本函数（设计稿「与剪贴板自动同步的组合」节）。
        if selectedDeviceGroupKeys.contains(broadcastSelectionKey) {
            return groups
        }
        return groups.filter { selectedDeviceGroupKeys.contains($0.key) }
    }
    
    private func rememberSuccessfulDevice(_ device: Device) {
        let key = deviceGroupKey(for: device)
        touchDeviceLastSeen(device.id)
        if preferredDeviceIdsByGroup[key] != device.id {
            preferredDeviceIdsByGroup[key] = device.id
            updateMenu()
        }
        // 该设备任一发送成功：清除自动链路 PIN 拒绝提醒的去抖键，下次
        // 失败可再提醒一次（含手动发送成功——对端可能已换回旧 PIN，
        // 成功即证明链路可用的最稳重置点）。
        peerPinNoticeDebounce.reset(fingerprint: device.id)
    }

    private func touchDeviceLastSeen(_ deviceId: String) {
        guard let existing = devices[deviceId] else { return }
        let refreshed = Device(
            id: existing.id,
            alias: existing.alias,
            ip: existing.ip,
            port: existing.port,
            deviceModel: existing.deviceModel,
            deviceType: existing.deviceType,
            version: existing.version,
            https: existing.https,
            download: existing.download,
            lastSeen: Date()
        )
        devices[deviceId] = refreshed
    }
    
    private func dropStalePreferredDeviceIds() {
        let validIds = Set(devices.keys)
        let pruned = preferredDeviceIdsByGroup.filter { validIds.contains($0.value) }
        if pruned.count != preferredDeviceIdsByGroup.count {
            preferredDeviceIdsByGroup = pruned
        }
    }
    
    private func migrateSelectionAndHistoryToV2IfNeeded() {
        let defaults = UserDefaults.standard
        let hasV2History = defaults.object(forKey: historyGroupKeysStorage) != nil
        let hasV2Selection = defaults.object(forKey: selectedGroupKeyStorage) != nil
        // v3 键已是事实源（属性初始化已迁移读取）：selection 覆盖跳过，
        // 只允许 v1→v2 的历史迁移补全，防止旧 v2/v1 兜底值倒灌集合。
        let hasV3Selection = !(defaults.stringArray(forKey: selectedGroupKeysStorage) ?? []).isEmpty
        if hasV2History && (hasV2Selection || hasV3Selection) {
            return
        }

        let legacySelection = defaults.string(forKey: "selected_device_id") ?? broadcastSelectionKey
        let legacyHistory = legacyHistoryDeviceIds
        var migratedHistory = hasV2History ? historyDeviceGroupKeys : Set<String>()

        for legacyId in legacyHistory {
            if let device = devices[legacyId] {
                migratedHistory.insert(deviceGroupKey(for: device))
            }
        }

        let migratedSelection: String
        if hasV2Selection {
            migratedSelection = defaults.string(forKey: selectedGroupKeyStorage) ?? broadcastSelectionKey
        } else if legacySelection == broadcastSelectionKey {
            migratedSelection = broadcastSelectionKey
        } else if let selectedDevice = devices[legacySelection] {
            let groupKey = deviceGroupKey(for: selectedDevice)
            migratedSelection = groupKey
            migratedHistory.insert(groupKey)
        } else {
            migratedSelection = broadcastSelectionKey
        }

        historyDeviceGroupKeys = migratedHistory
        if !hasV3Selection {
            selectedDeviceGroupKey = migratedSelection
        }
    }
    
    func updateWindowStatus() {
        // PROTECTION: Don't overwrite during active transfer, success, or error states
        if dropZoneWindow.isShowingSuccess || dropZoneWindow.isShowingError || dropZoneWindow.isPerformingDrop {
            return
        }

        let groups = buildDeviceGroups()
        recoverSelectedGroupIfPossible(from: groups, reason: "window-status")

        // 闲时目标提示是拖放发送的预备提示：方向定发送，前缀随方向呈现。
        dropZoneWindow.setTransferDirection(.sending)
        if selectedDeviceGroupKey == broadcastSelectionKey {
            dropZoneWindow.setStatusText("Broadcast to All")
        } else if let device = groups.first(where: { $0.key == selectedDeviceGroupKey })?.primary {
            dropZoneWindow.setStatusText("Send to \(displayName(for: device))")
        } else {
            // Selected device is offline/missing
            dropZoneWindow.setStatusText("Target Offline (Select another)")
        }
    }


    // MARK: - Status item icon

    /// 状态栏图标渲染键与外观观察：见 StatusItemIconRenderState 与
    /// StatusItemBadge（角标与圆点合成进 image 位图，按钮零子视图）。
    private var statusItemIconRenderState: StatusItemIconRenderState?
    private var statusItemAppearanceObservation: NSKeyValueObservation?
    /// 状态栏底图：定稿 app 图标两块三角机翼的单色剪影模板图
    /// （StatusItemSilhouette）；VoiceOver 朗读名挂在图像描述上。
    private lazy var statusItemBaseImage: NSImage = {
        let image = StatusItemSilhouette.templateImage()
        image.accessibilityDescription = "AirLane"
        return image
    }()

    private func updateStatusItemIcon(showDot: Bool) {
        guard let button = statusItem.button else { return }
        let badgeText = StatusItemBadge.displayText(
            forCount: StatusItemBadge.badgeCount(for: Array(runtimeTransfersByID.values))
        )
        let renderState = StatusItemIconRenderState(
            showDot: showDot,
            badgeText: badgeText,
            appearanceName: statusItemAppearanceName()
        )
        // 变化检测早退：showDot、角标文本（含明暗外观）任一不变即返回，
        // 不重建 NSImage、不重复赋值 button.image——重复赋值会持续使
        // NSStatusBarButton 内容失效，喂养 replicant 快照重绘回路。
        if renderState == statusItemIconRenderState, button.image != nil {
            return
        }

        if !showDot, badgeText == nil {
            button.image = statusItemBaseImage
        } else {
            button.image = StatusItemBadge.composeImage(
                baseImage: statusItemBaseImage,
                showDot: showDot,
                badgeText: badgeText,
                tintColor: statusItemIconTintColor(for: renderState.appearanceName)
            )
        }
        statusItemIconRenderState = renderState
    }

    /// 带角标合成位图时的明暗主题；读状态栏窗口实际外观，回退应用
    /// 外观。模板变体不取值（外观不参与键）。
    private func statusItemAppearanceName() -> NSAppearance.Name? {
        let appearance = statusItem.button?.window?.effectiveAppearance ?? NSApp.effectiveAppearance
        return appearance.bestMatch(from: [.aqua, .darkAqua])
    }

    private func statusItemIconTintColor(for appearanceName: NSAppearance.Name?) -> NSColor {
        appearanceName == .darkAqua ? .white : .black
    }

    /// 系统明暗切换只影响带角标的自配色位图（模板图像由系统重着
    /// 色）：失效渲染键并按当前状态重合成一次。
    private func startStatusItemAppearanceObservation() {
        guard statusItemAppearanceObservation == nil else { return }
        statusItemAppearanceObservation = NSApp.observe(
            \.effectiveAppearance,
            options: [.new]
        ) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.statusItemIconRenderState?.badgeText != nil else { return }
                self.statusItemIconRenderState = nil
                self.refreshStatusItemActivityIndicator()
            }
        }
    }

    /// 通知授权被用户在系统设置里改动时本进程收不到回调，只能补查；
    /// 应用重新激活（从系统设置切回 AirLane 的典型路径）即补一次，
    /// 去重与界面刷新沿用 refreshNotificationAuthorizationStatus 内部守卫。
    /// 同一激活时机顺带回填开机启动态缓存：登录项同样可能被外部（系统
    /// 设置/登录项管理器）改动，本进程无回调，激活补查兜底（低频，XPC
    /// 查询仍走后台不占主线程）。
    private func startNotificationAuthorizationRefreshObservation() {
        guard appActivationObserver == nil else { return }
        appActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNotificationAuthorizationStatusOnActivation()
                self?.refreshLaunchAtLoginStatusCache()
            }
        }
    }

    /// 激活路径专用补查：先立即查一次；系统侧授权状态可能有瞬时缓存延
    /// 迟（从系统设置切回时立即查询仍可能读到旧值），若查询后值与查询
    /// 前相同则约 0.5 秒后延迟再查一次兜底，已变化则不再查。连续激活
    /// 事件会取消重排挂起任务，不堆叠多个延迟查询；任务持 self 弱引
    /// 用，应用退出后不会访问已释放对象。
    private func refreshNotificationAuthorizationStatusOnActivation() {
        let previousDenied = notificationAuthorizationDenied
        refreshNotificationAuthorizationStatus()
        notificationAuthorizationRecheckTask?.cancel()
        notificationAuthorizationRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            guard self.notificationAuthorizationDenied == previousDenied else { return }
            self.refreshNotificationAuthorizationStatus()
        }
    }

    private func refreshStatusItemActivityIndicator() {
        let hasActiveTransfer = runtimeTransfersByID.values.contains { !$0.status.isTerminal }
        updateStatusItemIcon(showDot: isRequestingInBackground || hasActiveTransfer)
    }

    func saveDevices() {
        if let data = try? JSONEncoder().encode(devices) {
            UserDefaults.standard.set(data, forKey: "saved_devices")
        }
    }
    
    func loadDevices() {
        if let data = UserDefaults.standard.data(forKey: "saved_devices"),
           let saved = try? JSONDecoder().decode([String: Device].self, from: data) {
            
            // Sanitize IPs (remove ::ffff:)
            var cleanedDevices: [String: Device] = [:]
            for (id, device) in saved {
                var ip = device.ip
                if ip.hasPrefix("::ffff:") {
                    ip = String(ip.dropFirst(7))
                }
                
                let cleanedDevice = Device(
                    id: device.id,
                    alias: device.alias,
                    ip: ip,
                    port: device.port,
                    deviceModel: device.deviceModel,
                    deviceType: device.deviceType,
                    version: device.version,
                    https: device.https,
                    download: device.download,
                    lastSeen: device.lastSeen
                )
                cleanedDevices[id] = cleanedDevice
            }
            self.devices = cleanedDevices
            mergeKnownDiscoveryHosts(cleanedDevices.values.map(\.ip))
        }
    }

    private func removeLocalDeviceFromDiscoveryState(matching localFingerprint: String) {
        let matchingEntries = devices.filter { key, device in
            DiscoveryIdentity.fingerprintsMatch(key, localFingerprint)
                || DiscoveryIdentity.fingerprintsMatch(device.id, localFingerprint)
        }
        guard !matchingEntries.isEmpty else { return }

        let removedIds = Set(matchingEntries.keys)
        let removedGroupKeys = Set(matchingEntries.values.map(deviceGroupKey(for:)))
        for id in removedIds {
            devices.removeValue(forKey: id)
        }

        let remainingGroupKeys = Set(devices.values.map(deviceGroupKey(for:)))
        let orphanedGroupKeys = removedGroupKeys.subtracting(remainingGroupKeys)
        if !orphanedGroupKeys.isEmpty {
            historyDeviceGroupKeys.subtract(orphanedGroupKeys)
            for groupKey in orphanedGroupKeys {
                preferredDeviceIdsByGroup.removeValue(forKey: groupKey)
            }
            if orphanedGroupKeys.contains(selectedDeviceGroupKey) {
                selectedDeviceGroupKey = broadcastSelectionKey
            }
        }

        dropStalePreferredDeviceIds()
        saveDevices()
        updateMenu()
        updateWindowStatus()
        logTransfer("🧹 Discovery: Removed cached local device identity")
    }

    @objc func clearDeviceHistory() {
        self.devices.removeAll()
        self.historyDeviceGroupKeys.removeAll()
        self.legacyHistoryDeviceIds.removeAll()
        self.preferredDeviceIdsByGroup.removeAll()
        self.selectedDeviceGroupKey = broadcastSelectionKey
        
        UserDefaults.standard.removeObject(forKey: "saved_devices")
        UserDefaults.standard.removeObject(forKey: "history_device_ids")
        UserDefaults.standard.removeObject(forKey: "selected_device_id")
        UserDefaults.standard.removeObject(forKey: historyGroupKeysStorage)
        UserDefaults.standard.removeObject(forKey: selectedGroupKeyStorage)
        UserDefaults.standard.removeObject(forKey: preferredGroupCandidateStorage)
        UserDefaults.standard.removeObject(forKey: knownDiscoveryHostsStorage)

        materializeManualPeers()
        
        updateMenu()
        updateWindowStatus()
    }

    // Drag Handoff
    private var globalDragEventMonitor: Any?
    private var localDragEventMonitor: Any?
    private let dockAccessibilityDragMonitor = DockAccessibilityDragMonitor()
    private var dragEvaluationWorkItem: DispatchWorkItem?
    private var lastDragEvaluationUptime: TimeInterval = 0
    private var dragReleaseMonitorTimer: Timer?
    private var dragReleaseRecoveryWorkItem: DispatchWorkItem?
    private var dragPreviewExitWorkItem: DispatchWorkItem?
    private var pendingDragPayloadURLs: [URL] = []
    private var activeDragSessionID: UUID?
    private var resolvedDragSessionID: UUID?
    private var lastIdleDragPasteboardChangeCount: Int?
    private var dragGestureRejected = false
    private var dragActivationPolicy = DragActivationPolicy()
    private var currentDragAllowsFallbackRecovery = false
    private var dragPreviewActivationPoint: NSPoint?
    private var hasEnteredCompactDropTarget = false
    private var isSemanticDockDragActive = false
    private var semanticDockDragURLs: [URL] = []
    private var dragStartQuartzLocation: CGPoint?
    private var initialDragWindowFrames: [CGWindowID: CGRect] = [:]
    private var hasCapturedInitialDragWindowFrames = false
    private let dragEvaluationInterval: TimeInterval = 0.05
    private let dragActivationBandHeight: CGFloat = 132
    private let dragActivationLeftReach: CGFloat = 250
    private let dragActivationFallbackWidth: CGFloat = 320
    private let dragCompactKeepaliveInset: CGFloat = 14
    private let dragTransitionCorridorRadius: CGFloat = 42
    private let dragPreviewExitDelay: TimeInterval = 0.22
    private let dragReleasePollInterval: TimeInterval = 0.2
    private let dragReleaseGraceDelay: TimeInterval = 0.18
    private let dragReleaseFallbackInset: CGFloat = 14

    private func filterValidLocalDropURLs(_ urls: [URL]) -> [URL] {
        LocalFileDrag.filterExistingLocalFileURLs(urls)
    }

    private func startDragProximityMonitoring() {
        guard globalDragEventMonitor == nil, localDragEventMonitor == nil else { return }
        lastIdleDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount

        let dockMonitorStarted = dockAccessibilityDragMonitor.start { [weak self] event in
            self?.handleSemanticDockDragEvent(event)
        }
        if !dockMonitorStarted {
            FileLogger.log("ℹ️ [DragHandoff] Dock AX drag events unavailable; native drag handling remains active.")
        }

        globalDragEventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleObservedDragEvent(event, isLocal: false)
            }
        }

        localDragEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleObservedDragEvent(event, isLocal: true)
            }
            return event
        }
    }

    private func stopDragProximityMonitoring() {
        dockAccessibilityDragMonitor.stop()
        dragEvaluationWorkItem?.cancel()
        dragEvaluationWorkItem = nil
        dragPreviewExitWorkItem?.cancel()
        dragPreviewExitWorkItem = nil
        if let globalDragEventMonitor {
            NSEvent.removeMonitor(globalDragEventMonitor)
            self.globalDragEventMonitor = nil
        }
        if let localDragEventMonitor {
            NSEvent.removeMonitor(localDragEventMonitor)
            self.localDragEventMonitor = nil
        }
    }

    private func handleObservedDragEvent(_ event: NSEvent, isLocal: Bool) {
        switch event.type {
        case .leftMouseDown:
            guard activeDragSessionID == nil else { return }
            resetObservedDragGesture(startingAt: NSEvent.mouseLocation)
            dragGestureRejected = isLocal && isAirLaneOwnedWindow(event.window)
        case .leftMouseDragged:
            beginObservedDragGestureIfNeeded(at: NSEvent.mouseLocation)
            if activeDragSessionID == nil, isLocal, isAirLaneOwnedWindow(event.window) {
                dragGestureRejected = true
            }
            requestDragEvaluation()
        case .leftMouseUp:
            dragEvaluationWorkItem?.cancel()
            dragEvaluationWorkItem = nil
            handleDragReleaseIfNeeded(trigger: isLocal ? "local-mouse-up" : "global-mouse-up")
            lastIdleDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
            resetObservedDragGesture()
        default:
            break
        }
    }

    private func handleSemanticDockDragEvent(_ event: DockAccessibilityDragMonitor.Event) {
        switch event {
        case let .began(urls):
            let validURLs = filterValidLocalDropURLs(urls)
            guard !validURLs.isEmpty else { return }
            if let activeDragSessionID,
               resolvedDragSessionID == activeDragSessionID {
                clearTransientDragState()
            }
            guard activeDragSessionID == nil else { return }
            isSemanticDockDragActive = true
            semanticDockDragURLs = validURLs
            resetObservedDragGesture(startingAt: NSEvent.mouseLocation)
            FileLogger.log("📌 [DragHandoff] Dock AX drag armed with \(validURLs.count) verified file(s): \(validURLs.map(\.lastPathComponent).joined(separator: ", "))")
        case .ended:
            guard isSemanticDockDragActive else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                guard let self else { return }
                self.handleDragReleaseIfNeeded(trigger: "dock-ax-drag-ended")
                self.isSemanticDockDragActive = false
                self.semanticDockDragURLs = []
            }
        }
    }

    private func isAirLaneOwnedWindow(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return NSApp.windows.contains { $0 === window }
    }

    private func beginObservedDragGestureIfNeeded(at point: NSPoint) {
        guard dragStartQuartzLocation == nil else { return }
        dragStartQuartzLocation = currentQuartzPointerLocation(fallback: point)
        dragActivationPolicy.reset()
    }

    private func resetObservedDragGesture(startingAt point: NSPoint? = nil) {
        dragGestureRejected = false
        dragActivationPolicy.reset()
        dragStartQuartzLocation = point.map { currentQuartzPointerLocation(fallback: $0) }
        initialDragWindowFrames = [:]
        hasCapturedInitialDragWindowFrames = false
    }

    private func currentQuartzPointerLocation(fallback point: NSPoint) -> CGPoint {
        if let location = CGEvent(source: nil)?.location {
            return location
        }
        let primaryScreenTop = NSScreen.screens.first?.frame.maxY ?? 0
        return CGPoint(x: point.x, y: primaryScreenTop - point.y)
    }

    private func captureInitialDragWindowFramesIfNeeded() {
        guard !hasCapturedInitialDragWindowFrames else { return }
        initialDragWindowFrames = visibleTopLevelWindowFrames()
        hasCapturedInitialDragWindowFrames = true
    }

    private func visibleTopLevelWindowFrames() -> [CGWindowID: CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowInfo = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }

        var frames: [CGWindowID: CGRect] = [:]
        for entry in windowInfo {
            guard (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0 > 0,
                  let windowNumber = entry[kCGWindowNumber as String] as? NSNumber,
                  let boundsDictionary = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary),
                  bounds.width >= 120,
                  bounds.height >= 80 else {
                continue
            }
            frames[CGWindowID(windowNumber.uint32Value)] = bounds
        }
        return frames
    }

    private func currentGestureMovedWindow() -> Bool {
        guard hasCapturedInitialDragWindowFrames,
              let dragStartQuartzLocation,
              !initialDragWindowFrames.isEmpty else {
            return false
        }
        return WindowDragEvidence.hasMovedWindowFromDragStart(
            initialFrames: initialDragWindowFrames,
            currentFrames: visibleTopLevelWindowFrames(),
            dragStartPointerLocation: dragStartQuartzLocation,
            minimumOriginTravel: 4
        )
    }

    private func requestDragEvaluation() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastDragEvaluationUptime
        if elapsed >= dragEvaluationInterval {
            dragEvaluationWorkItem?.cancel()
            dragEvaluationWorkItem = nil
            lastDragEvaluationUptime = now
            checkForNearbyFileDragTrigger()
            return
        }
        guard dragEvaluationWorkItem == nil else { return }
        let delay = dragEvaluationInterval - elapsed
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.dragEvaluationWorkItem = nil
                self.lastDragEvaluationUptime = ProcessInfo.processInfo.systemUptime
                self.checkForNearbyFileDragTrigger()
            }
        }
        dragEvaluationWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func isReasonableStatusAnchorFrame(_ frame: NSRect, within screenFrame: NSRect) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        guard frame.intersects(screenFrame.insetBy(dx: -80, dy: -80)) else { return false }
        let topBandHeight = max(96.0, NSStatusBar.system.thickness * 3)
        return frame.maxY >= screenFrame.maxY - topBandHeight
    }

    private func fallbackStatusActivationBaseFrame(screenFrame: NSRect, visibleFrame: NSRect) -> NSRect {
        let statusHeight = max(NSStatusBar.system.thickness + 6, 28)
        let width = min(dragActivationFallbackWidth, max(22, visibleFrame.width))
        let centeredX = visibleFrame.midX - (width / 2)
        let minX = max(screenFrame.minX, min(centeredX, screenFrame.maxX - width))
        return NSRect(
            x: minX,
            y: screenFrame.maxY - statusHeight,
            width: width,
            height: statusHeight
        )
    }

    private func statusBarActivationFrame() -> NSRect? {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) } ?? NSScreen.main
        let screenFrame = screen?.frame ?? .zero
        let visibleFrame = screen?.visibleFrame ?? screenFrame

        let baseFrame: NSRect
        if let button = statusItem.button, let window = button.window {
            let frameInWindow = button.convert(button.bounds, to: nil)
            let buttonFrame = window.convertToScreen(frameInWindow)
            let statusWindowFrame = window.frame

            if isReasonableStatusAnchorFrame(buttonFrame, within: screenFrame) {
                baseFrame = buttonFrame
            } else if isReasonableStatusAnchorFrame(statusWindowFrame, within: screenFrame) {
                baseFrame = statusWindowFrame
            } else {
                baseFrame = fallbackStatusActivationBaseFrame(screenFrame: screenFrame, visibleFrame: visibleFrame)
            }
        } else {
            baseFrame = fallbackStatusActivationBaseFrame(screenFrame: screenFrame, visibleFrame: visibleFrame)
        }

        let activationMinX = max(screenFrame.minX, baseFrame.minX - dragActivationLeftReach)
        return NSRect(
            x: activationMinX,
            y: screenFrame.maxY - dragActivationBandHeight,
            width: screenFrame.maxX - activationMinX,
            height: dragActivationBandHeight
        )
    }

    @discardableResult
    private func resolvePendingDragPayloadIfAvailable(from pasteboard: NSPasteboard) -> Bool {
        if !pendingDragPayloadURLs.isEmpty {
            return true
        }
        guard activeDragSessionID != nil,
              LocalFileDrag.metadataEvidence(from: pasteboard).canBeLocalFileDrag else {
            return false
        }

        let urls = LocalFileDrag.stageValidLocalFileURLs(from: pasteboard)
        guard !urls.isEmpty else { return false }
        pendingDragPayloadURLs = urls
        currentDragAllowsFallbackRecovery = true
        FileLogger.log("📎 [DragHandoff] Delayed file URLs resolved for active candidate session: \(urls.count) file(s)")
        return true
    }

    private func checkForNearbyFileDragTrigger() {
        let dragPasteboard = NSPasteboard(name: .drag)
        guard (NSEvent.pressedMouseButtons & 0x1) != 0 else {
            lastIdleDragPasteboardChangeCount = dragPasteboard.changeCount
            resetObservedDragGesture()
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        beginObservedDragGestureIfNeeded(at: mouseLocation)
        let hasFreshDragPasteboardPayload = DragPasteboardEvidence.hasFreshChangeCount(
            idleChangeCount: lastIdleDragPasteboardChangeCount,
            currentChangeCount: dragPasteboard.changeCount
        )

        if dropZoneWindow.isPreviewActive || activeDragSessionID != nil || !pendingDragPayloadURLs.isEmpty {
            guard !dropZoneWindow.isPerformingDrop,
                  !dropZoneWindow.isShowingSuccess,
                  !dropZoneWindow.isShowingError else { return }

            if hasFreshDragPasteboardPayload {
                resolvePendingDragPayloadIfAvailable(from: dragPasteboard)
            }

            if shouldKeepDragPreviewVisible(at: mouseLocation) {
                cancelScheduledDragPreviewExit()
            } else {
                scheduleDragPreviewExit()
            }
            return
        }

        guard !dragGestureRejected else { return }
        let semanticURLs = isSemanticDockDragActive
            ? filterValidLocalDropURLs(semanticDockDragURLs)
            : []
        let hasSemanticDockEvidence = !semanticURLs.isEmpty
        let hasNativeFileDragEvidence = hasFreshDragPasteboardPayload
            && LocalFileDrag.metadataEvidence(from: dragPasteboard).canBeLocalFileDrag
        guard hasNativeFileDragEvidence || hasSemanticDockEvidence else { return }
        captureInitialDragWindowFramesIfNeeded()

        guard let triggerFrame = statusBarActivationFrame() else { return }
        let isWithinActivationBand = triggerFrame.contains(mouseLocation)
        guard isWithinActivationBand else { return }

        let inspection = LocalFileDrag.inspectLocalFileDrag(from: dragPasteboard)
        let nativeURLs = inspection.looksLikeStrictLocalFileDrag ? inspection.urls : []
        let urls = hasSemanticDockEvidence ? semanticURLs : nativeURLs

        if currentGestureMovedWindow() {
            dragGestureRejected = true
            FileLogger.log("🪟 [DragProximity] Rejected moving-window gesture with stale file pasteboard evidence.")
            return
        }

        let activationDecision = dragActivationPolicy.decision(
            changeCount: dragPasteboard.changeCount,
            location: CGPoint(x: mouseLocation.x, y: mouseLocation.y),
            hasRecognizedPayload: true,
            hasResolvedFileURLs: !urls.isEmpty,
            hasFreshPayloadEvidence: hasFreshDragPasteboardPayload || hasSemanticDockEvidence,
            isWithinActivationBand: isWithinActivationBand
        )

        guard activationDecision.shouldActivate else { return }

        let idlePasteboardDescription = lastIdleDragPasteboardChangeCount.map(String.init) ?? "none"
        let payloadSource = hasSemanticDockEvidence ? "Dock AX event" : "native pasteboard"
        let payloadState = urls.isEmpty ? "candidate metadata; URLs pending" : "\(urls.count) verified file(s) via \(payloadSource)"
        FileLogger.log("🧲 [DragProximity] Status-bar activation band triggered with \(payloadState). pasteboard=\(dragPasteboard.changeCount) idle=\(idlePasteboardDescription) triggerFrame=\(triggerFrame.debugDescription)")
        beginDropZonePreview(
            with: urls,
            isFileDragCandidate: true,
            allowFallbackRecovery: hasSemanticDockEvidence || activationDecision.allowsFallbackRecovery,
            usesReleaseWatchdog: !hasSemanticDockEvidence
        )
    }

    private func shouldKeepDragPreviewVisible(at point: NSPoint) -> Bool {
        let compactFrame = dropZoneWindow.dragVisibleContentFrame(inset: dragCompactKeepaliveInset)
        let isWithinCompactKeepalive = compactFrame.contains(point)
        if isWithinCompactKeepalive {
            hasEnteredCompactDropTarget = true
        }

        let isWithinTransitionCorridor: Bool
        if !hasEnteredCompactDropTarget, let dragPreviewActivationPoint {
            isWithinTransitionCorridor = DragTransitionCorridor.contains(
                CGPoint(x: point.x, y: point.y),
                from: CGPoint(x: dragPreviewActivationPoint.x, y: dragPreviewActivationPoint.y),
                to: compactFrame,
                corridorRadius: dragTransitionCorridorRadius,
                targetInset: 0
            )
        } else {
            isWithinTransitionCorridor = false
        }

        return DragPreviewVisibilityPolicy.shouldKeepPreviewVisible(
            isWithinTransitionCorridor: isWithinTransitionCorridor,
            isWithinCompactKeepalive: isWithinCompactKeepalive,
            hasEnteredCompactDropTarget: hasEnteredCompactDropTarget,
            isAcceptingDragSession: dropZoneWindow.isAcceptingDragSession,
            isHoveringDropTarget: dropZoneWindow.isHoveringDropTarget
        )
    }

    private func cancelScheduledDragPreviewExit() {
        dragPreviewExitWorkItem?.cancel()
        dragPreviewExitWorkItem = nil
    }

    private func scheduleDragPreviewExit() {
        guard dragPreviewExitWorkItem == nil else { return }
        let sessionID = activeDragSessionID
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.dragPreviewExitWorkItem = nil
                guard self.activeDragSessionID == sessionID,
                      !self.dropZoneWindow.isPerformingDrop,
                      !self.dropZoneWindow.isShowingSuccess,
                      !self.dropZoneWindow.isShowingError,
                      !self.shouldKeepDragPreviewVisible(at: NSEvent.mouseLocation) else {
                    return
                }

                FileLogger.log("🧭 [DragProximity] Drag left the compact handoff corridor; dismissing preview after \(Int(self.dragPreviewExitDelay * 1_000))ms.")
                self.clearTransientDragState()
                self.dropZoneWindow.hide()
            }
        }
        dragPreviewExitWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + dragPreviewExitDelay, execute: workItem)
    }

    private func startDragReleaseMonitoring() {
        guard dragReleaseMonitorTimer == nil else { return }
        let timer = Timer(timeInterval: dragReleasePollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if NSEvent.pressedMouseButtons != 0 {
                    self.resolvePendingDragPayloadIfAvailable(from: NSPasteboard(name: .drag))
                }
                self.handleDragReleaseIfNeeded(trigger: "watchdog")
            }
        }
        timer.tolerance = dragReleasePollInterval * 0.5
        RunLoop.main.add(timer, forMode: .common)
        dragReleaseMonitorTimer = timer
    }

    private func stopDragReleaseMonitoring() {
        dragReleaseMonitorTimer?.invalidate()
        dragReleaseMonitorTimer = nil
    }

    private func beginDragSession(with urls: [URL]) {
        activeDragSessionID = UUID()
        resolvedDragSessionID = nil
        pendingDragPayloadURLs = urls
        currentDragAllowsFallbackRecovery = false
        hasEnteredCompactDropTarget = false
        cancelScheduledDragPreviewExit()
        dragReleaseRecoveryWorkItem?.cancel()
        dragReleaseRecoveryWorkItem = nil
    }

    /// 拖放会话开始（临近监测激活/Dock 拖曳进场）时把拖放目标挂到
    /// 状态栏按钮上：会话外的按钮保持零子视图，replicant 快照走纯
    /// 位图路径；会话内才接受「直接拖到状态栏图标」的 AppKit 投递。
    private func mountTransientDropTargetViewIfNeeded() {
        guard transientDropTargetView == nil, let button = statusItem.button else { return }
        let dropView = DropTargetView(frame: button.bounds)
        dropView.autoresizingMask = [.width, .height]
        dropView.delegate = self
        button.addSubview(dropView)
        transientDropTargetView = dropView
    }

    /// 会话清理的配对卸载。清栈可能发生在 performDragOperation 回调
    /// 栈内，摘除延后到下一主队列节拍，避免拖曳收尾中途变更按钮视图
    /// 树；属性即时置空，与随后可能的再次挂载不冲突。
    private func unmountTransientDropTargetView() {
        guard let dropView = transientDropTargetView else { return }
        transientDropTargetView = nil
        Task { @MainActor [weak dropView] in
            dropView?.removeFromSuperview()
        }
    }

    private func markCurrentDragSessionResolved(trigger: String) -> Bool {
        guard let activeDragSessionID else {
            FileLogger.log("ℹ️ [DragSession] Resolving drop via \(trigger) without an active session ID.")
            dragReleaseRecoveryWorkItem?.cancel()
            dragReleaseRecoveryWorkItem = nil
            return true
        }

        guard resolvedDragSessionID != activeDragSessionID else {
            FileLogger.log("🛑 [DragSession] Ignoring duplicate drop resolution via \(trigger).")
            return false
        }

        resolvedDragSessionID = activeDragSessionID
        dragReleaseRecoveryWorkItem?.cancel()
        dragReleaseRecoveryWorkItem = nil
        return true
    }

    private func handleDragReleaseIfNeeded(trigger: String) {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        let hasDragWork = activeDragSessionID != nil
            || !pendingDragPayloadURLs.isEmpty
            || dragReleaseMonitorTimer != nil
            || dropZoneWindow.isPreviewActive
            || dropZoneWindow.isAcceptingDragSession
            || dropZoneWindow.isHoveringDropTarget
        guard hasDragWork else { return }
        stopDragReleaseMonitoring()

        if let activeDragSessionID, resolvedDragSessionID == activeDragSessionID {
            return
        }

        guard !dropZoneWindow.isPerformingDrop,
              !dropZoneWindow.isShowingSuccess,
              !dropZoneWindow.isShowingError else {
            return
        }

        let releasePoint = NSEvent.mouseLocation
        let fallbackFrame = dropZoneWindow.dragVisibleContentFrame(inset: dragReleaseFallbackInset)
        let wasHoveringDropTarget = dropZoneWindow.isAcceptingDragSession || dropZoneWindow.isHoveringDropTarget
        guard !pendingDragPayloadURLs.isEmpty,
              currentDragAllowsFallbackRecovery,
              fallbackFrame.contains(releasePoint) || wasHoveringDropTarget else {
            FileLogger.log("🧭 [DragRelease] Mouse up outside drop fallback zone via \(trigger). Dismissing preview.")
            clearTransientDragState()
            dropZoneWindow.hide()
            return
        }

        let sessionID = activeDragSessionID
        FileLogger.log("⌛️ [DragRelease] Mouse up near drop zone via \(trigger). Waiting \(Int(dragReleaseGraceDelay * 1000))ms for AppKit drop.")
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if let sessionID, self.activeDragSessionID != sessionID {
                    return
                }
                if let sessionID, self.resolvedDragSessionID == sessionID {
                    return
                }
                guard !self.dropZoneWindow.isPerformingDrop,
                      !self.dropZoneWindow.isShowingSuccess,
                      !self.dropZoneWindow.isShowingError,
                      !self.pendingDragPayloadURLs.isEmpty else {
                    return
                }

                let stillNearFallback = self.dropZoneWindow.dragVisibleContentFrame(inset: self.dragReleaseFallbackInset).contains(releasePoint)
                guard (stillNearFallback && self.currentDragAllowsFallbackRecovery) || wasHoveringDropTarget else {
                    FileLogger.log("🧭 [DragRelease] Grace period ended outside fallback zone. Dismissing preview.")
                    self.clearTransientDragState()
                    self.dropZoneWindow.hide()
                    return
                }

                FileLogger.log("🎣 [DragRelease] Recovering drop after grace period via \(trigger) with \(self.pendingDragPayloadURLs.count) file(s)")
                self.didPerformDrop(urls: self.pendingDragPayloadURLs)
            }
        }
        dragReleaseRecoveryWorkItem?.cancel()
        dragReleaseRecoveryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + dragReleaseGraceDelay, execute: workItem)
    }

    private func clearTransientDragState(preserveResolutionState: Bool = false) {
        stopDragReleaseMonitoring()
        cancelScheduledDragPreviewExit()
        dragReleaseRecoveryWorkItem?.cancel()
        dragReleaseRecoveryWorkItem = nil
        unmountTransientDropTargetView()
        pendingDragPayloadURLs = []
        currentDragAllowsFallbackRecovery = false
        dragPreviewActivationPoint = nil
        hasEnteredCompactDropTarget = false
        dropZoneWindow.setPreviewDragActive(false)
        dropZoneWindow.setPreviewHoverActive(false)
        LocalFileDrag.clearCachedDragPayload()
        if !preserveResolutionState {
            activeDragSessionID = nil
            resolvedDragSessionID = nil
        }
    }

    private func beginDropZonePreview(
        with urls: [URL],
        isFileDragCandidate: Bool = false,
        verifiedByAppKit: Bool = false,
        allowFallbackRecovery: Bool = false,
        usesReleaseWatchdog: Bool = true
    ) {
        guard !urls.isEmpty || isFileDragCandidate else { return }
        if let activeDragSessionID,
           resolvedDragSessionID != activeDragSessionID,
           (dropZoneWindow.isPreviewActive || dropZoneWindow.isAcceptingDragSession || !pendingDragPayloadURLs.isEmpty) {
            if !urls.isEmpty {
                pendingDragPayloadURLs = urls
            }
            if !pendingDragPayloadURLs.isEmpty && (verifiedByAppKit || allowFallbackRecovery) {
                currentDragAllowsFallbackRecovery = true
            }
            FileLogger.log("🔁 [DragHandoff] Preview already active; refreshing payload without resetting window.")
            return
        }
        let activationPoint = NSEvent.mouseLocation
        dragPreviewActivationPoint = activationPoint
        dropZoneWindow.setPreferredAnchorPoint(activationPoint)
        dropZoneWindow.prepareForDragPreview()
        beginDragSession(with: urls)
        mountTransientDropTargetViewIfNeeded()
        currentDragAllowsFallbackRecovery = !urls.isEmpty && (verifiedByAppKit || allowFallbackRecovery)
        if usesReleaseWatchdog {
            startDragReleaseMonitoring()
        }
        dropZoneWindow.prewarmForDrag(under: statusItem)
        dropZoneWindow.setPreviewDragActive(true)
        dropZoneWindow.setPreviewHoverActive(false)
        updateWindowStatus()
        let previewState = urls.isEmpty ? "delayed-URL file candidate" : "\(urls.count) file(s)"
        FileLogger.log("🚀 [DragHandoff] Showing drop zone preview for \(previewState)")
        dropZoneWindow.show(under: statusItem)
    }

    private func handleDropZoneDragEnter() {
        cancelScheduledDragPreviewExit()
        resolvePendingDragPayloadIfAvailable(from: NSPasteboard(name: .drag))
        currentDragAllowsFallbackRecovery = !pendingDragPayloadURLs.isEmpty
        dropZoneWindow.setPreviewDragActive(true)
        dropZoneWindow.setPreviewHoverActive(true)
        FileLogger.log("🎯 [DragHandoff] Drag entered drop zone window")
    }

    private func handleDropZoneDragExit() {
        dropZoneWindow.setPreviewHoverActive(false)
        requestDragEvaluation()
        FileLogger.log("🚪 [DragHandoff] Drag exited drop zone window; proximity monitor will decide whether preview stays visible")
    }

    private func migratedRuntimeConfiguration() -> AirLaneRuntimeConfiguration {
        let clipboardSyncEnabled = isAutoClipboardSyncEnabled || isAutoScreenshotSyncEnabled
        let downloadsDirectory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!.path
        return AirLaneRuntimeConfiguration(
            preferredTargetID: selectedDeviceGroupKey,
            clipboardSyncEnabled: clipboardSyncEnabled,
            clipboardImageSyncEnabled: clipboardSyncEnabled,
            screenshotSyncEnabled: false,
            launchAtLoginEnabled: isLaunchAtLoginEnabled,
            downloadDestination: downloadsDirectory,
            mediaDestination: downloadsDirectory,
            transportPreference: preferredLocalProtocol == .http ? .httpCompatibility : .https
        )
    }

    private func bootstrapRuntimePersistence() async {
        defer { hasBootstrappedRuntimePersistence = true }
        // 接收 PIN 明文迁移（先秘密后明文）：先于配置加载执行——加载的
        // 归一化重写会剥离未知键，先迁保明文不丢。迁移判定满足时清理
        // corrupt 备份档；失败保留明文待重试，不阻断启动。
        let pinMigration = await ReceiverPinMigration.run(
            configurationStore: runtimeConfigurationStore,
            secretStore: pinSecretStore
        )
        if pinMigration.didMigrate {
            logUserAction("pin-migrated-to-keychain")
        }
        if let failure = pinMigration.failureDetail {
            recordConsoleActivity(
                title: "PIN migration unavailable",
                detail: failure,
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
        }
        if let cleanupFailure = pinMigration.cleanupFailureDetail {
            recordConsoleActivity(
                title: "Configuration cleanup unavailable",
                detail: cleanupFailure,
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
        }
        await refreshReceiverPinStatus()
        // 对端 PIN 记忆列表冷启动装载：rememberedPins 快照字段是缓存态
        // （与 receiverPinStatus 同范式——获焦链只做收敛刷新，不承担首
        // 装载），启动时读一次 Keychain 使此后任何开窗（首次/复用/换页
        // 重建）的初始快照即携带真实记忆列表；获焦与清除路径保留原语
        // 义（在线态收敛与删除即时回写）。
        await refreshRememberedPinSummaries()
        do {
            let outcome = try await runtimeConfigurationStore.load(defaults: migratedRuntimeConfiguration())
            runtimeConfiguration = outcome.configuration
            selectedDeviceGroupKey = outcome.configuration.preferredTargetID ?? broadcastSelectionKey
            var configurationNeedsSave = false
            let unifiedClipboardSyncEnabled = outcome.configuration.clipboardSyncEnabled
                || outcome.configuration.clipboardImageSyncEnabled
            if runtimeConfiguration.clipboardSyncEnabled != unifiedClipboardSyncEnabled
                || runtimeConfiguration.clipboardImageSyncEnabled != unifiedClipboardSyncEnabled {
                runtimeConfiguration.clipboardSyncEnabled = unifiedClipboardSyncEnabled
                runtimeConfiguration.clipboardImageSyncEnabled = unifiedClipboardSyncEnabled
                configurationNeedsSave = true
            }
            UserDefaults.standard.set(
                unifiedClipboardSyncEnabled,
                forKey: "auto_clipboard_sync_enabled"
            )
            UserDefaults.standard.set(
                unifiedClipboardSyncEnabled,
                forKey: autoScreenshotSyncStorage
            )
            UserDefaults.standard.set(
                outcome.configuration.transportPreference == .httpCompatibility
                    ? ProtocolType.http.rawValue
                    : ProtocolType.https.rawValue,
                forKey: localProtocolPreferenceStorage
            )
            let downloadsDirectory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!.path
            let picturesDirectory = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!.path
            let expandedMediaDestination = (runtimeConfiguration.mediaDestination as NSString).expandingTildeInPath
            if URL(fileURLWithPath: expandedMediaDestination).standardizedFileURL.path
                == URL(fileURLWithPath: picturesDirectory).standardizedFileURL.path {
                runtimeConfiguration.mediaDestination = downloadsDirectory
                configurationNeedsSave = true
            }
            // 开机启动态对齐读缓存：启动后台回填未就绪（nil）时跳过本
            // 轮对齐，避免把未启用定格值误写进配置镜像；真实值由缓存回
            // 填后设置窗呈现，镜像留给变更点或下次启动对齐。
            if let cachedLaunchAtLogin = launchAtLoginEnabledCache,
               runtimeConfiguration.launchAtLoginEnabled != cachedLaunchAtLogin {
                runtimeConfiguration.launchAtLoginEnabled = cachedLaunchAtLogin
                configurationNeedsSave = true
            }
            // 操作日志门控真相源对齐进配置镜像：GUI 开关以 UserDefaults
            // 为单一真相源（无值默认开），启动时镜像不一致则以真相源值
            // 覆写并落盘——GUI 呈现与门控行为不变，持久化配置文件与真
            // 相源对齐（与 clipboard/协议的启动对齐同向收敛）。
            if runtimeConfiguration.operationLogEnabled != isOperationLogEnabled {
                runtimeConfiguration.operationLogEnabled = isOperationLogEnabled
                configurationNeedsSave = true
            }
            if configurationNeedsSave {
                try await runtimeConfigurationStore.save(runtimeConfiguration)
            }
            try await transferHistoryStore?.setRetentionLimitPerDirection(
                runtimeConfiguration.historyLimitPerDirection
            )
            if let warning = outcome.warning {
                recordConsoleActivity(
                    title: "Configuration recovered",
                    detail: warning,
                    symbolName: "wrench.and.screwdriver.fill",
                    tone: .warning
                )
            }
        } catch {
            recordConsoleActivity(
                title: "Configuration unavailable",
                detail: error.localizedDescription,
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
        }
        startRuntimeEventBridge()
        materializeManualPeers()
        updateAutomationServices()
        await reloadRuntimeHistory()
        await refreshDiagnosticsState(includeLogs: true)
        updateMenu()
    }

    private func persistRuntimeConfiguration() {
        let configuration = runtimeConfiguration
        let previousSave = runtimeConfigurationSaveTask
        runtimeConfigurationSaveTask = Task { [weak self] in
            _ = await previousSave?.value
            guard let self else { return }
            do {
                try await runtimeConfigurationStore.save(configuration)
                await runtimeEvents.publish(kind: .configurationChanged)
            } catch {
                self.recordConsoleActivity(
                    title: "Settings not saved",
                    detail: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    tone: .warning
                )
            }
        }
    }

    private func startRuntimeEventBridge() {
        runtimeEventTask?.cancel()
        runtimeEventTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.runtimeEvents.stream()
            for await event in stream {
                guard !Task.isCancelled else { break }
                await self.handleRuntimeEvent(event)
            }
        }
    }

    /// 传输进度事件流的 UI 刷新合并去抖：进度节拍按 200ms 尾沿合并为
    /// 一次「状态栏图标 + 菜单重建」刷新，避免逐进度事件重合成新图
    /// 像并整菜单重建；新传输首事件与终态事件立即冲刷，保证角标出
    /// 现/消失、最终进度与历史即时正确。拖放窗口进度条与电源锁不参
    /// 与合并（逐事件直发，行为不变）。
    private let runtimeTransferUIRefreshInterval: TimeInterval = 0.2
    private var runtimeTransferUIRefreshTask: Task<Void, Never>?

    private func refreshRuntimeTransferUI(immediate: Bool) {
        if immediate {
            runtimeTransferUIRefreshTask?.cancel()
            runtimeTransferUIRefreshTask = nil
        } else {
            guard runtimeTransferUIRefreshTask == nil else { return }
            let refreshInterval = runtimeTransferUIRefreshInterval
            runtimeTransferUIRefreshTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(refreshInterval * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.runtimeTransferUIRefreshTask = nil
                self.applyRuntimeTransferUIRefresh()
            }
            return
        }
        applyRuntimeTransferUIRefresh()
    }

    private func applyRuntimeTransferUIRefresh() {
        refreshStatusItemActivityIndicator()
        updateMenu()
        refreshOpenMenuRowStates()
    }

    private func handleRuntimeEvent(_ event: RuntimeEvent) async {
        guard let transfer = event.transfer else {
            refreshSettingsWindowIfNeeded()
            return
        }

        let isNewTransfer = runtimeTransfersByID[transfer.id] == nil
        runtimeTransfersByID[transfer.id] = transfer
        refreshRuntimeTransferUI(immediate: isNewTransfer || transfer.status.isTerminal)

        // 拖放批次聚合驱动：批次进行期间新出现的出站 dropZone
        // 会话入批（执行单元注册即首事件到达）；批内会话每次变更重算聚
        // 合进度更新 dropZone——按 ID 事件路由，多会话互不覆盖。入批判
        // 据按批代 token 收紧：transferChanged 事件不带 token，新会话归
        // 属经 fileSender 查询——会话记账（含 token）先于首事件发布，
        // 查询必中；批外 dropZone 会话（控制台重试，token 为 nil）与已
        // 收尾会话（记账已清，返回 nil 同判）不入聚合集合——聚合只统计
        // 活跃会话，终态会话缺席无影响。token 比对在读回 MainActor 之后
        // 取值，入批前重查批次进行位：查询挂起期间批次收尾/换代时按当
        // 前批判——陈旧会话不落新批集合，已收尾批次（进行位翻否、聚合
        // 集已清）不再入集。
        if isDropBatchRunning, transfer.direction == .outgoing, transfer.source == .dropZone {
            if isNewTransfer {
                let sessionScope = await fileSender.sessionBatchScope(of: transfer.id)
                if isDropBatchRunning, let sessionScope, sessionScope == dropBatchScope {
                    dropBatchSessionIDs.insert(transfer.id)
                }
            }
            if dropBatchSessionIDs.contains(transfer.id) {
                if transfer.progress > 0 {
                    dropBatchFocusSessionID = transfer.id
                }
                refreshDropBatchAggregatedProgress()
            }
        }

        if transfer.direction == .incoming, dropZoneWindow.isPerformingDrop {
            dropZoneWindow.setProgress(transfer.progress, direction: .receiving)
        }

        let powerReason = "transfer:\(transfer.id.uuidString)"
        switch transfer.status {
        case .preparing, .transferring, .paused:
            enableWakelock(reasonID: powerReason)
        default:
            disableWakelock(reasonID: powerReason)
        }

        if transfer.status.isTerminal, let transferHistoryStore {
            Task {
                do {
                    try await transferHistoryStore.persist(transfer)
                    await self.reloadRuntimeHistory()
                } catch {
                    logTransfer("⚠️ Failed to persist transfer history: \(error.localizedDescription)")
                }
            }
        }
    }

    /// 重算活跃拖放批次的聚合进度并更新 dropZone：聚合输入=
    /// 批次 ID ∩ runtimeTransfersByID，TransferBatchProgress 纯函数求和
    /// （活跃会话 transferredBytes/totalBytes）；聚合有效 → 进度条直发
    /// （对齐接收侧逐事件直发，不参与 UI 刷新合并去抖）；聚合返回 nil
    /// （任一活跃会话 totalBytes ≤ 0，或活跃会话数为 0——事件缺失/批次
    /// 即将收尾）→ 降级单焦点行。
    private func refreshDropBatchAggregatedProgress() {
        guard isDropBatchRunning, dropZoneWindow.isPerformingDrop else { return }
        let batchRecords = dropBatchSessionIDs.compactMap { runtimeTransfersByID[$0] }
        if let aggregated = TransferBatchProgress.aggregate(records: batchRecords) {
            if !dropZoneWindow.isShowingSuccess {
                dropZoneWindow.setProgress(
                    Double(aggregated.transferredBytes) / Double(aggregated.totalBytes),
                    direction: .sending
                )
            }
            return
        }
        presentDropBatchDegradedProgress(batchRecords: batchRecords)
    }

    /// 降级回退单焦点行：取批次内最新有进度事件的会
    /// 话单独呈现进度（复用 DropZoneWindow 现有 RoundedProgressView/
    /// percentLabel 单进度条呈现路径，不新造组件），其余以排队计数文案
    /// （`Sending to \(n) devices...` 键，n=批内会话数）；尚无任何有进度
    /// 会话（K 席位未启动、全员排队）时状态行显示 `Queued` 键、进度 0。
    /// 方向守卫与 setProgress(_:direction:) 的面板方向路由同构：面板承
    /// 载接收会话时降级文案不落状态行（`↓ Sending…` 错义），进度条由
    /// 面板方向守卫自行丢弃。
    private func presentDropBatchDegradedProgress(batchRecords: [TransferRecord]) {
        guard isDropBatchRunning, dropZoneWindow.isPerformingDrop,
              dropZoneWindow.transferDirection == .sending else { return }
        let nonTerminal = batchRecords.filter { !$0.status.isTerminal }
        let focusRecord = nonTerminal.first { $0.id == dropBatchFocusSessionID } ?? nonTerminal.last
        if let focusRecord {
            dropZoneWindow.setProgress(focusRecord.progress, direction: .sending)
            let batchCount = max(dropBatchSessionIDs.count, 1)
            dropZoneWindow.setStatusText(
                AirLaneLocalization.localized("Sending to \\(n) devices...")
                    .replacingOccurrences(of: "\\(n)", with: "\(batchCount)")
            )
        } else {
            dropZoneWindow.setProgress(0, direction: .sending)
            dropZoneWindow.setStatusText("Queued")
        }
    }

    private func reloadRuntimeHistory() async {
        guard let transferHistoryStore else {
            runtimeHistory = []
            return
        }
        do {
            runtimeHistory = try await transferHistoryStore.list(
                limit: runtimeConfiguration.historyLimitPerDirection * 2
            )
            let activeIDs = runtimeTransfersByID.values
                .filter { !$0.status.isTerminal }
                .map(\.id)
            try? await transferArtifactStore.prune(
                keeping: Set(runtimeHistory.map(\.id) + activeIDs)
            )
        } catch {
            diagnosticsError = error.localizedDescription
            logTransfer("⚠️ Failed to load transfer history: \(error.localizedDescription)")
        }
        refreshSettingsWindowIfNeeded()
    }

    private func refreshDiagnosticsState(includeLogs: Bool) async {
        transferServerHealth = await transferServer.healthSnapshot()
        await refreshNotificationAuthorizationStatusAsync()
        if includeLogs {
            runtimeLogTail = await FileLogger.tail(maxLines: 120)
        }
        lastDiagnosticsAt = Date()
        refreshSettingsWindowIfNeeded()
    }

    /// 查询系统通知授权现状并驱动设置页如实展示：denied 时通知开关旁
    /// 出现「系统未授权」提示与系统设置入口，诊断摘要给出对应条目并挂
    /// 系统设置跳转动作。授权被用户在系统设置里改动后本进程收不到回调，
    /// 应用启动、重新激活与设置窗获焦都会触发本查询。回调形态供这些
    /// fire-and-forget 路径使用；诊断刷新链走 async 形态（见
    /// refreshNotificationAuthorizationStatusAsync）保证弹框前数据必新鲜。
    private func refreshNotificationAuthorizationStatus() {
        notificationService.authorizationStatus { [weak self] status in
            DispatchQueue.main.async {
                self?.applyNotificationAuthorizationStatus(status)
            }
        }
    }

    /// 诊断刷新链专用：await 查询、await 返回即应用——本函数返回时
    /// 授权行已落地，紧随其后的诊断摘要与结果弹框不会读到上一帧旧值。
    private func refreshNotificationAuthorizationStatusAsync() async {
        applyNotificationAuthorizationStatus(await notificationService.authorizationStatus())
    }

    /// 授权查询结果的唯一应用点（主线程）：无变化早退，变化后刷新
    /// 设置窗；denied 首次出现时落一条日志。
    private func applyNotificationAuthorizationStatus(_ status: UNAuthorizationStatus?) {
        let denied = status == .denied
        guard notificationAuthorizationDenied != denied else { return }
        notificationAuthorizationDenied = denied
        if denied {
            FileLogger.log("⚠️ Notifications are denied in System Settings; no notification can be delivered")
        }
        refreshSettingsWindowIfNeeded()
    }

    /// 深链系统设置的 AirLane 通知面板（macOS 15 通知设置入口）。
    /// 深链在部分系统上打开失败，此时退回系统设置应用本体，保证总有出口；
    /// 13 上该深链不可用时即走此回退到系统设置主面板。「macOS 15」指面板
    /// 名/目标形态而非最低系统要求（Info.plist LSMinimumSystemVersion=13.0）。
    private func openNotificationSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return
        }
        if !NSWorkspace.shared.open(url) {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        }
    }

    private var configuredDownloadDirectory: URL {
        URL(
            fileURLWithPath: (runtimeConfiguration.downloadDestination as NSString).expandingTildeInPath,
            isDirectory: true
        )
    }

    private var configuredMediaDirectory: URL {
        URL(
            fileURLWithPath: (runtimeConfiguration.mediaDestination as NSString).expandingTildeInPath,
            isDirectory: true
        )
    }

    private func isTrustedFingerprint(_ value: String) -> Bool {
        runtimeConfiguration.trustedPeerFingerprints.contains {
            DiscoveryIdentity.fingerprintsMatch($0, value)
        }
    }

    private func manualDevice(for peer: ManualPeer, lastSeen: Date = .distantPast) -> Device {
        let normalizedFingerprint = peer.fingerprint?.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = normalizedFingerprint?.isEmpty == false
            ? normalizedFingerprint!
            : "manual:\(peer.id)"
        return Device(
            id: identifier,
            alias: peer.alias,
            ip: peer.address,
            port: peer.port,
            deviceModel: "Manual Peer",
            deviceType: DeviceType.desktop.rawValue,
            version: "",
            https: preferredLocalProtocol == .https && normalizedFingerprint?.isEmpty == false,
            download: true,
            lastSeen: lastSeen
        )
    }

    private func materializeManualPeers() {
        let configuredIDs = Set(runtimeConfiguration.manualPeers.map { manualDevice(for: $0).id })
        devices = devices.filter { key, device in
            !key.hasPrefix("manual:") || configuredIDs.contains(device.id)
        }
        for peer in runtimeConfiguration.manualPeers {
            let identifier = manualDevice(for: peer).id
            let device = manualDevice(for: peer, lastSeen: devices[identifier]?.lastSeen ?? .distantPast)
            guard !DiscoveryIdentity.fingerprintsMatch(device.id, fingerprint) else { continue }
            devices[device.id] = device
        }
        knownDiscoveryHosts = Array(Set(knownDiscoveryHosts + runtimeConfiguration.manualPeers.map(\.address))).sorted()
    }

    private func probeConfiguredManualPeers(reason: String) {
        manualPeerProbeTask?.cancel()
        let peers = runtimeConfiguration.manualPeers
        guard !peers.isEmpty else { return }
        let service = discoveryService
        manualPeerProbeTask = Task { [weak self] in
            guard let self else { return }
            var configurationChanged = false
            for peer in peers {
                guard !Task.isCancelled else { break }
                do {
                    let device = try await service.resolveManualPeer(
                        alias: peer.alias,
                        address: peer.address,
                        port: peer.port,
                        expectedFingerprint: peer.fingerprint,
                        timeout: 3
                    )
                    devices[device.id] = device
                    if peer.id != device.id || peer.fingerprint == nil {
                        runtimeConfiguration.manualPeers.removeAll {
                            $0.id == peer.id
                                || ($0.address.caseInsensitiveCompare(peer.address) == .orderedSame && $0.port == peer.port)
                        }
                        runtimeConfiguration.manualPeers.append(
                            ManualPeer(
                                id: device.id,
                                alias: device.alias,
                                address: device.ip,
                                port: device.port,
                                fingerprint: device.id
                            )
                        )
                        configurationChanged = true
                    }
                    logTransfer("✅ Manual peer probe [\(reason)]: \(device.alias) at \(device.ip):\(device.port)")
                } catch {
                    let fallback = manualDevice(for: peer, lastSeen: .distantPast)
                    devices[fallback.id] = fallback
                    logTransfer("⚠️ Manual peer probe [\(reason)] failed for \(peer.address):\(peer.port): \(error.localizedDescription)")
                }
            }
            if configurationChanged {
                persistRuntimeConfiguration()
            }
            updateMenu()
            refreshSettingsWindowIfNeeded()
        }
    }

    /// PIN gate for incoming prepare-upload requests: admit when the gate is
    /// off, and compare the submitted ?pin= against the keychain secret
    /// otherwise. An enabled gate without a readable code stays open — the
    /// settings UI prompts for a code first, a missing code must not lock the
    /// app out, and an unreadable secret store fails open with console
    /// evidence (locked keychain after reboot, ACL denial) instead of locking
    /// the receiver.
    private func shouldAdmitIncomingPin(_ submittedPin: String?) async -> Bool {
        guard runtimeConfiguration.pinEnabled else { return true }
        let storedPin: String?
        do {
            storedPin = try await pinSecretStore.loadPin()
            let updatedStatus: AirLaneReceiverPinStatus = (storedPin?.isEmpty == false) ? .stored : .notSet
            if receiverPinStatus != updatedStatus {
                receiverPinStatus = updatedStatus
                refreshSettingsWindowIfNeeded()
            }
        } catch {
            receiverPinStatus = .unavailable
            recordConsoleActivity(
                title: "PIN storage unavailable",
                detail: "Receiver protection is not active. Re-enter the PIN in Settings to restore it. (\(error))",
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
            return true
        }
        return ReceiverPinGate.shouldAdmit(
            pinEnabled: runtimeConfiguration.pinEnabled,
            storedPin: storedPin,
            submittedPin: submittedPin
        )
    }

    /// 探测接收 PIN 存储状态（启动装配与设置窗获焦路径调用）：读取成
    /// 功按「已存/未设」更新，读取失败置不可用并经 console 活动留痕
    /// ——设置页 PIN 行内联状态的强制可见底线，不经通知门控。
    private func refreshReceiverPinStatus() async {
        do {
            let storedPin = try await pinSecretStore.loadPin()
            receiverPinStatus = (storedPin?.isEmpty == false) ? .stored : .notSet
        } catch {
            receiverPinStatus = .unavailable
            recordConsoleActivity(
                title: "PIN storage unavailable",
                detail: "Receiver protection is not active. Re-enter the PIN in Settings to restore it. (\(error))",
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
            // 刷新显式化：设置窗状态更新不依赖 console 活动的隐式刷新契约。
            refreshSettingsWindowIfNeeded()
            return
        }
        refreshSettingsWindowIfNeeded()
    }

    /// Adjudication core for incoming requests under the active receive
    /// policy. A trusted sender passes ask-mode straight through (Windows
    /// access control parity); nil means the confirmation flow decides.
    nonisolated static func incomingRequestAdmission(
        policy: ReceivePolicy,
        senderFingerprint: String,
        isTrusted: Bool
    ) -> Bool? {
        switch policy {
        case .fullAccess:
            return true
        case .off:
            return false
        case .trustedOnly:
            return senderFingerprint.isEmpty ? false : isTrusted
        case .ask:
            return isTrusted ? true : nil
        }
    }

    private func shouldAcceptIncomingTransfer(_ request: TransferRequest) async -> Bool {
        let admission = Self.incomingRequestAdmission(
            policy: runtimeConfiguration.receivePolicy,
            senderFingerprint: request.senderFingerprint,
            isTrusted: !request.senderFingerprint.isEmpty
                && isTrustedFingerprint(request.senderFingerprint)
        )
        switch admission {
        case .some(true):
            return true
        case .some(false):
            return false
        case .none:
            return await requestIncomingTransferDecision(request)
        }
    }

    /// ask 档双通道裁决：系统通知快捷动作与确认弹窗共享同一决策
    /// （先到先得），通知动作会程序化终止模态弹窗，runModal 返回后
    /// 由通道结算裁决结果。
    private func requestIncomingTransferDecision(_ request: TransferRequest) async -> Bool {
        let channel = IncomingTransferDecisionChannel()
        // 分类门控（接收请求类）：ask 档裁决弹窗本体不经此闸——通知分类
        // 关只静默系统通知快捷动作通道，确认弹窗照常弹出（与母闸关闭的
        // 现状语义一致）。
        let notificationIdentifier = runtimeConfiguration.isNotificationEnabled(.incomingRequest)
            ? notificationService.postIncomingTransferRequest(
                title: AirLaneLocalization.localized("Receive from \(request.senderAlias)?"),
                body: incomingTransferSummaryText(request),
                channel: channel
            )
            : nil

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = AirLaneLocalization.localized("Receive from \(request.senderAlias)?")
        alert.informativeText = incomingTransferSummaryText(request)
        alert.addButton(withTitle: AirLaneLocalization.localized("Accept"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Decline"))
        alert.buttons.first?.keyEquivalent = "\r"

        return await withCheckedContinuation { continuation in
            channel.awaitDecision(continuation)
            channel.attach(alert: alert, notificationIdentifier: notificationIdentifier)
            activateAppBeforeModalPanel()
            let modalAccepted = alert.runModal() == .alertFirstButtonReturn
            // settle 覆盖 ask 档双通道（模态按钮与通知快捷动作）先到先
            // 得的最终裁决——用户走任一通道，此处统一按结果记一次动作。
            let resolved = channel.settle(modalAccepted: modalAccepted)
            logUserAction(resolved ? "incoming-transfer-accepted" : "incoming-transfer-declined")
        }
    }

    private func incomingTransferSummaryText(_ request: TransferRequest) -> String {
        let names = request.fileNames.prefix(3).joined(separator: "\n")
        let remaining = max(0, request.fileCount - 3)
        let more: String
        if remaining > 0 {
            more = AirLaneLocalization.currentLanguage == .simplifiedChinese
                ? "\n…另有 \(remaining) 项"
                : "\n…and \(remaining) more"
        } else {
            more = ""
        }
        let size = ByteCountFormatter.string(fromByteCount: request.totalSize, countStyle: .file)
        return AirLaneLocalization.currentLanguage == .simplifiedChinese
            ? "\(request.fileCount) 项 · \(size)\n\n\(names)\(more)"
            : "\(request.fileCount) item\(request.fileCount == 1 ? "" : "s") · \(size)\n\n\(names)\(more)"
    }

    private func rememberIncomingRequest(_ request: TransferRequest) {
        pendingIncomingRequest = request
    }

    /// The peer answered prepare-upload with 401: prompt for its PIN with a
    /// secure input and hand the answer back to the sender. Nil (Cancel)
    /// abandons the transfer. `isRepinning` marks the repin scenario — the
    /// remembered PIN was already invalidated by the sender — and presents
    /// the replacement wording only while the store is usable (an unusable
    /// store may have failed the invalidation delete, so the memory's
    /// presence is unknown and the prompt falls back to the no-memory
    /// wording); `canRemember` hides the remember checkbox in the same
    /// degraded state. The remember flag only rides back to the sender,
    /// which alone writes the store.
    private func requestPeerPin(
        for peerAlias: String,
        isRepinning: Bool,
        canRemember: Bool
    ) -> (pin: String?, remember: Bool) {
        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        let rememberCheckbox = NSButton(
            checkboxWithTitle: AirLaneLocalization.localized("Remember this device"),
            target: nil,
            action: nil
        )
        rememberCheckbox.state = .on

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.addView(input, in: .top)
        if canRemember {
            stack.addView(rememberCheckbox, in: .bottom)
        }
        // NSAlert 不为 zero-frame accessoryView 按 fittingSize 落框（对
        // 齐手动设备弹窗多字段稳定渲染形态）：先测量再显式落 frame，
        // 复选框显隐两形态都以确定尺寸进入弹窗布局。
        let stackSize = stack.fittingSize
        stack.frame = NSRect(x: 0, y: 0, width: max(stackSize.width, 260), height: stackSize.height)

        var informativeText = AirLaneLocalization.localized(
            "\(peerAlias) requires a PIN before receiving. Enter it to retry the transfer."
        )
        // 重记文案仅存储可用时呈现：存储不可用时作废删除可能已失败，
        // 记忆是否仍在场不可知，「替换」语义不成立，退回无记忆文案。
        if isRepinning && canRemember {
            informativeText += "\n"
                + AirLaneLocalization.localized(
                    "The entered PIN will replace the PIN remembered for this device."
                )
        }
        let alert = NSAlert()
        alert.messageText = AirLaneLocalization.localized("PIN Required")
        alert.informativeText = informativeText
        alert.alertStyle = .informational
        alert.accessoryView = stack
        alert.addButton(withTitle: AirLaneLocalization.localized("Retry"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Cancel"))
        activateAppBeforeModalPanel()
        guard alert.runModal() == .alertFirstButtonReturn else { return (nil, false) }
        return (input.stringValue, canRemember && rememberCheckbox.state == .on)
    }

    /// onPinRequired 回调的 UI 侧入口：先探针记忆存储可用性（不可用时
    /// 弹窗不显示记住复选，回到无记忆弹窗形态——存储探针只读可用性不
    /// 碰 PIN 值），再弹窗取值。FileSender 侧独占记忆读写，本层不碰
    /// Keychain 值。
    private func requestPeerPinForSender(
        alias: String,
        fingerprint: String,
        isRepinning: Bool
    ) async -> (pin: String?, remember: Bool) {
        let canRemember = await peerPinStore.storageAvailable()
        return requestPeerPin(for: alias, isRepinning: isRepinning, canRemember: canRemember)
    }

    /// 通知正文用的文本预览：折叠空白，取前 80 个字符，超长补省略号。
    private func clipboardPreviewText(_ text: String) -> String {
        let collapsed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard collapsed.count > 80 else { return collapsed }
        return String(collapsed.prefix(80)) + "…"
    }

    /// 接收完成通知（形态分派单源 IncomingCompletionNoticeDecision＝
    /// m3b 决策记录 #14，方向 B：Mac 补通知）：剪贴板写回（文本逐文件
    /// 短路与图片整会话短路）发 clipboardSync 专用单发——文本正文=末
    /// 次命中文本预览、无 Finder 动作，混带/全判据会话与单文件形态同
    /// 口径（写回静默语义保留，通知在会话完成时发）；通用完成面计数
    /// 取落盘项数（完成载荷 savedFileCount，剪贴板写回项已剔除），
    /// 零落盘会话抑制不发「N 项」误导通知（全判据会话由剪贴板单发承
    /// 载）。文件完成面走 Show in Finder（下载/媒体两目录存在性探
    /// 测），全部缺失时退回接收目录。Web 来源文件（确认管线 ask 档
    /// 浏览器上传与 auto-accept 短路会话两路）统一走 Web 专属完成通
    /// 知（webShare 分类）；短路会话（无 TransferRequest 记录）的剪
    /// 贴板形态镜像协议分支口径、走 webShare 门控 Web 文案。
    /// 返回决策供控制台去向表述消费（consoleActivityDetail，通知面
    /// 与控制台面同决策单源不漂移）。
    private func postIncomingTransferCompletedNotification(webShareCompletion: TransferCompletionContext) -> IncomingCompletionNoticeDecision {
        // 剪贴板暂存位入口消费（capture-then-clear）：文本与图片暂存均
        // 先于通知门控捕获并清空——任何分类闸关闭时暂存同样要清，否则
        // 残留被下次会话误发剪贴板通知；通知开启时各分支消费捕获值，
        // 文本与图片两条路径同等覆盖。文本暂存值＝末次命中文本（逐文
        // 件短路逐次覆写）。
        let clipboardText = recentIncomingClipboardText
        recentIncomingClipboardText = nil
        let clipboardImage = recentIncomingClipboardImage
        recentIncomingClipboardImage = nil
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: clipboardText != nil,
            hasClipboardImage: clipboardImage != nil,
            savedFileCount: webShareCompletion.savedFileCount
        )
        // 请求记录属流转态：与上方暂存清空同口径，消费先于分类门控——
        // 通知闸只拦呈现，不拦完成管线的状态收敛。ask 弹窗与 Allow 直
        // 收两路在准入回调同点记录（rememberIncomingRequest），完成通
        // 知面单点覆盖两路。
        guard let request = pendingIncomingRequest else {
            // Web share auto-accept 短路会话：无确认管线记录，文案与揭
            // 示路径由完成载荷提供；剪贴板单发与通用完成面两路独立门
            // 控（webShare 分类），零落盘会话同样抑制通用面。
            if webShareCompletion.webShareAutoAccepted {
                if decision.clipboardNotice == .image, let clipboardImage {
                    postWebShareClipboardImageReceivedNotification(clipboardImage)
                } else if decision.clipboardNotice == .text, let clipboardText {
                    postWebShareClipboardTextReceivedNotification(clipboardText)
                }
                if let savedFileCount = decision.filesNoticeCount {
                    postWebShareReceivedNotification(
                        fileCount: savedFileCount,
                        fileNames: webShareCompletion.fileNames,
                        totalSize: webShareCompletion.savedTotalBytes
                    )
                }
            }
            return decision
        }
        pendingIncomingRequest = nil
        // 剪贴板专用单发（clipboardSync 分类门控）：混带会话与通用面
        // 门控独立——clipboardSync 关闭只拦本单发，不拦落盘反馈。
        if decision.clipboardNotice == .image, let clipboardImage {
            postIncomingClipboardImageNotice(request, clipboardImage)
        } else if decision.clipboardNotice == .text, let clipboardText {
            postIncomingClipboardTextNotice(request, clipboardText)
        }
        // 通用完成面：计数=落盘项数；零落盘会话抑制（不发「N 项」误
        // 导通知，剪贴板单发承载）。
        guard let savedFileCount = decision.filesNoticeCount else { return decision }
        // 分类门控（Web 分享类，来源：确认管线浏览器文件上传完成）。
        // 分歧③裁决（BOSS 2026-12-13 拍板＝m3b 决策记录 #13）：ask 档
        // 非剪贴板 Web 文件完成通知统一走 WebShare 门控与 Web 模板
        // 正文——与 auto 短路路及 Windows 端（两路均 WebShare）对齐；
        // 落 transferResult 门控会与同源 auto 路及 Windows 端两处不
        // 一致。Web 来源标记＝合成对端 alias 恒 WebShareServer.
        // webPeerAlias；剪贴板形态由上方专用分支消化，不进入本判定
        // （分流单源见 WebShareCompletionNotice）。门控接线点属
        // AppDelegate 私有路径（无可测缝）：分流判定与模板正文由
        // WebShareCompletionNotice 纯函数回归覆盖，门控接线经评审背
        // 书，ask 档 Web 完成实发呈现归统一验证活体项核验。
        if WebShareCompletionNotice.routing(senderAlias: request.senderAlias) == .webShare {
            postWebShareReceivedNotification(
                fileCount: savedFileCount,
                fileNames: request.fileNames,
                totalSize: webShareCompletion.savedTotalBytes
            )
            return decision
        }
        // 分类门控（传输结果类，来源：协议分支设备间文件接收完成）。
        guard runtimeConfiguration.isNotificationEnabled(.transferResult) else { return decision }
        let directories = [configuredDownloadDirectory, configuredMediaDirectory]
        let savedURLs = request.fileNames.compactMap { name in
            directories.first {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path)
            }?.appendingPathComponent(name)
        }
        let revealURLs = savedURLs.isEmpty ? [configuredDownloadDirectory] : savedURLs
        let size = ByteCountFormatter.string(fromByteCount: webShareCompletion.savedTotalBytes, countStyle: .file)
        let body = AirLaneLocalization.currentLanguage == .simplifiedChinese
            ? "\(request.senderAlias) · \(savedFileCount) 项 · \(size)"
            : "\(request.senderAlias) · \(savedFileCount) item\(savedFileCount == 1 ? "" : "s") · \(size)"
        notificationService.postTransferCompleted(
            title: AirLaneLocalization.localized("Received from \(request.senderAlias)"),
            body: body,
            revealURLs: revealURLs
        )
        return decision
    }

    /// 协议会话剪贴板文本专用单发（m3b 决策记录 #14 方向 B）：文本写
    /// 回的完成反馈——正文=末次命中文本折叠预览、无 Finder 动作；混
    /// 带/全判据会话与单文件形态同口径（写回静默语义保留，通知在会
    /// 话完成时发）。
    /// 分类门控（剪贴板同步类，来源：协议分支设备间剪贴板文本接收）：
    /// postClipboardTextReceived 通道。
    private func postIncomingClipboardTextNotice(_ request: TransferRequest, _ clipboardText: String) {
        guard runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
        notificationService.postClipboardTextReceived(
            title: AirLaneLocalization.localized("Clipboard received from \(request.senderAlias)"),
            body: clipboardPreviewText(clipboardText)
        )
    }

    /// 协议会话剪贴板图片专用单发：接收侧会话级短路写回的完成反馈
    /// （正文=字节数口径、无 Finder 动作）；暂存位非空即纯图片剪贴
    /// 板会话的无歧义信号（server 侧完整判定命中才会短路）。插值落
    /// 地：表值模板经 localized 取出后以 replacingOccurrences 替换
    /// \(sender) 占位。
    /// 分类门控（剪贴板同步类，来源：协议分支设备间剪贴板图片接
    /// 收）。
    private func postIncomingClipboardImageNotice(_ request: TransferRequest, _ clipboardImage: Data) {
        guard runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
        let title = AirLaneLocalization
            .localized("Clipboard image received from \\(sender)")
            .replacingOccurrences(of: "\\(sender)", with: request.senderAlias)
        notificationService.postClipboardTextReceived(
            title: title,
            body: ByteCountFormatter.string(fromByteCount: Int64(clipboardImage.count), countStyle: .file)
        )
    }

    /// Web 来源文件上传完成的完成通知（ask 档确认管线与 auto-accept
    /// 短路两路单源）：标题与正文用 Web 专属文案（与设备来源接收通知
    /// 区隔，模板正文经 WebShareCompletionNotice 单源组合）；count 与
    /// size 两槽均取落盘口径（m3b 决策记录 #14：落盘项数与同源集合的
    /// 字节和，剪贴板写回项已剔除）；Show in Finder 与揭示路径探测
    /// （下载/媒体两目录存在性，全缺失退回接收目录）复用完成通知机
    /// 制。
    /// 分类门控（Web 分享类，来源：确认管线浏览器上传与 auto-accept
    /// 文件上传完成）。
    private func postWebShareReceivedNotification(fileCount: Int, fileNames: [String], totalSize: Int64) {
        guard runtimeConfiguration.isNotificationEnabled(.webShare) else { return }
        let directories = [configuredDownloadDirectory, configuredMediaDirectory]
        let savedURLs = fileNames.compactMap { name in
            directories.first {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path)
            }?.appendingPathComponent(name)
        }
        let revealURLs = savedURLs.isEmpty ? [configuredDownloadDirectory] : savedURLs
        notificationService.postTransferCompleted(
            title: WebShareCompletionNotice.titleText,
            body: WebShareCompletionNotice.bodyText(fileCount: fileCount, totalSize: totalSize),
            revealURLs: revealURLs
        )
    }

    /// Web auto-accept 剪贴板图片会话的完成通知：镜像协议分支图片剪贴板
    /// 口径（postClipboardTextReceived 通道、正文=字节数、无 Finder 动
    /// 作）；来源槽位固定 WebShareServer.webPeerAlias（Web 合成对端
    /// alias），与确认管线浏览器剪贴板上传走协议分支的呈现一致。
    /// 插值落地：表值模板经 localized 取出后以 replacingOccurrences
    /// 替换 \(sender) 占位。
    /// 分类门控（Web 分享类，来源：Web auto-accept 剪贴板图片形态）。
    private func postWebShareClipboardImageReceivedNotification(_ clipboardImage: Data) {
        guard runtimeConfiguration.isNotificationEnabled(.webShare) else { return }
        let title = AirLaneLocalization
            .localized("Clipboard image received from \\(sender)")
            .replacingOccurrences(of: "\\(sender)", with: WebShareServer.webPeerAlias)
        notificationService.postClipboardTextReceived(
            title: title,
            body: ByteCountFormatter.string(fromByteCount: Int64(clipboardImage.count), countStyle: .file)
        )
    }

    /// Web auto-accept 剪贴板文本会话的完成通知：镜像协议分支文本剪贴板
    /// 口径（postClipboardTextReceived 通道、正文=折叠预览、无 Finder
    /// 动作）；标题与确认管线浏览器上传（alias 恒 WebShareServer.
    /// webPeerAlias）走协议
    /// 分支的插值键同源，中文态经 pattern 通道出「已收到来自 Web
    /// browser 的剪贴板」。
    private func postWebShareClipboardTextReceivedNotification(_ clipboardText: String) {
        // 分类门控（Web 分享类，来源：Web auto-accept 剪贴板文本形态）。
        guard runtimeConfiguration.isNotificationEnabled(.webShare) else { return }
        notificationService.postClipboardTextReceived(
            title: AirLaneLocalization.localized("Clipboard received from Web browser"),
            body: clipboardPreviewText(clipboardText)
        )
    }

    /// 发送完成通知：Show in Finder 揭示发送的源文件。
    /// 分类门控（传输结果类，来源：文件发送完成）。
    private func postSentTransferCompletedNotification(fileURLs: [URL], targetName: String, totalBytes: Int64) {
        guard runtimeConfiguration.isNotificationEnabled(.transferResult) else { return }
        let size = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        let count = fileURLs.count
        let body = AirLaneLocalization.currentLanguage == .simplifiedChinese
            ? "\(targetName) · \(count) 项 · \(size)"
            : "\(targetName) · \(count) item\(count == 1 ? "" : "s") · \(size)"
        notificationService.postTransferCompleted(
            title: AirLaneLocalization.localized("Sent to \(targetName)"),
            body: body,
            revealURLs: fileURLs
        )
    }

    /// 失败通知：原因走 FailureReasonPresentation 的可读文案而非技术
    /// 原文或错误码；无法归类时保留一段技术摘要便于定位。
    /// 分类门控（传输结果类，来源：传输失败终态——接收失败与文件发送
    /// 失败两个调用方都属传输结果类）。
    private func postTransferFailedNotification(title: String, code: String? = nil, detail: String) {
        guard runtimeConfiguration.isNotificationEnabled(.transferResult) else { return }
        let key = FailureReasonPresentation.messageKey(code: code, message: detail)
        var body = AirLaneLocalization.localized(key)
        if key == FailureReasonPresentation.unknownKey, !detail.isEmpty {
            body += "\n\(String(detail.prefix(120)))"
        }
        notificationService.postTransferFailed(
            title: AirLaneLocalization.localized(title),
            body: body
        )
    }

    private func showIncomingTransferStarted(_ request: TransferRequest) {
        dropZoneWindow.resetFromSuccess()
        dropZoneWindow.setTransferDirection(.receiving)
        dropZoneWindow.setStatusText("Receiving from \(request.senderAlias)...")
        dropZoneWindow.isPerformingDrop = true
        dropZoneWindow.setProgress(0, direction: .receiving)
        dropZoneWindow.show(under: statusItem)
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        FileLogger.bootstrap()
        installTerminationSignalLogSources()
        notificationService.activate()
        refreshNotificationAuthorizationStatus()
        refreshLaunchAtLoginStatusCache()

        // Create the status item in the menu bar
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "Item-0"
        statusItem.behavior = .removalAllowed

        if let button = statusItem.button {
            // Use a system symbol for the icon
            button.imagePosition = .imageOnly
        }
        // 图标（含角标/活动圆点合成）统一走渲染键路径；按钮不挂任何
        // 常驻子视图（重绘风暴根因，见 StatusItemBadge 文档注释）。
        refreshStatusItemActivityIndicator()
        startStatusItemAppearanceObservation()
        startNotificationAuthorizationRefreshObservation()

        // Initialize Drop Zone Window
        dropZoneWindow = DropZoneWindow()
        dropZoneWindow.onDrop = { [weak self] urls in
            self?.didPerformDrop(urls: urls)
        }
        dropZoneWindow.onDragEnter = { [weak self] in
            self?.handleDropZoneDragEnter()
        }
        dropZoneWindow.onDragExit = { [weak self] in
            self?.handleDropZoneDragExit()
        }
        dropZoneWindow.onClickDuringTransfer = { [weak self] in
            guard let self = self else { return }
            logTransfer("📲 Minimizing transfer to menu bar")
            self.dropZoneWindow.hide()
            self.refreshStatusItemActivityIndicator()
            self.updateMenu() // Refresh menu to include progress row
        }

        dropZoneWindow.parkHidden(under: statusItem)
        startDragProximityMonitoring()
        UpdateService.shared.configureAutoUpdate(enabled: isAutoUpdateEnabled)
        
        loadDevices()
        migrateSelectionAndHistoryToV2IfNeeded()
        installApplicationMainMenu()
        setupMenu()
        setupNetworkLifecycleMonitoring()
        updateWindowStatus()
        Task { [weak self] in
            await self?.webShareService.setOnStateChanged { [weak self] in
                DispatchQueue.main.async {
                    self?.handleWebShareStateChanged()
                }
            }
        }
        
        // Initialize Security & Start Services
        Task { @MainActor in
            await self.bootstrapRuntimePersistence()
            do {
                // 1. Setup Certificate (Still needed for Fingerprint identity)
                let certManager = CertificateManager.shared
                try await certManager.setup()
                let realFingerprint = try await certManager.getFingerprint()
                
                logTransfer("🔐 Security Initialized. Fingerprint: \(realFingerprint)")
                
                self.fingerprint = realFingerprint
                self.removeLocalDeviceFromDiscoveryState(matching: realFingerprint)
                await self.restartNetworkingStack()
            } catch {
                logTransfer("❌ Initialization Failed: \(error)")
                await self.restartNetworkingStack()
            }
        }

        // 静默启动关态（用户显式关闭）：启动序列尾部直显设置窗——复用
        // openSettingsWindow 同路径同链路（ensureSettingsWindowController
        // + showSettingsWindow，含激活与 makeKeyAndOrderFront；async 派
        // 发到本 runloop turn 后即与手点菜单同语义）。默认（无值/开）
        // 维持纯菜单栏静默形态零行为变更。
        if !AirLaneSilentLaunchPreference.effectiveValue {
            openSettingsWindow(nil)
        }
    }
    
    // MARK: - DropTargetViewDelegate

    func didEnterDrag(urls: [URL]) {
        beginDropZonePreview(with: urls, isFileDragCandidate: true, verifiedByAppKit: true)
    }

    func didExitDrag() {
        guard !dropZoneWindow.isAcceptingDragSession,
              !dropZoneWindow.isPerformingDrop,
              !dropZoneWindow.isShowingSuccess,
              !dropZoneWindow.isShowingError else { return }

        FileLogger.log("↘️ [DragHandoff] Drag left status item; compact handoff corridor is now active")
    }

    /// 统一发送管道的负载形态：文本/图片走 ClipboardSender →
    /// FileSender.sendData，文件走 FileSender.sendFiles。
    private enum OutboundSendPayload {
        case text(String)
        case image(Data)
        case files([URL])
    }

    /// 统一多目标发送入口薄壳（已入宪）：按当前选择构造
    /// SendBatchTarget 集合与组执行单元 executor——组内 candidates 串行
    /// fallback（sendXxxWithFallback 语义，逐候选独立 TransferRecord 现状
    /// 保留），经 MultiTargetSendCoordinator 并行派发（共享出站队列，K=3
    /// 全局席位约束、失败隔离），返回批次结果（三态汇总 + 成功会话 ID
    /// 集合）。PIN 策略：显式入参优先（无人值守自动链路传 .silent——
    /// 401 静默失败不弹模态，由调用侧以单次去抖通知提示）；未传则按目
    /// 标数派生——单目标 .prompt（401 弹窗重试一次）、多目标
    /// .failFast（不逐台弹、401→pin_rejected 该台失败继续，对齐
    /// Windows 广播先例）。
    private func sendToSelectedGroups(
        payload: OutboundSendPayload,
        source: TransferSource,
        pinPolicy overridePolicy: PinPromptPolicy? = nil,
        batchScope: UUID? = nil
    ) async -> SendBatchResult {
        let targets = targetGroupsForCurrentSelection()
        let pinPolicy: PinPromptPolicy = overridePolicy
            ?? (targets.count <= 1 ? .prompt : .failFast)
        let groupsByKey = Dictionary(uniqueKeysWithValues: targets.map { ($0.key, $0) })
        let batchTargets = targets.map { group in
            SendBatchTarget(key: group.key, displayName: displayTitle(for: group))
        }
        return await multiTargetSendCoordinator.sendToTargets(batchTargets) { target in
            guard let group = groupsByKey[target.key] else {
                throw NSError(
                    domain: "AirLane",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "No candidates available"]
                )
            }
            switch payload {
            case .text(let text):
                return try await self.sendTextWithFallback(text, to: group, pinPolicy: pinPolicy)
            case .image(let imageData):
                return try await self.sendImageWithFallback(imageData, to: group, pinPolicy: pinPolicy)
            case .files(let urls):
                return try await self.sendFilesWithFallback(
                    urls,
                    to: group,
                    source: source,
                    pinPolicy: pinPolicy,
                    batchScope: batchScope
                )
            }
        }
    }

    /// 部分成功汇总文案（插值键）：`\(succeeded)/\(count) devices succeeded`
    /// 表值模板经 localized 取出后逐占位替换。
    private func partialSuccessSummaryText(_ summary: SendBatchSummary) -> String {
        AirLaneLocalization.localized("\\(succeeded)/\\(count) devices succeeded")
            .replacingOccurrences(of: "\\(succeeded)", with: "\(summary.succeededCount)")
            .replacingOccurrences(of: "\\(count)", with: "\(summary.totalCount)")
    }

    /// 三态汇总的失败明细行：逐失败目标「显示名 · 归类原因文案」（归类
    /// 走 FailureReasonPresentation，与既有失败通知同源；批内只有归码无
    /// 原始错误文案，未知归类不再附技术摘要）。
    private func sendBatchFailureLines(_ failures: [SendBatchFailure]) -> String {
        failures
            .map { failure in
                let key = FailureReasonPresentation.messageKey(code: failure.failureCode, message: nil)
                return "\(failure.displayName) · \(AirLaneLocalization.localized(key))"
            }
            .joined(separator: "\n")
    }

    @discardableResult
    private func sendTextWithFallback(
        _ text: String,
        to group: DeviceGroupViewModel,
        pinPolicy: PinPromptPolicy = .prompt
    ) async throws -> UUID {
        var lastError: Error?
        for candidate in group.candidates {
            do {
                // 空文本守卫返回 nil：调用侧均已预检非空，防御路径下按
                // 成功收尾（与旧行为一致），以合成 UUID 占位会话句柄。
                let sessionID = try await clipboardSender.sendText(text, to: candidate, pinPolicy: pinPolicy) ?? UUID()
                rememberSuccessfulDevice(candidate)
                recordConsoleActivity(
                    title: "Clipboard text sent",
                    detail: displayTitle(for: group),
                    symbolName: "doc.on.clipboard",
                    tone: .good
                )
                return sessionID
            } catch {
                lastError = error
                logTransfer("⚠️ Text send failed for \(candidate.alias) [\(candidate.ip)] \(candidate.id): \(error)")
            }
        }

        if let error = lastError {
            recordConsoleActivity(
                title: "Clipboard send failed",
                detail: displayTitle(for: group),
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
            throw error
        }
        recordConsoleActivity(
            title: "Clipboard send failed",
            detail: "No candidates available",
            symbolName: "exclamationmark.triangle.fill",
            tone: .warning
        )
        throw NSError(domain: "AirLane", code: -1, userInfo: [NSLocalizedDescriptionKey: "No candidates available"])
    }

    @discardableResult
    private func sendImageWithFallback(
        _ imageData: Data,
        to group: DeviceGroupViewModel,
        pinPolicy: PinPromptPolicy = .prompt
    ) async throws -> UUID {
        var lastError: Error?
        for candidate in group.candidates {
            do {
                let sessionID = try await clipboardSender.sendImage(imageData, to: candidate, pinPolicy: pinPolicy)
                rememberSuccessfulDevice(candidate)
                recordConsoleActivity(
                    title: "Clipboard image sent",
                    detail: displayTitle(for: group),
                    symbolName: "photo",
                    tone: .good
                )
                return sessionID
            } catch {
                lastError = error
                logTransfer("⚠️ Image send failed for \(candidate.alias) [\(candidate.ip)] \(candidate.id): \(error)")
            }
        }

        if let error = lastError {
            recordConsoleActivity(
                title: "Image send failed",
                detail: displayTitle(for: group),
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
            throw error
        }
        recordConsoleActivity(
            title: "Image send failed",
            detail: "No candidates available",
            symbolName: "exclamationmark.triangle.fill",
            tone: .warning
        )
        throw NSError(domain: "AirLane", code: -1, userInfo: [NSLocalizedDescriptionKey: "No candidates available"])
    }

    @discardableResult
    private func sendFilesWithFallback(
        _ urls: [URL],
        to group: DeviceGroupViewModel,
        source: TransferSource = .filePicker,
        pinPolicy: PinPromptPolicy = .prompt,
        batchScope: UUID? = nil
    ) async throws -> UUID {
        var lastError: Error?
        for candidate in group.candidates {
            do {
                logTransfer("App: Initiating send to \(candidate.alias) [\(candidate.ip)]")
                let sessionID = try await fileSender.sendFiles(
                    urls,
                    to: candidate,
                    source: source,
                    pinPolicy: pinPolicy,
                    batchScope: batchScope
                )
                rememberSuccessfulDevice(candidate)
                recordConsoleActivity(
                    title: "Files sent",
                    detail: "\(urls.count) item(s) · \(displayTitle(for: group))",
                    symbolName: "paperplane.fill",
                    tone: .good
                )
                return sessionID
            } catch {
                lastError = error
                logTransfer("⚠️ File send failed for \(candidate.alias) [\(candidate.ip)] \(candidate.id): \(error)")
            }
        }

        if let error = lastError {
            recordConsoleActivity(
                title: "File send failed",
                detail: displayTitle(for: group),
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
            throw error
        }
        recordConsoleActivity(
            title: "File send failed",
            detail: "No candidates available",
            symbolName: "exclamationmark.triangle.fill",
            tone: .warning
        )
        throw NSError(domain: "AirLane", code: -1, userInfo: [NSLocalizedDescriptionKey: "No candidates available"])
    }
    
    func didPerformDrop(urls: [URL]) {
        FileLogger.log("📦 [Drop] didPerformDrop invoked with \(urls.count) file(s)")
        guard markCurrentDragSessionResolved(trigger: "didPerformDrop") else { return }
        clearTransientDragState(preserveResolutionState: true)
        // 批次重入防护（单批呈现面定案）：isDropBatchRunning 进行期间，
        // 单槽面板/批次句柄/宽限计时器只服务当前批——第二次拖放的会话
        // 决议先完成记账再拒绝，不覆写单槽回调、不重置批次句柄（否则
        // 第一批收尾清位会把第二批静默吞掉）。拒绝批次排队形态：批次
        // 呈现面为单槽，排队需句柄全套数组化，收益仅延后启动，面板正
        // 呈现当前批进度，拒绝无歧义。
        guard !isDropBatchRunning else {
            logTransfer("⚠️ Drop ignored: a drop batch is still running.")
            return
        }
        let validURLs = filterValidLocalDropURLs(urls)
        guard !validURLs.isEmpty else {
            logTransfer("⚠️ Drop ignored: payload is not a valid local file list.")
            dropZoneWindow.resetFromSuccess()
            dropZoneWindow.setTransferDirection(.sending)
            dropZoneWindow.showError(message: "Drop files only")
            dropZoneWindow.show(under: statusItem)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if self.dropZoneWindow.isShowingError {
                    self.dropZoneWindow.hide()
                }
            }
            return
        }
        
        let targets = targetGroupsForCurrentSelection()
        
        guard !targets.isEmpty else {
            logTransfer("⚠️ Drop aborted: no target groups available for current selection.")
            dropZoneWindow.resetFromSuccess()
            dropZoneWindow.setTransferDirection(.sending)
            dropZoneWindow.showError(message: "Device Offline")
            dropZoneWindow.show(under: statusItem)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                if self.dropZoneWindow.isShowingError {
                    self.dropZoneWindow.hide()
                }
            }
            return
        }

        // 1. Initial Phase: Requesting
        // 先复位陈旧终态：成功/错误动画残留（isShowingSuccess）会挡住
        // 进度与终态呈现（setProgress/showSuccess 均守卫成功态），复位
        // 后再进请求相位，与前批残留态解耦。
        dropZoneWindow.resetFromSuccess()
        dropZoneWindow.setTransferDirection(.sending)
        dropZoneWindow.setStatusText("Requesting...")
        dropZoneWindow.isPerformingDrop = true
        self.isDropBatchAccepted = false

        // 批次句柄：批次进行期间按 ID 收集会话（transferChanged
        // 新传输事件到达即入批），驱动 dropZone 聚合进度；批次任务返回时
        // 句柄随三态收尾清空。批代 token 是批内会话的归属凭据：随发送
        // 管道透传进每个会话，面板挂点以 token 匹配当前批判归属（批次
        // 重入已被拒绝，token 不匹配的 dropZone 会话只可能是批外重试）。
        let batchScope = UUID()
        isDropBatchRunning = true
        dropBatchScope = batchScope
        dropBatchSessionIDs = []
        dropBatchFocusSessionID = nil

        Task {
            let app = self

            // 8s Grace period timer: if no response in 8s, hide to background
            let autoHideTask = Task {
                try? await Task.sleep(nanoseconds: 8 * 1_000_000_000)
                if !Task.isCancelled {
                    await MainActor.run {
                        // If still requesting and haven't started actual sending.
                        // 判定按批次相位（批次专属接受位 + 批次存活位），与面
                        // 板 isPerformingDrop 解耦：接收刚收尾复位的窄窗
                        // （showSuccess/showError 已清 isPerformingDrop、hide
                        // 完成回调已把面板复位 idle）不再整体跳过——批次照常
                        // 后台化（isRequestingInBackground 置位、菜单
                        // Requesting 行就位），批请求相位面板不残留。hide 侧
                        // 效应按面板方向收口：承载接收会话（receiving）时不
                        // 藏接收呈现，sending/idle 残留面板照常收口隐藏。
                        if !app.isDropBatchAccepted && app.isDropBatchRunning {
                            logTransfer("⏱️ Grace period expired: Hiding to background...")
                            if app.dropZoneWindow.transferDirection != .receiving {
                                app.dropZoneWindow.hide()
                            }
                            app.isRequestingInBackground = true
                            app.refreshStatusItemActivityIndicator()
                            app.updateMenu() // Refresh menu to show "Requesting" item
                        }
                    }
                }
            }

            // Safety net: Timeout for the entire handshake+transfer lifecycle
            // Will be cancelled once transfer actually starts (onAccepted)
            let timeoutTask = Task {
                try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
                if !Task.isCancelled {
                    await MainActor.run {
                        // 安全网与面板相位（isPerformingDrop/isShowingSuccess）
                        // 解耦：接收成功动画清位 isPerformingDrop 的窄窗内照
                        // 常触发，批内会话按批代 token 整批取消（只取消最后
                        // 一笔会留下挂起会话使批次任务悬挂）。批次存活位是生
                        // 命周期闸非面板相位——批次收尾竞态窗（计时已越过取
                        // 消检查）由它拦截，不误清收尾后的成功/错误动画。
                        guard self.isDropBatchRunning else { return }
                        logTransfer("🚨 App: Transfer timeout (120s), closing.")
                        Task {
                            await self.fileSender.cancelBatchTransfers(scope: batchScope)
                        }
                        // 方向守卫与 8s 判定同构：安全网取消批次会话（本
                        // 义），面板清位与 hide 仅落发送方向，接收进度呈现
                        // 不被藏掉、接收的 isPerformingDrop 不被误清。
                        if self.dropZoneWindow.transferDirection == .sending {
                            self.isRequestingInBackground = false
                            self.dropZoneWindow.isPerformingDrop = false
                            self.dropZoneWindow.hide()
                            self.refreshStatusItemActivityIndicator()
                            self.updateMenu()
                        }
                    }
                }
            }
            
            await fileSender.setOnCancelled { transferID, source, batchScope in
                logTransfer("🛑 [App] fileSender.onCancelled callback triggered (Async) for session \(transferID).")
                DispatchQueue.main.async {
                    // 会话归属守卫：回调常驻于 fileSender 且携带会话 ID、
                    // source 与批代 token——非拖放批次的出站会话（剪贴板/
                    // 截图自动同步、菜单发送）取消时不驱动 DropZone 面板、
                    // 不误取消批次的计时器；归属判据=source == .dropZone、
                    // 批次进行且 token 匹配当前批（token 非 nil 由批次进行
                    // 期 dropBatchScope 非 nil 保证，nil==nil 空匹配被批次
                    // 进行位前置拦截）——批外 dropZone 会话（控制台重试，
                    // token 为 nil）被 token 不匹配排除，不误取消批次计
                    // 时器、不误置接受位、不误弹 Cancelled。归属由回调同
                    // 步自带、不依赖事件桥入批时序，接收呈现不被出站取消
                    // 覆盖，完成反馈归各自通知/日志链路。
                    guard app.isDropBatchRunning, source == .dropZone,
                          batchScope != nil, batchScope == app.dropBatchScope else { return }
                    app.isRequestingInBackground = false
                    app.refreshStatusItemActivityIndicator()
                    app.updateMenu()
                    logTransfer("🛑 [App] fileSender.onCancelled handling on MainActor. PerformingDrop: \(app.dropZoneWindow.isPerformingDrop), ShowingSuccess: \(app.dropZoneWindow.isShowingSuccess)")
                    // 收发分向守卫（取消路径对齐终态分支）：方向不匹配时取
                    // 消不弹错误面板，反馈走日志链路，不覆盖接收呈现。
                    if app.dropZoneWindow.isPerformingDrop && !app.dropZoneWindow.isShowingSuccess
                        && app.dropZoneWindow.transferDirection == .sending {
                        logTransfer("🚨 [App] Showing Cancelled error on DropZoneWindow.")
                        app.dropZoneWindow.showError(message: "Cancelled")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            app.dropZoneWindow.hide()
                        }
                    } else {
                         logTransfer("⚠️ [App] Ignored cancellation because window state doesn't match dropping state.")
                    }
                }
            }

            // A. Prepare Phase callbacks
            await fileSender.setOnAccepted { transferID, source, batchScope in
                Task { @MainActor in
                    // 会话归属守卫：回调常驻于 fileSender 且携带会话 ID、
                    // source 与批代 token——任何 source 的出站会话被对端接
                    // 受都会触发这里；归属判据=source == .dropZone、批次进
                    // 行且 token 匹配当前批（token 非 nil 由批次进行期
                    // dropBatchScope 非 nil 保证），由回调同步自带、不依赖
                    // 事件桥入批时序（事件桥与回调通道无共享 FIFO，集合成
                    // 员判据在事件消费延迟超一次 prepare-upload 往返时会静
                    // 默漏判，8s 误后台化+120s 误取消在途传输），非拖放批
                    // 次与批外 dropZone 会话（控制台重试，token 为 nil）静
                    // 默跳过，不抢占 DropZone 面板、不误取消拖放批次的宽
                    // 限/超时计时器；完成反馈归各自通知链路。
                    guard app.isDropBatchRunning, source == .dropZone,
                          batchScope != nil, batchScope == app.dropBatchScope else { return }
                    autoHideTask.cancel() // Cancel the 8s grace timer immediately on acceptance
                    timeoutTask.cancel()  // Cancel the 120s safety net — transfer is active now

                    app.isDropBatchAccepted = true
                    app.isRequestingInBackground = false
                    app.updateMenu() // Remove requesting item

                    // 面板呈现（批次状态之外，受方向守卫）：面板承载接收会
                    // 话（receiving）时不触碰——resetFromSuccess 会把方向复
                    // 位 idle 并清 isPerformingDrop，setTransferDirection
                    // (.sending) 再切向发送侧后，接收进度事件被 setProgress
                    // 的方向守卫永久丢弃，接收呈现彻底丢失。idle 视为面板
                    // 空闲：批次启动已切 sending，idle 只出现在接收会话收
                    // 尾复位之后，发送相位照常落板。
                    if app.dropZoneWindow.transferDirection != .receiving {
                        app.dropZoneWindow.resetFromSuccess() // Clear "Requesting" state
                        app.dropZoneWindow.setTransferDirection(.sending)
                        // 发起状态行：单目标呈现设备名（既有形态）；多目标
                        // 走 `Sending to \(n) devices...` 键（占位替换）。
                        let statusText: String
                        if targets.count > 1 {
                            statusText = AirLaneLocalization
                                .localized("Sending to \\(n) devices...")
                                .replacingOccurrences(of: "\\(n)", with: "\(targets.count)")
                        } else {
                            statusText = "Sending to \(targets.first.map { app.displayTitle(for: $0) } ?? "device")..."
                        }
                        app.dropZoneWindow.setStatusText(statusText)
                        app.dropZoneWindow.isPerformingDrop = true

                        // Only show window if it was NOT hidden by the 3s timer
                        // (User said "挂后台", so we respect the background state if it already went there)
                        if app.dropZoneWindow.alphaValue > 0.1 {
                            app.dropZoneWindow.show(under: app.statusItem)
                        } else {
                            logTransfer("📲 Transfer started in background mode.")
                            app.refreshStatusItemActivityIndicator()
                        }
                    }
                }
            }

            // 进度呈现（事件驱动）：handleRuntimeEvent 按 ID 路由批内会话
            // 的 transferChanged 事件重算聚合（TransferBatchProgress）更新
            // dropZone，不设发送侧进度单回调（多会话下后设者覆盖前者，
            // 互串缺陷）；接收侧 transferServer.setOnProgress 是另一条链
            // 路，不受影响。

            // B. Perform actual send：文件 payload 经统一
            // 管道 sendToSelectedGroups——组执行单元并行（共享出站队列
            // K=3，席位满排队），for-await 串行循环废除；批次句柄
            // （launchedSessionIDs）与三态汇总随 SendBatchResult 返回，任务
            // 17 消费聚合。
            let result = await self.sendToSelectedGroups(
                payload: .files(validURLs),
                source: .dropZone,
                batchScope: batchScope
            )

            timeoutTask.cancel()

            let targetName = targets.first.map { app.displayTitle(for: $0) } ?? "device"
            let totalDroppedBytes = validURLs.reduce(Int64(0)) {
                $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }

            // C. Completion Phase（三态：批次终态按 SendBatchSummary 汇总）
            await MainActor.run {
                // 批次句柄收尾：批次全部终态，聚合会话集清空；
                // SendBatchResult.launchedSessionIDs（executor 正常返回=成
                // 功会话集合）作为批次句柄的权威对账记录——失败会话不入聚
                // 合，三态汇总已覆盖其呈现。
                logTransfer(
                    "📦 [Drop] Batch finished: \(result.summary.succeededCount)/\(result.summary.totalCount) targets, "
                        + "sessions [\(result.launchedSessionIDs.map(\.uuidString).joined(separator: ", "))]"
                )
                self.isDropBatchRunning = false
                self.dropBatchScope = nil
                self.dropBatchSessionIDs = []
                self.dropBatchFocusSessionID = nil

                switch result.summary.kind {
                case .allSucceeded:
                    logTransfer("✅ Final Success: Showing popup.")
                    app.postSentTransferCompletedNotification(
                        fileURLs: validURLs,
                        targetName: targetName,
                        totalBytes: totalDroppedBytes
                    )
                    app.isRequestingInBackground = false
                    app.refreshStatusItemActivityIndicator()
                    app.updateMenu()
                    // 收发分向守卫：面板正承载接收会话时不覆盖为发送成功
                    // 呈现；方向匹配时保持弹窗反馈（含后台悬挂态——方向
                    // 未被重置）。被丢弃的终态走控制台活动兜底——通知被
                    // 传输结果分类门控，面板被占+通知关双叠加时批次结果
                    // 仍有可见反馈面（对齐接收侧终态兜底形态）。
                    if dropZoneWindow.transferDirection == .sending {
                        dropZoneWindow.showSuccess(text: "Sent!")
                        app.dropZoneWindow.show(under: app.statusItem)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            self.dropZoneWindow.hide()
                        }
                    } else {
                        recordConsoleActivity(
                            title: "Transfer sent",
                            detail: "Sent to \(targetName)",
                            symbolName: "tray.and.arrow.up.fill",
                            tone: .good
                        )
                    }
                case .partiallySucceeded:
                    // 部分成功（macOS 新增态）：批次终态沿用汇总文案——
                    // dropZone 呈部分成功错误样式（成功台数/总数），失败
                    // 明细走通知（门控）。
                    let partialText = app.partialSuccessSummaryText(result.summary)
                    logTransfer("⚠️ Drop partially succeeded: \(partialText)")
                    // 分类门控（传输结果类，来源：拖放批次部分成功的失败
                    // 明细终态）。
                    if app.runtimeConfiguration.isNotificationEnabled(.transferResult) {
                        app.notificationService.postTransferFailed(
                            title: partialText,
                            body: app.sendBatchFailureLines(result.summary.failedTargets)
                        )
                    }
                    app.isRequestingInBackground = false
                    app.refreshStatusItemActivityIndicator()
                    app.updateMenu()
                    // 收发分向守卫：面板承载接收会话时错误走通知，不覆盖；
                    // 通知关闭时控制台活动兜底（见上方 allSucceeded 注）。
                    if dropZoneWindow.transferDirection == .sending {
                        dropZoneWindow.showError(message: partialText)

                        // Always show error popup, even if minimized to menu
                        app.dropZoneWindow.show(under: app.statusItem)
                        logTransfer("🚨 UI: Showing partial success status: \(partialText)")

                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                            if self.dropZoneWindow.isShowingError {
                                self.dropZoneWindow.hide()
                            }
                        }
                    } else {
                        recordConsoleActivity(
                            title: partialText,
                            detail: app.sendBatchFailureLines(result.summary.failedTargets),
                            symbolName: "exclamationmark.triangle.fill",
                            tone: .warning
                        )
                    }
                case .allFailed:
                    let lastErrorCode = result.summary.failedTargets.first?.failureCode
                    let failureLines = app.sendBatchFailureLines(result.summary.failedTargets)
                    app.postTransferFailedNotification(
                        title: "Send Failed",
                        code: lastErrorCode,
                        detail: failureLines
                    )
                    // 归码映射（批次结果只有归码无原始错误文案，按
                    // failureCode 落用户向桶）：网络类 → Device Offline、
                    // 拒绝/PIN → Declined by Peer、其余 → Transfer Failed。
                    // onCancelled 先于批次收尾弹出的「Cancelled」错误窗优
                    // 先保留，不覆盖。
                    let msg: String
                    switch lastErrorCode {
                    case "network_unavailable":
                        msg = "Device Offline"
                    case "peer_declined", "pin_rejected":
                        msg = "Declined by Peer"
                    default:
                        msg = "Transfer Failed"
                    }
                    // 整批取消必致批次失败收尾：120s 安全网到期按批代
                    // token 取消全批会话，onCancelled 先弹的「Cancelled」
                    // 错误窗存活期内由保留分支接住；该窗 2 秒自动隐藏
                    // 先于收尾到达时，收尾 showError 的 3 秒窗即批次失
                    // 败的失败反馈面——非重复弹窗缺陷，属 D5 链既定交
                    // 互形态。
                    if dropZoneWindow.isShowingError {
                        logTransfer("🛑 [App] Drop finished after cancellation; keeping the cancel popup.")
                    } else {
                        app.isRequestingInBackground = false
                        app.refreshStatusItemActivityIndicator()
                        app.updateMenu()
                        // 收发分向守卫：面板承载接收会话时错误走通知，不覆盖；
                        // 通知关闭时控制台活动兜底（见上方 allSucceeded 注）。
                        if dropZoneWindow.transferDirection == .sending {
                            dropZoneWindow.showError(message: msg)

                            // Always show error popup, even if minimized to menu
                            app.dropZoneWindow.show(under: app.statusItem)
                            logTransfer("🚨 UI: Showing error status: \(msg)")

                            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                                if self.dropZoneWindow.isShowingError {
                                    self.dropZoneWindow.hide()
                                }
                            }
                        } else {
                            recordConsoleActivity(
                                title: "File send failed",
                                detail: app.sendBatchFailureLines(result.summary.failedTargets),
                                symbolName: "exclamationmark.triangle.fill",
                                tone: .warning
                            )
                        }
                    }
                }
                app.isDropBatchAccepted = false
            }
        }
    }

    func startClipboardService() {
        clipboardService.stop()
        // 重新接上剪贴板变化的回调
        clipboardService.onNewContent = { [weak self] newText in
            guard let self = self else { return }
            guard self.isAutoClipboardSyncEnabled else { return }
            guard !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

            let targets = self.targetGroupsForCurrentSelection()

            guard !targets.isEmpty else {
                print("📋 剪贴板已更新，但没有可用的目标设备")
                return
            }

            print("📋 检测到剪贴板变化 (\(newText.count) 字符)，准备自动发送给 \(targets.count) 个设备组")

            Task { @MainActor [weak self] in
                // 静默失败语义（设计稿明文）：经统一管道发送，不弹通知，
                // 只诊断日志与控制台活动（逐组活动由组执行单元落账）；成
                // 功也不弹自动通知，维持文本自动同步现状。无人值守链路
                // 传 .silent——401 不弹模态，PIN 拒绝经单次去抖通知提示。
                guard let self else { return }
                let result = await self.sendToSelectedGroups(
                    payload: .text(newText),
                    source: .clipboard,
                    pinPolicy: .silent
                )
                self.postPeerPinRequiredNoticesIfNeeded(for: result, groups: targets)
                let failedNames = result.summary.failedTargets.map(\.displayName).joined(separator: ", ")
                switch result.summary.kind {
                case .allSucceeded:
                    logTransfer("✅ 自动剪贴板同步完成：\(result.summary.succeededCount) 个目标")
                case .partiallySucceeded:
                    logTransfer("⚠️ 自动剪贴板同步部分失败（\(result.summary.succeededCount)/\(result.summary.totalCount)）：\(failedNames)")
                case .allFailed:
                    logTransfer("❌ 自动剪贴板同步全部失败：\(failedNames)")
                }
            }
        }

        // 🚀 新增图片剪贴板监听
        clipboardService.onNewImage = { [weak self] imageData in
            guard let self = self else { return }
            guard self.isAutoScreenshotSyncEnabled else { return }

            // 发送侧预检：超限不发（对端判定必然落空，防空跑会话），
            // 通知走剪贴板同步分类门控（来源：自动剪贴板图片同步链路
            // 的超限预检反馈）。
            if Int64(imageData.count) > ClipboardPayloadRules.clipboardImageByteLimit {
                print("🖼 剪贴板图片 \(imageData.count) bytes 超过 \(ClipboardPayloadRules.clipboardImageByteLimit) bytes 上限，跳过自动同步")
                guard self.runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
                self.notificationService.postClipboardTextReceived(
                    title: AirLaneLocalization.localized("Image too large to sync"),
                    body: ByteCountFormatter.string(fromByteCount: Int64(imageData.count), countStyle: .file)
                )
                return
            }

            let targets = self.targetGroupsForCurrentSelection()

            guard !targets.isEmpty else { return }
            print("🖼 检测到剪贴板图片 (\(imageData.count) bytes)，准备发送给 \(targets.count) 个设备组...")

            Task { @MainActor [weak self] in
                // 静默失败语义对齐文本侧：经统一管道、不弹通知，只诊断
                // 日志与控制台活动。无人值守链路传 .silent——401 不弹模
                // 态，PIN 拒绝经单次去抖通知提示。
                guard let self else { return }
                let result = await self.sendToSelectedGroups(
                    payload: .image(imageData),
                    source: .clipboardImage,
                    pinPolicy: .silent
                )
                self.postPeerPinRequiredNoticesIfNeeded(for: result, groups: targets)
                let failedNames = result.summary.failedTargets.map(\.displayName).joined(separator: ", ")
                switch result.summary.kind {
                case .allSucceeded:
                    logTransfer("✅ 自动剪贴板图片同步完成：\(result.summary.succeededCount) 个目标")
                case .partiallySucceeded:
                    logTransfer("⚠️ 自动剪贴板图片同步部分失败（\(result.summary.succeededCount)/\(result.summary.totalCount)）：\(failedNames)")
                case .allFailed:
                    logTransfer("❌ 自动剪贴板图片同步全部失败：\(failedNames)")
                }
            }
        }

        clipboardService.start(
            listenForText: isAutoClipboardSyncEnabled,
            listenForImages: isAutoScreenshotSyncEnabled
        )
    }

    private func updateAutomationServices() {
        startClipboardService()

        guard isScreenshotFileSyncEnabled else {
            screenshotWatcher.stop()
            refreshSettingsWindowIfNeeded()
            return
        }

        let captureDirectory = ScreenshotWatcher.defaultCaptureDirectory()
        screenshotWatcher.start(directory: captureDirectory) { [weak self] url in
            self?.handleNewScreenshot(url)
        }
        refreshSettingsWindowIfNeeded()
    }

    private func handleNewScreenshot(_ url: URL) {
        guard selectedDeviceGroupKey != broadcastSelectionKey,
              let group = buildDeviceGroups().first(where: { $0.key == selectedDeviceGroupKey }),
              group.candidates.contains(where: { isTrustedFingerprint($0.id) }) else {
            recordConsoleActivity(
                title: "Screenshot not sent",
                detail: "Choose one trusted device for automatic screenshots",
                symbolName: "lock.trianglebadge.exclamationmark",
                tone: .warning
            )
            return
        }

        Task {
            do {
                // 无人值守链路传 .silent：401 不弹模态（对端开 PIN 时静默
                // 失败），PIN 拒绝经单次去抖通知提示。
                try await sendFilesWithFallback(
                    [url],
                    to: group,
                    source: .screenshot,
                    pinPolicy: .silent
                )
                recordConsoleActivity(
                    title: "Screenshot sent",
                    detail: url.lastPathComponent,
                    symbolName: "camera.viewfinder",
                    tone: .good
                )
            } catch {
                if FileSender.isPinRejection(error), let candidate = group.candidates.first {
                    notifyPeerPinRequiredOnce(alias: candidate.alias, fingerprint: candidate.id)
                }
                recordConsoleActivity(
                    title: "Screenshot send failed",
                    detail: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    tone: .warning
                )
            }
        }
    }

    /// 自动链路（.silent）批次结果的 PIN 拒绝去抖提示：逐失败目标按
    /// pin_rejected 归类命中才提醒（其他失败形态不提示），单次去抖走
    /// notifyPeerPinRequiredOnce。
    private func postPeerPinRequiredNoticesIfNeeded(
        for result: SendBatchResult,
        groups: [DeviceGroupViewModel]
    ) {
        guard !result.summary.failedTargets.isEmpty else { return }
        let groupsByKey = Dictionary(uniqueKeysWithValues: groups.map { ($0.key, $0) })
        for failure in result.summary.failedTargets where failure.failureCode == "pin_rejected" {
            guard let group = groupsByKey[failure.key],
                  let candidate = group.candidates.first else { continue }
            notifyPeerPinRequiredOnce(alias: candidate.alias, fingerprint: candidate.id)
        }
    }

    /// 单次去抖的 PIN 要求提醒（自动链路专用）：同指纹会话内只提醒一
    /// 次，该设备任一发送成功后由 rememberSuccessfulDevice 重置可再提
    /// 醒。通知归 ClipboardSync 分类（分类闸+母闸都开才发）。
    private func notifyPeerPinRequiredOnce(alias: String, fingerprint: String) {
        guard peerPinNoticeDebounce.shouldNotify(
            fingerprint: fingerprint,
            notificationsEnabled: runtimeConfiguration.isNotificationEnabled(.clipboardSync)
        ) else { return }
        notificationService.postClipboardTextReceived(
            title: AirLaneLocalization.localized("PIN Required"),
            body: AirLaneLocalization.localized("\(alias) requires a PIN. Send manually once to remember it.")
        )
    }

    private func updateTransferSaveDirectories() async {
        let saveDirectory = configuredDownloadDirectory
        let mediaDirectory = configuredMediaDirectory
        await transferServer.setGetSaveDirectory { file in
            let mimeType = file.fileType.lowercased()
            return mimeType.hasPrefix("image/") || mimeType.hasPrefix("video/")
                ? mediaDirectory
                : saveDirectory
        }
    }

    func startTransferServer() async {
        await updateTransferSaveDirectories()

        await transferServer.setOnPinValidation { [weak self] submittedPin in
            guard let self else { return true }
            return await self.shouldAdmitIncomingPin(submittedPin)
        }

        await transferServer.setOnHealthChanged { [weak self] health in
            DispatchQueue.main.async {
                guard let self else { return }
                self.transferServerHealth = health
                self.handleTransferServerHealthChange(health)
                self.refreshSettingsWindowIfNeeded()
                self.updateMenu()
            }
        }

        // Setup Reverse Discovery Callback
        await transferServer.setOnDeviceRegistered { [weak self] device in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard !DiscoveryIdentity.fingerprintsMatch(device.id, self.fingerprint) else {
                    self.removeLocalDeviceFromDiscoveryState(matching: self.fingerprint)
                    return
                }
                self.devices[device.id] = device
                self.recordConsoleActivity(
                    title: "Device reachable",
                    detail: "\(device.alias) · \(device.ip)",
                    symbolName: "dot.radiowaves.left.and.right",
                    tone: .good
                )
                self.updateMenu()
            }
        }

        await transferServer.setOnTextReceived { [weak self] text in
            DispatchQueue.main.async {
                print("Received text from remote, updating clipboard...")
                self?.recentIncomingClipboardText = text
                self?.clipboardService.setContent(text)
            }
        }

        await transferServer.setOnImageReceived { [weak self] imageData in
            DispatchQueue.main.async {
                print("Received clipboard image from remote, updating clipboard...")
                self?.recentIncomingClipboardImage = imageData
                self?.clipboardService.setContent(imageData)
            }
        }

        await transferServer.setOnCancelReceived { sessionID in
            logTransfer("🛑 [App] Incoming receiver session cancelled: \(sessionID)")
        }
        
        await transferServer.setOnTransferRequest { [weak self] request in
            logTransfer("📥 [App] Incoming transfer request from \(request.senderAlias) (\(request.fileCount) files, \(request.totalSize) bytes)")
            guard let self else { return false }
            let accepted = await self.shouldAcceptIncomingTransfer(request)
            if accepted {
                await self.rememberIncomingRequest(request)
                await self.showIncomingTransferStarted(request)
            }
            return accepted
        }

        await transferServer.setOnProgress { [weak self] _, progress in
            DispatchQueue.main.async {
                self?.dropZoneWindow.setProgress(progress, direction: .receiving)
            }
        }

        await transferServer.setOnTransferComplete { [weak self] completion in
            guard let self = self else { return }
            DispatchQueue.main.async {
                logTransfer("🏁 [App] Incoming transfer complete. Success: \(completion.success), Error: \(completion.message ?? "nil")")

                if completion.success {
                    // 剪贴板文本/图片仅写入系统剪贴板、不落盘：控制台细节按
                    // 实际去向表述。去向口径与通知形态同一决策单源
                    // （IncomingCompletionNoticeDecision.consoleActivityDetail，
                    // 决策在通知方法入口暂存位消费前构造）：有剪贴板写回
                    // （混带/全判据与单文件形态同口径，Web auto-accept 短
                    // 路会话同汇）记剪贴板去向，纯普通（含多文件图片落
                    // 盘）记落盘去向——两口径不漂移。
                    let decision = self.postIncomingTransferCompletedNotification(webShareCompletion: completion)
                    self.recordConsoleActivity(
                        title: "Transfer received",
                        detail: decision.consoleActivityDetail == .writtenToClipboard
                            ? "Written to clipboard"
                            : "Saved to Downloads",
                        symbolName: "tray.and.arrow.down.fill",
                        tone: .good
                    )
                    // 收发分向守卫：面板承载出站会话时不覆盖为接收成功呈
                    // 现（接收通知已发）；方向匹配时弹窗呈「↓ 保存成功！」。
                    if self.dropZoneWindow.transferDirection == .receiving {
                        self.dropZoneWindow.showSuccess(text: "Saved!")
                        self.dropZoneWindow.show(under: self.statusItem)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            self.dropZoneWindow.hide()
                        }
                    }
                } else {
                    // 暂存位与会话成败同生命周期收敛：失败会话同样清空剪
                    // 贴板暂存位——混带会话文本写回先行置位、后续文件落
                    // 盘失败时，残留暂存会被下一任意形态的成功会话在通
                    // 知入口误捕（误发剪贴板单发并误记控制台去向）；server
                    // 侧五类失败完成回调（本地取消/超时/上传失败/落盘失
                    // 败/对端取消）全汇入本分支，单点清理即全量覆盖。
                    self.pendingIncomingRequest = nil
                    self.recentIncomingClipboardText = nil
                    self.recentIncomingClipboardImage = nil
                    self.postTransferFailedNotification(
                        title: "Receive Failed",
                        detail: completion.message ?? ""
                    )
                    let msg: String
                    let errLower = (completion.message ?? "").lowercased()
                    if errLower.contains("cancel") || errLower.contains("truncated") {
                        msg = "Cancelled"
                    } else {
                        msg = "Failed"
                    }
                    self.recordConsoleActivity(
                        title: "Transfer failed",
                        detail: completion.message ?? "Incoming transfer failed",
                        symbolName: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                    // 收发分向守卫：面板承载出站会话时错误走通知，不覆盖。
                    if self.dropZoneWindow.transferDirection == .receiving {
                        self.dropZoneWindow.showError(message: msg)
                        self.dropZoneWindow.show(under: self.statusItem)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                             if self.dropZoneWindow.isShowingError {
                                 self.dropZoneWindow.hide()
                             }
                        }
                    }
                }
            }
        }

        do {
            if discoveryService.protocolType == .https {
                logTransfer("🌐 Fetching certificate for HTTPS Server...")
                let p12Data = try await CertificateManager.shared.getP12Data()
                try await transferServer.start(p12Data: p12Data)
            } else {
                logTransfer("🌐 Starting Server in HTTP mode...")
                try await transferServer.start()
            }
        } catch {
            logTransfer("❌ CRITICAL: Failed to start Transfer Server: \(error)")
            logTransfer("❌ Current Mode: \(discoveryService.protocolType). NO FALLBACK allowed to prevent protocol mismatch.")
            diagnosticsError = error.localizedDescription
            // Do NOT try to start in plain mode here. If it fails, we want it to fail loudly.
        }
        transferServerHealth = await transferServer.healthSnapshot()
        refreshSettingsWindowIfNeeded()
    }

    /// 出站身份支（出站与监听端共用同一 PKCS#12：对端 TLS 握手要求客
    /// 户端证书时出示设备身份；对端不要求时 URLSession 不会收到该类质
    /// 询，行为不变）。证书同步 XPC 链迁后台执行器（老M 符号化栈坐实
    /// 的主线程 Security 告警源：非隔离 async 函数在首个实际挂起前的
    /// 同步段跑调用者执行器——启动链从 MainActor Task 进入且
    /// getP12Data 的 actor fast-path 不发生真实挂起时，
    /// loadCredential 的 SecPKCS12Import→SecTrustEvaluateIfNecessary
    /// 同步链全程占主线程 36ms；与监听器路径的 secIdentityFromP12 跑
    /// actor 同款对齐）。Task.detached 的 await 必然跨执行器真实挂
    /// 起，凭据/指纹消费链回 MainActor 接线，主线程零证书 XPC——主
    /// 线程无 SecPKCS12Import 帧即启动秒内告警消失（复测判据）。
    /// restartNetworkingStack 的三处调用点（启动/协议切换/运行时重启）
    /// 经本方法同修受益；startTransferServer 服务支（actor 内）零改动。
    private func establishOutboundIdentity() async {
        do {
            let p12Data = try await CertificateManager.shared.getP12Data()
            let credential = try await Task.detached(priority: .userInitiated) {
                try OutboundClientIdentity.loadCredential(p12Data: p12Data)
            }.value
            await fileSender.setClientIdentity(credential)
            discoveryService.setClientIdentity(credential)
            if let presentedFingerprint = OutboundClientIdentity.fingerprint(of: credential) {
                logTransfer("🔐 Outbound client identity ready (fingerprint \(shortFingerprint(presentedFingerprint)))")
            }
        } catch {
            logTransfer("⚠️ Outbound client identity unavailable: \(error.localizedDescription)")
        }
    }

    private func restartNetworkingStack(clearTransientDevices: Bool = false) async {
        isPublishingPreferredDiscoveryHosts = false
        broadcastTimer?.invalidate()
        broadcastTimer = nil
        selectedTargetFreshnessTimer?.invalidate()
        selectedTargetFreshnessTimer = nil
        selectedTargetRecoveryTimer?.invalidate()
        selectedTargetRecoveryTimer = nil
        if hasStartedNetworkingStack {
            await transferServer.stop()
            discoveryService.stop()
            clipboardService.stop()
        }

        if clearTransientDevices {
            let keptDevices = devices.filter {
                let groupKey = self.deviceGroupKey(for: $0.value)
                return self.historyDeviceGroupKeys.contains(groupKey) || self.selectedDeviceGroupKey == groupKey
            }
            self.devices = keptDevices
        }

        let targetProtocol = preferredLocalProtocol
        if targetProtocol == .http {
            logTransfer("🌐 LAN compatibility mode enabled. Using plain HTTP for local receiver/discovery.")
        } else {
            logTransfer("🔐 Secure LAN mode enabled. Using HTTPS for local receiver/discovery.")
        }

        self.transferServer = HTTPTransferServer(
            fingerprint: fingerprint,
            transferCoordinator: transferCoordinator
        )
        self.discoveryService = UDPDiscoveryService(fingerprint: fingerprint, protocolType: targetProtocol)
        // 传输监听备选链与宣告回写随网络栈重建归位：新 server 从首选
        // 端口重跑候选链，健康流首次回写强制执行（旧回写值指向旧
        // server 的监听会话，直接沿用会让新 discovery 宣告漂移端口）。
        lastAnnouncedTransferPort = nil
        self.fileSender = FileSender(
            fingerprint: fingerprint,
            localProtocol: targetProtocol,
            transferCoordinator: transferCoordinator,
            artifactStore: transferArtifactStore,
            queue: outboundTransferQueue
        )
        self.clipboardSender = ClipboardSender(fileSender: fileSender)
        await establishOutboundIdentity()
        webShareServer?.setTransferServer(transferServer)
        // 对端 PIN 记忆注入随网络栈重建逐次重注：store 是 App 级单例
        // （不随重建销毁），FileSender 每次重建都在此取回同一引用。记
        // 忆落库通知同点位接线：设置窗开着时新条目即时刷新（不等失焦
        // 再聚焦）。
        await fileSender.setPeerPinStore(peerPinStore)
        await fileSender.setOnPeerPinRemembered { [weak self] _ in
            Task { @MainActor in
                await self?.refreshRememberedPinSummaries()
            }
        }
        await fileSender.setOnPinRequired { [weak self] peerAlias, peerFingerprint, isRepinning in
            guard let self else { return (nil, false) }
            return await self.requestPeerPinForSender(
                alias: peerAlias,
                fingerprint: peerFingerprint,
                isRepinning: isRepinning
            )
        }

        startDiscovery()

        // Give UDP discovery a moment to bind before TCP starts on the same service port.
        try? await Task.sleep(nanoseconds: 500_000_000)

        await startTransferServer()
        updateAutomationServices()
        hasStartedNetworkingStack = true
        updateDiscoveryTimers()
        updateMenu()
    }

    private func setupNetworkLifecycleMonitoring() {
        networkPathMonitor.pathUpdateHandler = { [weak self] path in
            let signature = Self.networkPathSignature(path)
            DispatchQueue.main.async {
                self?.handleNetworkPathChange(signature: signature, isSatisfied: path.status == .satisfied)
            }
        }
        networkPathMonitor.start(queue: networkPathMonitorQueue)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.hasStartedNetworkingStack else { return }
                self.restartDiscoveryService(reason: "workspace-wake", triggerScan: false)
                self.discoveryService.triggerScan(allowSubnetSweep: false)
            }
        }
    }

    nonisolated private static func networkPathSignature(_ path: NWPath) -> String {
        let interfaces = [
            path.usesInterfaceType(.wiredEthernet) ? "ethernet" : nil,
            path.usesInterfaceType(.wifi) ? "wifi" : nil,
            path.usesInterfaceType(.other) ? "other" : nil,
        ].compactMap { $0 }.joined(separator: ",")
        return "\(path.status)-\(interfaces)-expensive:\(path.isExpensive)-constrained:\(path.isConstrained)"
    }

    private func handleNetworkPathChange(signature: String, isSatisfied: Bool) {
        isNetworkPathSatisfied = isSatisfied
        refreshSettingsWindowIfNeeded()
        defer { lastNetworkPathSignature = signature }
        guard let previous = lastNetworkPathSignature, previous != signature else { return }
        guard hasStartedNetworkingStack, isSatisfied else {
            if hasStartedNetworkingStack, !isSatisfied {
                recordConsoleActivity(
                    title: "Network unavailable",
                    detail: "AirLane will recover when the LAN returns",
                    symbolName: "wifi.exclamationmark",
                    tone: .warning
                )
            }
            return
        }
        logTransfer("🌐 Network path changed; rebinding passive discovery")
        restartDiscoveryService(reason: "network-path-change", triggerScan: false)
        discoveryService.triggerScan(allowSubnetSweep: false)
    }
    
    func startDiscovery() {
        isPublishingPreferredDiscoveryHosts = true
        publishPreferredDiscoveryHostsIfActive()

        discoveryService.onTransportFailure = { [weak self] reason in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.restartDiscoveryService(reason: reason, triggerScan: true)
            }
        }

        discoveryService.onDeviceFound = { [weak self] device in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard !DiscoveryIdentity.fingerprintsMatch(device.id, self.fingerprint) else {
                    self.removeLocalDeviceFromDiscoveryState(matching: self.fingerprint)
                    return
                }
                
                let previousDevice = self.devices[device.id]
                let isNewDevice = previousDevice == nil
                let endpointChanged = previousDevice?.ip != device.ip
                    || previousDevice?.port != device.port
                    || previousDevice?.https != device.https
                let metadataChanged = previousDevice?.alias != device.alias
                    || previousDevice?.deviceModel != device.deviceModel
                    || previousDevice?.deviceType != device.deviceType
                    || previousDevice?.version != device.version
                    || previousDevice?.download != device.download
                
                // Update device state (important for heartbeat/lastSeen)
                self.devices[device.id] = device
                self.recordKnownDiscoveryHost(device.ip)
                
                // Only rebuild UI when the device is new or its reachable endpoint changed.
                if isNewDevice {
                    logTransfer("✅ Discovery: Found device [\(device.alias)] at \(device.ip):\(device.port)")
                    self.recordConsoleActivity(
                        title: "Device reachable",
                        detail: "\(device.alias) · \(device.ip)",
                        symbolName: "dot.radiowaves.left.and.right",
                        tone: .good
                    )
                    self.updateMenu()
                    self.refreshOpenMenuAfterDiscoveryIfNeeded(reason: "new-device")
                } else if endpointChanged || metadataChanged {
                    logTransfer("🔁 Discovery: Updated device [\(device.alias)] -> \(device.ip):\(device.port)")
                    self.recordConsoleActivity(
                        title: "Device updated",
                        detail: "\(device.alias) · \(device.ip)",
                        symbolName: "arrow.triangle.2.circlepath",
                        tone: .neutral
                    )
                    self.updateMenu()
                    self.refreshOpenMenuAfterDiscoveryIfNeeded(reason: "endpoint-update")
                }
            }
        }
        
        discoveryService.start()
        probePreferredDiscoveryHosts(trigger: .startup, reason: "startup-preferred")
        
        // 🔋 发送一次初始广播，然后交由 updateDiscoveryTimers() 管理后续定时
        discoveryService.sendAnnouncement()
        probeConfiguredManualPeers(reason: "discovery-start")
        updateDiscoveryTimers()
    }
    
    @discardableResult
    private func restartDiscoveryService(reason: String, triggerScan: Bool) -> Bool {
        // 受理判定与状态位留在主线程：isRestartingDiscovery 重入闸 + 2s
        // cooldown 语义原位保留，返回值（false=节流/进行中）语义不变，
        // manual-refresh 调用点的 fallback 分支不受影响。
        let now = Date()
        if isRestartingDiscovery {
            logTransfer("⏳ Discovery restart already in progress. Skip [\(reason)].")
            return false
        }
        if now.timeIntervalSince(lastDiscoveryRestartAt) < discoveryRestartCooldown {
            logTransfer("⏱️ Discovery restart throttled. Skip [\(reason)].")
            return false
        }

        isRestartingDiscovery = true
        lastDiscoveryRestartAt = now

        let previousService = discoveryService
        let currentProtocol = previousService.protocolType
        let currentFingerprint = fingerprint
        logTransfer("♻️ Restarting discovery service: \(reason)")

        isPublishingPreferredDiscoveryHosts = false
        broadcastTimer?.invalidate()
        broadcastTimer = nil
        selectedTargetFreshnessTimer?.invalidate()
        selectedTargetFreshnessTimer = nil
        selectedTargetRecoveryTimer?.invalidate()
        selectedTargetRecoveryTimer = nil

        // 重活下放后台：stop（NW cancel 异步无阻塞）+ 新服务构造
        // （Host.current/网卡地址查询）+ start()（组播组描述符创建与
        // socket 起动）。安全边界：UDPDiscoveryService @unchecked
        // Sendable，NW 件全走自有 global 队列，无主线程要求；捕获值
        // （fingerprint String / protocolType）值语义。startDiscovery
        // 不下放——回调接线后的 onDeviceFound/onTransportFailure 由
        // Network.framework 队列直调、闭包内 main.async marshalling 兜
        // 底，且 updateDiscoveryTimers 的 Timer.scheduledTimer 必须挂
        // 主线程 RunLoop。stop 与新服务就绪之间 discovery 短暂静默，
        // 与同步版实现语义相同；旧服务挂起回调经 main.async 与重启
        // 流程主线程串行，最终一致。
        Task.detached(priority: .userInitiated) {
            previousService.stop()
            let newService = UDPDiscoveryService(fingerprint: currentFingerprint, protocolType: currentProtocol)
            newService.start()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.discoveryService = newService
                // 宣告端口回写随服务重建恢复：新实例默认宣告首选端口，
                // 备选生效/终态停发语义按当前回写值对齐（防重建后宣告
                // 端口漂移）。
                newService.setAnnouncedPort(self.lastAnnouncedTransferPort)
                self.startDiscovery()
                if triggerScan {
                    self.discoveryService.triggerScan()
                }
                self.isRestartingDiscovery = false
            }
        }
        return true
    }
    
    // 🔋 连接感知的定时器管理
    func updateDiscoveryTimers() {
        if selectedDeviceGroupKey == broadcastSelectionKey {
            selectedTargetFreshnessTimer?.invalidate()
            selectedTargetFreshnessTimer = nil
            selectedTargetRecoveryTimer?.invalidate()
            selectedTargetRecoveryTimer = nil

            guard broadcastTimer == nil else {
                scheduleNextDeviceExpiry()
                return
            }
            // Broadcast 模式：30s 广播
            broadcastTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.discoveryService.sendAnnouncement()
                }
            }
            broadcastTimer?.tolerance = 15.0 // 🔋
            logTransfer("🔋 Discovery: 广播模式，30s 广播")
        } else {
            broadcastTimer?.invalidate()
            broadcastTimer = nil

            let candidates = devices.values.filter {
                deviceGroupKey(for: $0) == selectedDeviceGroupKey
            }
            if candidates.contains(where: { isDeviceOnline($0) }) {
                selectedTargetRecoveryTimer?.invalidate()
                selectedTargetRecoveryTimer = nil
                scheduleSelectedTargetFreshnessCheck(for: candidates)
            } else {
                selectedTargetFreshnessTimer?.invalidate()
                selectedTargetFreshnessTimer = nil
                startSelectedTargetRecoveryIfNeeded()
            }
        }
        
        scheduleNextDeviceExpiry()
    }

    private func scheduleSelectedTargetFreshnessCheck(for candidates: [Device]) {
        selectedTargetFreshnessTimer?.invalidate()
        selectedTargetFreshnessTimer = nil

        guard let freshestSeenAt = candidates.map(\.lastSeen).max() else { return }
        let interval = max(1, freshestSeenAt.addingTimeInterval(deviceOnlineTimeout).timeIntervalSinceNow)
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateMenu()
                self.refreshSettingsWindowIfNeeded()
                self.updateDiscoveryTimers()
            }
        }
        timer.tolerance = min(5, interval * 0.1)
        selectedTargetFreshnessTimer = timer
    }

    private func startSelectedTargetRecoveryIfNeeded() {
        guard selectedTargetRecoveryTimer == nil else { return }

        recoverSelectedTarget(reason: "selected-target-offline")
        let timer = Timer.scheduledTimer(withTimeInterval: selectedTargetRecoveryInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recoverSelectedTarget(reason: "selected-target-offline-periodic")
            }
        }
        timer.tolerance = 10
        selectedTargetRecoveryTimer = timer
        logTransfer("🔋 Discovery: selected target offline; enabled bounded 30s recovery")
    }

    private func recoverSelectedTarget(reason: String) {
        guard isNetworkPathSatisfied, isPublishingPreferredDiscoveryHosts else { return }
        publishPreferredDiscoveryHostsIfActive()
        discoveryService.sendAnnouncement()
        probePreferredDiscoveryHosts(trigger: .offlineRecovery, reason: reason)
        probeConfiguredManualPeers(reason: reason)
    }

    private func scheduleNextDeviceExpiry(now: Date = Date()) {
        cleanupTimer?.invalidate()
        cleanupTimer = nil

        let expiryDates = devices.values.compactMap { device -> Date? in
            guard !isConfiguredManualDevice(device) else { return nil }
            let groupKey = deviceGroupKey(for: device)
            if selectedDeviceGroupKey != broadcastSelectionKey && groupKey == selectedDeviceGroupKey {
                return nil
            }
            return device.lastSeen.addingTimeInterval(retentionInterval(for: device))
        }
        guard let nextExpiry = expiryDates.min() else { return }
        let interval = max(1, nextExpiry.timeIntervalSince(now))
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.cleanupOfflineDevices()
            }
        }
        cleanupTimer?.tolerance = min(10, interval * 0.15)
    }
    
    private func cleanupOfflineDevices() {
        let now = Date()
        var hasChanges = false
        for (id, device) in self.devices {
            if isConfiguredManualDevice(device) {
                continue
            }
            let groupKey = deviceGroupKey(for: device)
            if selectedDeviceGroupKey != broadcastSelectionKey && groupKey == selectedDeviceGroupKey {
                // Keep current selection candidates to avoid immediate "Target Offline" flapping.
                continue
            }
            if now.timeIntervalSince(device.lastSeen) > retentionInterval(for: device) {
                logTransfer("🧹 Cleanup: Device [\(device.alias)] timed out and removed.")
                self.devices.removeValue(forKey: id)
                hasChanges = true
            }
        }
        if hasChanges {
            self.updateMenu()
        }
        scheduleNextDeviceExpiry(now: now)
    }
    
    func groupSelectionActionKey(_ groupKey: String) -> String {
        "group|\(groupKey)"
    }
    
    func deviceSelectionActionKey(_ deviceId: String) -> String {
        "device|\(deviceId)"
    }
    
    private func decodeSelectionActionKey(_ actionKey: String) -> (groupKey: String?, deviceId: String?) {
        if actionKey.hasPrefix("group|") {
            return (String(actionKey.dropFirst("group|".count)), nil)
        }
        if actionKey.hasPrefix("device|") {
            return (nil, String(actionKey.dropFirst("device|".count)))
        }
        return (nil, nil)
    }
    
    // MARK: - Application main menu

    /// LSUIElement 应用没有 nib，主菜单只能用代码装配：⌘W 关闭最前窗口、
    /// 文本框的 ⌘C/⌘V/⌘X/⌘Z/⌘A 编辑命令的按键等价都绑定在主菜单的标准
    /// 命令项上。菜单标题跟随 AirLaneLocalization 双语，语言切换时与状态
    /// 栏菜单一起重建。
    func installApplicationMainMenu() {
        let mainMenu = NSMenu()

        let applicationMenuItem = NSMenuItem()
        applicationMenuItem.submenu = buildApplicationMenu()
        mainMenu.addItem(applicationMenuItem)

        let fileMenuItem = NSMenuItem()
        fileMenuItem.submenu = buildFileMenu()
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        editMenuItem.submenu = buildEditMenu()
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        windowMenuItem.submenu = buildWindowMenu()
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func buildApplicationMenu() -> NSMenu {
        let menu = NSMenu(title: "AirLane")
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("About AirLane"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        ))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Quit AirLane"),
            action: #selector(quit),
            keyEquivalent: "q"
        ))
        return menu
    }

    private func buildFileMenu() -> NSMenu {
        let menu = NSMenu(title: AirLaneLocalization.localized("File"))
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Close Window"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        return menu
    }

    private func buildEditMenu() -> NSMenu {
        let menu = NSMenu(title: AirLaneLocalization.localized("Edit"))
        // undo:/redo:/cut:/copy:/paste: are responder actions AppKit declares
        // only in Objective-C; NSSelectorFromString builds the selectors
        // verbatim and NSMenu dispatches them through the responder chain.
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Undo"),
            action: NSSelectorFromString("undo:"),
            keyEquivalent: "z"
        ))
        let redo = NSMenuItem(
            title: AirLaneLocalization.localized("Redo"),
            action: NSSelectorFromString("redo:"),
            keyEquivalent: "Z"
        )
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Cut"),
            action: NSSelectorFromString("cut:"),
            keyEquivalent: "x"
        ))
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Copy"),
            action: NSSelectorFromString("copy:"),
            keyEquivalent: "c"
        ))
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Paste"),
            action: NSSelectorFromString("paste:"),
            keyEquivalent: "v"
        ))
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Select All"),
            action: #selector(NSResponder.selectAll(_:)),
            keyEquivalent: "a"
        ))
        return menu
    }

    private func buildWindowMenu() -> NSMenu {
        let menu = NSMenu(title: AirLaneLocalization.localized("Window"))
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Minimize"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))
        menu.addItem(NSMenuItem(
            title: AirLaneLocalization.localized("Zoom"),
            action: #selector(NSWindow.zoom(_:)),
            keyEquivalent: ""
        ))
        return menu
    }

    @objc func sendClipboard() {
        logUserAction("send-clipboard")
        // 双路径：先文本（既有优先级），无有效文本再查图片。
        if let str = NSPasteboard.general.string(forType: .string),
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sendClipboardText(str)
            return
        }

        if let imageData = clipboardService.readCurrentImagePNGData() {
            // 图片预检与自动链路同口径：超限不发，通知「图片过大未同
            // 步」。分类门控（剪贴板同步类，来源：手动发送剪贴板的超限
            // 预检反馈）。
            if Int64(imageData.count) > ClipboardPayloadRules.clipboardImageByteLimit {
                print("Clipboard image \(imageData.count) bytes exceeds \(ClipboardPayloadRules.clipboardImageByteLimit) bytes limit, not sending")
                guard runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
                notificationService.postClipboardTextReceived(
                    title: AirLaneLocalization.localized("Image too large to sync"),
                    body: ByteCountFormatter.string(fromByteCount: Int64(imageData.count), countStyle: .file)
                )
                return
            }
            sendClipboardImage(imageData)
            return
        }

        // 文本与图片皆无：内容无关措辞的空剪贴板通知。分类门控（剪贴
        // 板同步类，来源：手动发送剪贴板命令的操作反馈）。
        print("No sendable content in clipboard")
        guard runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
        notificationService.postClipboardTextReceived(
            title: AirLaneLocalization.localized("No sendable content in the clipboard"),
            body: AirLaneLocalization.localized("Copy text or an image on this Mac, then send it again.")
        )
    }

    /// 手动发送剪贴板文本：统一管道 sendToSelectedGroups
    /// 经 MultiTargetSendCoordinator 派发；三态汇总通知——全成沿用
    /// `Clipboard sent to \(names)` 既有形态，部分成功用插值键
    /// `\(succeeded)/\(count) devices succeeded`，全败走既有
    /// 失败通知（失败即已反馈：成功目标不另发成功通知）。通知走剪贴
    /// 板同步分类门控（来源：手动剪贴板文本发送链路——成功预览、失
    /// 败终态与无目标预检同属剪贴板域，与其成功通知归类一致）。
    private func sendClipboardText(_ str: String) {
        let targets = targetGroupsForCurrentSelection()
        print("Clipboard content found: \(str.count) chars")
        print("Sending to \(targets.count) device groups")
        print(
            "Targeting groups: "
                + targets.map { "\($0.primary.alias) (\($0.candidates.count) candidates)" }
                    .joined(separator: ", ")
        )

        guard !targets.isEmpty else {
            guard runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
            notificationService.postTransferFailed(
                title: AirLaneLocalization.localized("Clipboard send failed"),
                body: AirLaneLocalization.localized("Choose an online target first")
            )
            return
        }

        let preview = clipboardPreviewText(str)
        let separator = AirLaneLocalization.currentLanguage == .simplifiedChinese ? "、" : ", "
        let targetNames = targets.map { displayTitle(for: $0) }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.sendToSelectedGroups(payload: .text(str), source: .clipboard)

            guard self.runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
            switch result.summary.kind {
            case .allSucceeded:
                let names = targetNames.joined(separator: separator)
                self.notificationService.postClipboardTextReceived(
                    title: AirLaneLocalization.localized("Clipboard sent to \(names)"),
                    body: preview
                )
            case .partiallySucceeded:
                self.notificationService.postTransferFailed(
                    title: self.partialSuccessSummaryText(result.summary),
                    body: self.sendBatchFailureLines(result.summary.failedTargets)
                )
            case .allFailed:
                self.notificationService.postTransferFailed(
                    title: AirLaneLocalization.localized("Clipboard send failed"),
                    body: self.sendBatchFailureLines(result.summary.failedTargets)
                )
            }
        }
    }

    /// 手动发送剪贴板图片：统一管道 sendToSelectedGroups；
    /// 成功通知走图片专用插值键 `Clipboard image sent to \(names)`，
    /// 失败两态对齐文本路径（部分成功新键 / 全败既有形态）。通知走剪
    /// 贴板同步分类门控（归类依据同文本路径：同链路同域）。
    private func sendClipboardImage(_ imageData: Data) {
        let targets = targetGroupsForCurrentSelection()
        print("Clipboard image found: \(imageData.count) bytes")
        print("Sending to \(targets.count) device groups")

        guard !targets.isEmpty else {
            guard runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
            notificationService.postTransferFailed(
                title: AirLaneLocalization.localized("Clipboard send failed"),
                body: AirLaneLocalization.localized("Choose an online target first")
            )
            return
        }

        let separator = AirLaneLocalization.currentLanguage == .simplifiedChinese ? "、" : ", "
        let targetNames = targets.map { displayTitle(for: $0) }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.sendToSelectedGroups(payload: .image(imageData), source: .clipboardImage)

            guard self.runtimeConfiguration.isNotificationEnabled(.clipboardSync) else { return }
            switch result.summary.kind {
            case .allSucceeded:
                let names = targetNames.joined(separator: separator)
                // 插值落地：表值模板经 localized 取出后替换 \(names)
                // 占位，分隔符沿用文本路径既有 separator 形态。
                let title = AirLaneLocalization
                    .localized("Clipboard image sent to \\(names)")
                    .replacingOccurrences(of: "\\(names)", with: names)
                self.notificationService.postClipboardTextReceived(
                    title: title,
                    body: ByteCountFormatter.string(fromByteCount: Int64(imageData.count), countStyle: .file)
                )
            case .partiallySucceeded:
                self.notificationService.postTransferFailed(
                    title: self.partialSuccessSummaryText(result.summary),
                    body: self.sendBatchFailureLines(result.summary.failedTargets)
                )
            case .allFailed:
                self.notificationService.postTransferFailed(
                    title: AirLaneLocalization.localized("Clipboard send failed"),
                    body: self.sendBatchFailureLines(result.summary.failedTargets)
                )
            }
        }
    }

    /// 选择文件发送：文件 payload 经统一管道
    /// sendToSelectedGroups。全成沿用既有形态（组执行单元内的「Files
    /// sent」逐组活动记录，现状无通知）；部分成功与全败走三态汇总通知
    /// （门控），失败明细为批内逐目标归类行。
    @objc func chooseFilesToSend() {
        logUserAction("choose-files-to-send")
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        panel.prompt = AirLaneLocalization.localized("Send")
        activateAppBeforeModalPanel()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        let targets = targetGroupsForCurrentSelection()
        guard !targets.isEmpty else {
            recordConsoleActivity(
                title: "Files not sent",
                detail: "Choose an online target first",
                symbolName: "wifi.exclamationmark",
                tone: .warning
            )
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.sendToSelectedGroups(payload: .files(panel.urls), source: .filePicker)
            switch result.summary.kind {
            case .allSucceeded:
                // 沿用既有形态：逐组成功活动记录已在组执行单元（fallback）
                // 内落账，不另发通知。
                break
            case .partiallySucceeded:
                // 分类门控（传输结果类，来源：文件选择发送的部分成功失
                // 败明细终态）。
                guard self.runtimeConfiguration.isNotificationEnabled(.transferResult) else { return }
                self.notificationService.postTransferFailed(
                    title: self.partialSuccessSummaryText(result.summary),
                    body: self.sendBatchFailureLines(result.summary.failedTargets)
                )
            case .allFailed:
                // 分类门控（传输结果类，来源：文件选择发送的全败终态）。
                guard self.runtimeConfiguration.isNotificationEnabled(.transferResult) else { return }
                self.notificationService.postTransferFailed(
                    title: AirLaneLocalization.localized("Send Failed"),
                    body: self.sendBatchFailureLines(result.summary.failedTargets)
                )
            }
        }
    }

    // MARK: - Web Share

    private func handleWebShareStateChanged() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.webShareStateCache = await self.webShareService.snapshot()
            self.updateMenu()
            self.refreshSettingsWindowIfNeeded()
        }
    }

    private func webShareOptions() -> WebShareOptions {
        WebShareOptions(autoAccept: webShareAutoAccept, pin: webSharePin)
    }

    /// Share link URLs: one `http://<ip>:53319` entry per private IPv4
    /// address of this Mac, falling back to the loopback address when no
    /// LAN address is available.
    var webShareLinkURLs: [String] {
        let addresses = LocalNetworkIdentity.allPrivateIPv4Addresses()
        let hosts = addresses.isEmpty ? ["127.0.0.1"] : addresses
        return hosts.map { "http://\($0):\(NetworkPorts.webSharePort)" }
    }

    /// Starts the plain-HTTP share listener; a taken port surfaces through
    /// the console activity channel instead of a modal alert.
    private func ensureWebShareServerRunning() {
        if let webShareServer {
            webShareServer.setTransferServer(transferServer)
            return
        }
        let server = WebShareServer(
            service: webShareService,
            alias: Host.current().localizedName ?? "Mac"
        )
        server.setTransferServer(transferServer)
        server.onStartFailed = { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.webShareListenError = error.localizedDescription
                self.recordConsoleActivity(
                    title: "Web share failed",
                    detail: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    tone: .warning
                )
                self.updateMenu()
                self.refreshSettingsWindowIfNeeded()
            }
        }
        do {
            try server.start()
            webShareServer = server
            webShareListenError = nil
        } catch {
            // onStartFailed already reported the failure; the service stays
            // stopped so the entry can be retried.
        }
    }

    @objc func chooseWebShareFiles() {
        logUserAction("choose-web-share-files")
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        panel.prompt = AirLaneLocalization.localized("Share")
        activateAppBeforeModalPanel()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        startWebShareSend(fileURLs: panel.urls)
    }

    private func startWebShareSend(fileURLs: [URL]) {
        let contents = fileURLs.map { url -> (url: URL, contentType: String) in
            let values = try? url.resourceValues(forKeys: [.contentTypeKey])
            let contentType = url.pathExtension.lowercased() == "zip"
                ? "application/zip"
                : (values?.contentType?.preferredMIMEType ?? "application/octet-stream")
            return (url, contentType)
        }
        Task { @MainActor in
            do {
                try await webShareService.start(files: contents, options: webShareOptions())
                ensureWebShareServerRunning()
                let links = webShareLinkURLs
                recordConsoleActivity(
                    title: "Web share started",
                    detail: links.first ?? "http://127.0.0.1:\(NetworkPorts.webSharePort)",
                    symbolName: "safari",
                    tone: .good
                )
            } catch {
                recordConsoleActivity(
                    title: "Web share failed",
                    detail: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    tone: .warning
                )
            }
            webShareStateCache = await webShareService.snapshot()
            updateMenu()
        }
    }

    @objc func startWebReceive() {
        logUserAction("start-web-receive")
        Task { @MainActor in
            await webShareService.startReceive(options: webShareOptions())
            ensureWebShareServerRunning()
            recordConsoleActivity(
                title: "Web receive started",
                detail: "Browsers can upload files to this Mac",
                symbolName: "safari",
                tone: .good
            )
            webShareStateCache = await webShareService.snapshot()
            updateMenu()
        }
    }

    @objc func stopWebShare() {
        logUserAction("stop-web-share")
        Task { @MainActor in
            await webShareService.stop()
            webShareServer?.stop()
            webShareServer = nil
            webShareListenError = nil
            webShareStateCache = .inactive
            recordConsoleActivity(
                title: "Web share stopped",
                detail: "The share link no longer answers",
                symbolName: "stop.circle",
                tone: .neutral
            )
            updateMenu()
            refreshSettingsWindowIfNeeded()
        }
    }

    private func setWebShareAutoAccept(_ enabled: Bool) {
        webShareAutoAccept = enabled
        Task { await webShareService.setAutoAccept(enabled) }
    }

    private func showSetWebSharePinDialog() {
        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = webSharePin ?? ""
        let alert = NSAlert()
        alert.messageText = AirLaneLocalization.localized("Set Web Share PIN")
        alert.informativeText = AirLaneLocalization.localized("Browsers must include this PIN before they can download or upload. Leave it empty to keep the PIN gate off.")
        alert.alertStyle = .informational
        alert.accessoryView = input
        alert.addButton(withTitle: AirLaneLocalization.localized("Save"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Cancel"))
        activateAppBeforeModalPanel()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        applyWebSharePin(input.stringValue)
    }

    private func applyWebSharePin(_ rawPin: String) {
        let trimmed = rawPin.trimmingCharacters(in: .whitespacesAndNewlines)
        webSharePin = trimmed.isEmpty ? nil : trimmed
        Task { await webShareService.setPin(webSharePin) }
    }

    private func clearWebSharePin() {
        webSharePin = nil
        Task { await webShareService.setPin(nil) }
    }

    private func copyWebShareLink(_ url: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url, forType: .string)
    }

    private func acceptWebShareRequest(_ sessionId: String) {
        Task { _ = await webShareService.accept(sessionId: sessionId) }
    }

    private func declineWebShareRequest(_ sessionId: String) {
        Task { _ = await webShareService.decline(sessionId: sessionId) }
    }

    private func performManualRescan(reopenMenu: Bool, recordActivity: Bool = true) {
        guard !isDiscoveryRefreshing else { return }

        print("Manual refresh triggered - rebinding discovery and probing the current LAN")
        isDiscoveryRefreshing = true
        discoveryRefreshSummary = "Refreshing devices on the current LAN"
        discoveryRefreshCompletionWorkItem?.cancel()
        refreshSettingsWindowIfNeeded()

        if recordActivity {
            recordConsoleActivity(
                title: "Refreshing devices",
                detail: "Rebinding discovery on the current network",
                symbolName: "arrow.triangle.2.circlepath"
            )
        }

        let restarted = restartDiscoveryService(reason: "manual-refresh", triggerScan: true)
        if !restarted {
            publishPreferredDiscoveryHostsIfActive()
            probePreferredDiscoveryHosts(trigger: .manualRefresh, reason: "manual-refresh-preferred")
            // fallback 扫描按节流原因分野：isRestartingDiscovery 进行
            // 中——triggerScan 会落到即将退役的旧服务上属空转，换新后
            // 的扫描由进行中那次重启受理时点的 triggerScan 决定，跳过
            //（triggerScan=false 的在途重启触发点——workspace-wake/
            // network-path-change——各自紧跟即时 triggerScan 补发兜底，
            // 跳过不致漏扫）；cooldown（刚完成重启）——服务已就绪
            // 活跃，补发 triggerScan 即时扫描。
            if !isRestartingDiscovery {
                discoveryService.triggerScan()
            }
            probeConfiguredManualPeers(reason: "manual-refresh")
        }

        let completion = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let visibleCount = self.buildDeviceGroups().filter { group in
                    group.candidates.contains { self.isDeviceOnline($0) }
                }.count
                self.isDiscoveryRefreshing = false
                self.discoveryRefreshSummary = visibleCount == 0
                    ? "No online devices found"
                    : "Found \(visibleCount) online device\(visibleCount == 1 ? "" : "s")"
                if recordActivity {
                    self.recordConsoleActivity(
                        title: "Devices refreshed",
                        detail: self.discoveryRefreshSummary,
                        symbolName: visibleCount == 0 ? "wifi.exclamationmark" : "checkmark.circle.fill",
                        tone: visibleCount == 0 ? .neutral : .good
                    )
                }
                // 单轮构建：updateMenu 两条分支（重建/菜单打开挂起）均已
                // 刷设置窗，此处不再叠加等值快照构建；performClick 重开菜
                // 单不自建（menuWillOpen 只置打开态+发公告），updateMenu
                // 是唯一重建点，必须保留。
                self.updateMenu()
            }
        }
        discoveryRefreshCompletionWorkItem = completion
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: completion)

        guard reopenMenu else { return }
        DispatchQueue.main.async {
            self.statusItem.button?.performClick(nil)
        }
    }

    private func runDiagnosticsFromConsole() {
        // 诊断进行中忽略再次触发：防连点启动多路 Task 完成后叠加弹结果
        // 面板。
        guard !isDiagnosticsRunning else { return }
        isDiagnosticsRunning = true
        recordConsoleActivity(
            title: "Diagnostics started",
            detail: "Reading live runtime state",
            symbolName: "wave.3.right",
            tone: .neutral
        )
        Task {
            // defer 挂 Task 退出点：刷新链未来引入可抛/可取消调用时按钮态
            // 也必复位，不卡「正在诊断」；正常路径在呈现结果面板前先显
            // 式复位（面板/按钮初始即结果态），defer 退化为异常路径兜底
            // （复位后无随行刷新，由下一次任意快照刷新收敛）。
            defer { isDiagnosticsRunning = false }
            await refreshDiagnosticsState(includeLogs: true)
            recordConsoleActivity(
                title: "Diagnostics complete",
                detail: diagnosticsError ?? "Runtime state refreshed",
                symbolName: diagnosticsError == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                tone: diagnosticsError == nil ? .good : .warning
            )
            // 结果呈现走设置窗内 sheet：双入口（状态页总览胶囊+设置诊断
            // 工具区行）同链，任何 tab 下挂设置窗（窗内模态不锁全 app），
            // 呈现位经快照透传、关闭经 dismissDiagnosticsResult action
            // 回写。
            isDiagnosticsRunning = false
            isDiagnosticsResultPresented = true
            refreshSettingsWindowIfNeeded()
        }
    }

    private func setReceivePolicy(_ rawValue: String) {
        guard let policy = ReceivePolicy(rawValue: rawValue) else { return }
        runtimeConfiguration.receivePolicy = policy
        persistRuntimeConfiguration()
        refreshSettingsWindowIfNeeded()
    }

    /// 通知母开关：切换记 settings 动作（含方向）；配置镜像与持久化循
    /// 既有开关模式。母闸关闭时全部分类生效面收敛为关（子开关取值保
    /// 留，重开即恢复各自生效）。
    private func setNotificationsEnabled(_ enabled: Bool) {
        runtimeConfiguration.notificationsEnabled = enabled
        persistRuntimeConfiguration()
        logUserAction(enabled ? "notifications-enabled" : "notifications-disabled")
        refreshSettingsWindowIfNeeded()
    }

    /// 接收请求分类开关：覆盖 ask 档接收请求的系统通知通道（弹窗本
    /// 体不经此闸，与母闸关闭时的现状一致——通知关只静默系统通知）。
    private func setIncomingRequestNotificationsEnabled(_ enabled: Bool) {
        runtimeConfiguration.incomingRequestNotificationsEnabled = enabled
        persistRuntimeConfiguration()
        logUserAction(enabled ? "incoming-request-notifications-enabled" : "incoming-request-notifications-disabled")
        refreshSettingsWindowIfNeeded()
    }

    /// 传输结果分类开关：覆盖文件收发的完成与失败通知。
    private func setTransferResultNotificationsEnabled(_ enabled: Bool) {
        runtimeConfiguration.transferResultNotificationsEnabled = enabled
        persistRuntimeConfiguration()
        logUserAction(enabled ? "transfer-result-notifications-enabled" : "transfer-result-notifications-disabled")
        refreshSettingsWindowIfNeeded()
    }

    /// 剪贴板同步分类开关：覆盖设备间剪贴板文本/图片的接收与发送通
    /// 知（含图片超限预检与空剪贴板反馈）。
    private func setClipboardSyncNotificationsEnabled(_ enabled: Bool) {
        runtimeConfiguration.clipboardSyncNotificationsEnabled = enabled
        persistRuntimeConfiguration()
        logUserAction(enabled ? "clipboard-sync-notifications-enabled" : "clipboard-sync-notifications-disabled")
        refreshSettingsWindowIfNeeded()
    }

    /// Web 分享分类开关：覆盖网页上传完成通知与网页剪贴板形态通知。
    private func setWebShareNotificationsEnabled(_ enabled: Bool) {
        runtimeConfiguration.webShareNotificationsEnabled = enabled
        persistRuntimeConfiguration()
        logUserAction(enabled ? "web-share-notifications-enabled" : "web-share-notifications-disabled")
        refreshSettingsWindowIfNeeded()
    }

    private func setPinEnabled(_ enabled: Bool) {
        runtimeConfiguration.pinEnabled = enabled
        persistRuntimeConfiguration()
        refreshSettingsWindowIfNeeded()
    }

    private func applyPinCode(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = trimmed.isEmpty ? nil : trimmed
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.pinSecretStore.savePin(pin)
                self.receiverPinStatus = pin == nil ? .notSet : .stored
                self.logUserAction(pin == nil ? "receiver-pin-cleared" : "receiver-pin-set")
                self.refreshSettingsWindowIfNeeded()
            } catch {
                // 写失败：旧秘密保留（store 值未动）、秘密永不回退落盘（配
                // 置面无 PIN 值字段），console 活动承接「Settings not
                // saved」既有口径；重试即重开 Set PIN 弹窗。
                self.recordConsoleActivity(
                    title: "Settings not saved",
                    detail: "Receiver PIN could not be stored: \(error)",
                    symbolName: "exclamationmark.triangle.fill",
                    tone: .warning
                )
            }
        }
    }

    /// Secure prompt for the receiver PIN. An empty answer is allowed and
    /// effectively disables the gate (shouldAdmitIncomingPin stays open
    /// without a code), which the informative text spells out. The prefill
    /// reads the keychain secret store; an unreadable store prefills empty
    /// (the fail-open parity for the display side) while the settings inline
    /// status carries the unavailability evidence.
    private func showSetPinDialog() {
        Task { [weak self] in
            guard let self else { return }
            let prefill: String
            do {
                prefill = (try await self.pinSecretStore.loadPin()) ?? ""
            } catch {
                prefill = ""
            }
            self.presentSetPinDialog(prefill: prefill)
        }
    }

    private func presentSetPinDialog(prefill: String) {
        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = prefill
        let alert = NSAlert()
        alert.messageText = AirLaneLocalization.localized("Set Receiver PIN")
        alert.informativeText = AirLaneLocalization.localized("Senders must include this PIN when they start an upload. Leave it empty to keep the PIN gate off.")
        alert.alertStyle = .informational
        alert.accessoryView = input
        alert.addButton(withTitle: AirLaneLocalization.localized("Save"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Cancel"))
        activateAppBeforeModalPanel()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        applyPinCode(input.stringValue)
    }

    private func setHistoryLimitPerDirection(_ limit: Int) {
        guard (1...500).contains(limit) else { return }
        runtimeConfiguration.historyLimitPerDirection = limit
        persistRuntimeConfiguration()
        Task {
            do {
                try await transferHistoryStore?.setRetentionLimitPerDirection(limit)
                await reloadRuntimeHistory()
            } catch {
                diagnosticsError = error.localizedDescription
                refreshSettingsWindowIfNeeded()
            }
        }
    }

    private func setPeerTrusted(groupID: String, trusted: Bool) {
        guard let group = groupMap()[groupID] else { return }
        let fingerprints = group.candidates.map(\.id).filter { !$0.hasPrefix("manual:") }
        guard !fingerprints.isEmpty else {
            recordConsoleActivity(
                title: "Trust unavailable",
                detail: "Add the device fingerprint to this manual peer first",
                symbolName: "lock.slash",
                tone: .warning
            )
            return
        }
        var values = runtimeConfiguration.trustedPeerFingerprints
        if trusted {
            for value in fingerprints where !values.contains(where: { DiscoveryIdentity.fingerprintsMatch($0, value) }) {
                values.append(value)
            }
        } else {
            values.removeAll { existing in
                fingerprints.contains { DiscoveryIdentity.fingerprintsMatch(existing, $0) }
            }
        }
        runtimeConfiguration.trustedPeerFingerprints = values
        persistRuntimeConfiguration()
        refreshSettingsWindowIfNeeded()
    }

    private func showTrustDeviceDialog() {
        let candidates = buildDeviceGroups().filter { group in
            group.candidates.contains { device in
                !device.id.hasPrefix("manual:") && !isTrustedFingerprint(device.id)
            }
        }

        guard !candidates.isEmpty else {
            let alert = NSAlert()
            alert.messageText = AirLaneLocalization.localized("No Devices Available to Trust")
            alert.informativeText = AirLaneLocalization.localized("Discover an untrusted device on the current LAN, then try again.")
            alert.alertStyle = .informational
            alert.addButton(withTitle: AirLaneLocalization.localized("OK"))
            activateAppBeforeModalPanel()
            alert.runModal()
            return
        }

        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 330, height: 28), pullsDown: false)
        popup.addItems(withTitles: candidates.map { group in
            "\(displayTitle(for: group)) · ID \(shortFingerprint(group.primary.id))"
        })

        let alert = NSAlert()
        alert.messageText = AirLaneLocalization.localized("Trust a Device")
        alert.informativeText = AirLaneLocalization.localized("Trusted devices may send files without a prompt when receiving is limited to trusted devices. Only trust devices you control.")
        alert.alertStyle = .informational
        alert.accessoryView = popup
        alert.addButton(withTitle: AirLaneLocalization.localized("Trust Device"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Cancel"))
        activateAppBeforeModalPanel()

        guard alert.runModal() == .alertFirstButtonReturn,
              candidates.indices.contains(popup.indexOfSelectedItem) else {
            return
        }

        let group = candidates[popup.indexOfSelectedItem]
        setPeerTrusted(groupID: group.key, trusted: true)
        recordConsoleActivity(
            title: "Device trusted",
            detail: displayTitle(for: group),
            symbolName: "checkmark.shield.fill",
            tone: .good
        )
    }

    private func revokeTrustedFingerprint(_ fingerprint: String) {
        let before = runtimeConfiguration.trustedPeerFingerprints.count
        runtimeConfiguration.trustedPeerFingerprints.removeAll {
            DiscoveryIdentity.fingerprintsMatch($0, fingerprint)
        }
        guard runtimeConfiguration.trustedPeerFingerprints.count != before else { return }
        persistRuntimeConfiguration()
        refreshSettingsWindowIfNeeded()
        recordConsoleActivity(
            title: "Device trust revoked",
            detail: "ID \(shortFingerprint(fingerprint))",
            symbolName: "shield.slash",
            tone: .neutral
        )
    }

    /// 清除单台对端设备的 PIN 记忆（Remembered PINs 分区行内 Clear）：
    /// 直接删键（孤儿条目同样可清——对端已消失不影响删除）；对端再次
    /// 开 PIN 时回到弹窗流程。日志与活动只带指纹短缀，永不携带 PIN
    /// 值。
    private func clearRememberedPin(fingerprint: String) {
        let normalized = PeerPinIdentity.normalizedFingerprint(fingerprint)
        guard !normalized.isEmpty else { return }
        Task { @MainActor in
            do {
                try await peerPinStore.deletePin(fingerprint: fingerprint)
            } catch {
                logTransfer("⚠️ Could not clear the remembered PIN [\(normalized.prefix(8))]: \(error)")
            }
            await refreshRememberedPinSummaries()
            recordConsoleActivity(
                title: "Remembered PIN cleared",
                detail: "ID \(String(normalized.prefix(8)))",
                symbolName: "key.horizontal",
                tone: .neutral
            )
        }
    }

    /// 刷新对端 PIN 记忆列表与存储可用性（设置窗获焦、清除与记忆落地
    /// 后调用）：读取失败置不可用态（分区显示状态行禁列清单）。快照只
    /// 携带指纹与别名与状态，值永不入快照。
    private func refreshRememberedPinSummaries() async {
        do {
            let fingerprints = try await peerPinStore.listPinnedFingerprints()
            let summaries = makeRememberedPinSummaries(fingerprints: fingerprints)
            isPeerPinStorageAvailable = true
            if summaries != rememberedPinSummaries {
                rememberedPinSummaries = summaries
            }
        } catch {
            isPeerPinStorageAvailable = false
        }
        refreshSettingsWindowIfNeeded()
    }

    /// 指纹列表 → Remembered PINs 分区行摘要：别名按当前已知设备指纹
    /// 匹配（与信任指纹同一归一化匹配形态），无匹配的孤儿条目标注
    /// offline（dim 显示，不做自动清理）。指纹短缀取前 8 位。
    private func makeRememberedPinSummaries(fingerprints: [String]) -> [AirLaneRememberedPinSummary] {
        let groups = buildDeviceGroups()
        return fingerprints.map { fingerprint in
            let matchedDevice = groups
                .flatMap(\.candidates)
                .first { DiscoveryIdentity.fingerprintsMatch($0.id, fingerprint) }
            return AirLaneRememberedPinSummary(
                id: fingerprint,
                title: matchedDevice?.alias ?? "Unknown device",
                fingerprintSuffix: String(fingerprint.prefix(8)),
                isOfflinePeer: matchedDevice == nil
            )
        }
        .sorted {
            if $0.isOfflinePeer != $1.isOfflinePeer {
                return !$0.isOfflinePeer && $1.isOfflinePeer
            }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// 层二 loopback 自证：对端 PIN 记忆装载链的
    /// 真 Keychain 实证——生产 service 写入测试指纹条目后走
    /// refreshRememberedPinSummaries 装载，断言三层（缓存字段装载、
    /// makeSettingsSnapshot 快照携带、存储可用标志），断言后删除测试
    /// 条目并恢复缓存（异常路径同样清理不留孤儿条目）。selftest 进程
    /// 无 GUI 生命周期，由 runLoopback 构造独立 AppDelegate 实例驱动
    /// 同一装载函数与快照装配——与生产实例共享同一 Keychain 持久层与
    /// 同一 peerPinStore 构造形态。
    func runRememberedPinSnapshotSelfTest() async throws {
        let probeFingerprint = PeerPinIdentity.normalizedFingerprint(
            "pin-snapshot-selftest-\(UUID().uuidString.prefix(8))"
        )
        try await peerPinStore.savePin(fingerprint: probeFingerprint, pin: "2468")
        do {
            await refreshRememberedPinSummaries()
            guard isPeerPinStorageAvailable else {
                throw SelfTestRunner.selfTestError(
                    148,
                    "the keychain probe must report peer pin storage as available"
                )
            }
            guard rememberedPinSummaries.contains(where: { $0.id == probeFingerprint }) else {
                throw SelfTestRunner.selfTestError(
                    149,
                    "a keychain-written probe fingerprint must reach the remembered pin summaries after the refresh"
                )
            }
            let snapshot = makeSettingsSnapshot()
            guard snapshot.isPeerPinStorageAvailable,
                  snapshot.rememberedPins.contains(where: { $0.id == probeFingerprint }) else {
                throw SelfTestRunner.selfTestError(
                    150,
                    "the settings snapshot must carry the remembered pin list and the storage availability flag"
                )
            }
        } catch {
            try? await peerPinStore.deletePin(fingerprint: probeFingerprint)
            await refreshRememberedPinSummaries()
            throw error
        }
        try await peerPinStore.deletePin(fingerprint: probeFingerprint)
        await refreshRememberedPinSummaries()
    }

    /// 层二 loopback 自证：删除手动设备联动清除信任指纹——
    /// removeManualPeer 后信任列表不再含该指纹（受信任设备区孤儿信任
    /// 行根除）、他设备信任不被牵连（信任独立于设备表存在＝附近设备
    /// 离线不清信任的等价钉住，真清理路径 cleanupOfflineDevices 无任
    /// 何信任写点为代码核对结论）、PIN 记忆保留且转孤儿形态（对端消
    /// 失后 dim+offline 由用户自行 Clear，设计语义）。selftest 进程无
    /// GUI 生命周期，由 runLoopback 构造的独立 AppDelegate 实例驱动同
    /// 一 removeManualPeer 生产路径；production runtime-config.json 先
    /// 备份后恢复（持久任务落盘完成后再恢复，避免恢复被迟到写入覆
    /// 盖；备份读失败在变异前中止测试），与 Keychain 探针同范式不留
    /// 副作用。探针指纹用小写十六进制形态：与信任指纹存储归一化（hex
    /// 过滤小写）及 PIN 记忆 Keychain account 归一化（小写）双方自
    /// 洽，精确等值断言不受大小写归一化差异干扰。
    func runManualPeerTrustRemovalSelfTest() async throws {
        let probeFingerprint = UUID().uuidString
            .replacingOccurrences(of: "-", with: "")
            .prefix(16)
            .lowercased()
        let bystanderFingerprint = UUID().uuidString
            .replacingOccurrences(of: "-", with: "")
            .prefix(16)
            .lowercased()
        let configurationURL = RuntimeConfigurationStore.defaultFileURL()
        let configurationExisted = FileManager.default.fileExists(atPath: configurationURL.path)
        let originalConfigurationData: Data? = configurationExisted
            ? try Data(contentsOf: configurationURL)
            : nil

        let probePeer = ManualPeer(
            id: probeFingerprint,
            alias: "Manual Trust Probe",
            address: "127.0.0.1",
            port: 1,
            fingerprint: probeFingerprint
        )
        runtimeConfiguration.manualPeers = [probePeer]
        runtimeConfiguration.trustedPeerFingerprints = [probeFingerprint, bystanderFingerprint]
        devices[probeFingerprint] = manualDevice(for: probePeer)
        try await peerPinStore.savePin(fingerprint: probeFingerprint, pin: "2468")

        var failure: Error?
        do {
            removeManualPeer(id: probeFingerprint)
            await runtimeConfigurationSaveTask?.value
            guard runtimeConfiguration.manualPeers.allSatisfy({ $0.id != probeFingerprint }) else {
                throw SelfTestRunner.selfTestError(152, "the manual peer entry must be removed")
            }
            guard !runtimeConfiguration.trustedPeerFingerprints.contains(where: {
                DiscoveryIdentity.fingerprintsMatch($0, probeFingerprint)
            }) else {
                throw SelfTestRunner.selfTestError(153, "removing a manual peer must also drop its trusted fingerprint")
            }
            guard runtimeConfiguration.trustedPeerFingerprints.count == 1,
                  DiscoveryIdentity.fingerprintsMatch(runtimeConfiguration.trustedPeerFingerprints[0], bystanderFingerprint) else {
                throw SelfTestRunner.selfTestError(154, "removing a manual peer must keep other trusted fingerprints")
            }
            guard devices[probeFingerprint] == nil else {
                throw SelfTestRunner.selfTestError(155, "the manual device row must be gone after removal")
            }
            let snapshot = makeSettingsSnapshot()
            guard !snapshot.trustedPeers.contains(where: {
                DiscoveryIdentity.fingerprintsMatch($0.id, probeFingerprint)
            }), snapshot.trustedPeers.contains(where: {
                DiscoveryIdentity.fingerprintsMatch($0.id, bystanderFingerprint) && !$0.isOnline
            }) else {
                throw SelfTestRunner.selfTestError(156, "the trusted devices region must drop the removed peer and keep the offline bystander row")
            }
            let pinnedFingerprints = try await peerPinStore.listPinnedFingerprints()
            guard pinnedFingerprints.contains(probeFingerprint) else {
                throw SelfTestRunner.selfTestError(157, "removing a manual peer must keep its remembered PIN entry")
            }
            await refreshRememberedPinSummaries()
            guard rememberedPinSummaries.contains(where: {
                $0.id == probeFingerprint && $0.isOfflinePeer
            }) else {
                throw SelfTestRunner.selfTestError(158, "the remembered PIN entry must survive as an offline orphan row")
            }
        } catch {
            failure = error
        }

        // 清理与恢复（成功/失败两路径同走）：Keychain 探针删除并刷新
        // 记忆缓存（不留孤儿条目）；持久任务落盘完成后恢复 production
        // 配置文件快照（0600 权限对齐 store 保存形态，恢复写失败显式
        // 抛错不静默吞），最后重抛断言失败。
        try? await peerPinStore.deletePin(fingerprint: probeFingerprint)
        await refreshRememberedPinSummaries()
        await runtimeConfigurationSaveTask?.value
        if let originalConfigurationData {
            try originalConfigurationData.write(to: configurationURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configurationURL.path)
        } else {
            try? FileManager.default.removeItem(at: configurationURL)
        }
        if let failure {
            throw failure
        }
    }

    private func removeManualPeer(id: String) {
        guard let peer = runtimeConfiguration.manualPeers.first(where: { $0.id == id }) else { return }
        let device = manualDevice(for: peer)
        runtimeConfiguration.manualPeers.removeAll { $0.id == id }
        // 删除手动设备=该设备显式移除：其信任指纹联动清除（与
        // setPeerTrusted/revokeTrustedFingerprint 同一归一化匹配形
        // 态），受信任设备区不再残留孤儿信任行。联动范围刻意收窄：
        // PIN 记忆不清——对端删除后其记忆转孤儿条目（dim+offline、
        // 用户自行 Clear）是设计语义；附近发现设备的信任不涉——自然
        // 离线不清信任（信任跨离线持久）；无指纹占位形态（manual:
        // 前缀）与信任指纹（十六进制）永不相等，removeAll 天然无操作。
        let trustedCountBefore = runtimeConfiguration.trustedPeerFingerprints.count
        runtimeConfiguration.trustedPeerFingerprints.removeAll {
            DiscoveryIdentity.fingerprintsMatch($0, device.id)
        }
        let didRevokeTrustedFingerprint = runtimeConfiguration.trustedPeerFingerprints.count != trustedCountBefore
        persistRuntimeConfiguration()
        devices.removeValue(forKey: device.id)
        materializeManualPeers()
        refreshSettingsWindowIfNeeded()
        if didRevokeTrustedFingerprint {
            recordConsoleActivity(
                title: "Device trust revoked",
                detail: "ID \(shortFingerprint(device.id))",
                symbolName: "shield.slash",
                tone: .neutral
            )
        }
    }

    private enum DestinationKind {
        case downloads
        case media
    }

    private func selectDestination(kind: DestinationKind) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = AirLaneLocalization.localized("Choose")
        panel.message = AirLaneLocalization.localized(
            kind == .downloads
                ? "Choose where received files are saved."
                : "Choose where received images and videos are saved."
        )
        panel.directoryURL = kind == .downloads ? configuredDownloadDirectory : configuredMediaDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }

        switch kind {
        case .downloads:
            runtimeConfiguration.downloadDestination = url.path
        case .media:
            runtimeConfiguration.mediaDestination = url.path
        }
        persistRuntimeConfiguration()
        Task { await updateTransferSaveDirectories() }
        refreshSettingsWindowIfNeeded()
    }

    private func runtimeRecord(id: String) -> TransferRecord? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        return runtimeTransfersByID[uuid] ?? runtimeHistory.first(where: { $0.id == uuid })
    }

    private func cancelTransfer(id: String) {
        guard let record = runtimeRecord(id: id), !record.status.isTerminal else { return }
        Task {
            if record.direction == .outgoing {
                // 排队取消文案判据＝取消分档返回值（`isQueuedCancellation`，
                // 即 `queue.cancel` 的 `removedFromQueue` 分档）：判据单源
                // 于队列实际分档，取消发起时快照与队列出队之间的窄竞态不
                // 再错发文案；活动/通知用 `Transfer cancelled while queued`
                // 键。非 removedFromQueue 分档（forwardedCancel/unknown）零
                // 本地文案发布、依赖既有取消回调链（onCancelled 回调/失败
                // 汇总呈现）收尾——与取消回调链行为等价。
                let outcome = await fileSender.cancelTransfer(record.id)
                if outcome.isQueuedCancellation {
                    recordConsoleActivity(
                        title: "Transfer cancelled while queued",
                        detail: "\(record.peer.alias) · \(record.files.first?.name ?? "")",
                        symbolName: "xmark.circle",
                        tone: .neutral
                    )
                    // 分类门控（传输结果类，来源：传输卡排队取消的失败态
                    // 终报）。
                    if runtimeConfiguration.isNotificationEnabled(.transferResult) {
                        notificationService.postTransferFailed(
                            title: AirLaneLocalization.localized("Transfer cancelled while queued"),
                            body: record.peer.alias
                        )
                    }
                }
            } else {
                _ = await transferServer.cancelTransfer(id: record.id)
            }
        }
    }

    private func retryTransfer(id: String) {
        guard let record = runtimeRecord(id: id), record.isRetryable else { return }
        let targetID = record.retrySpec?.targetID ?? record.peer.id
        guard let device = devices[targetID] ?? devices.values.first(where: {
            DiscoveryIdentity.fingerprintsMatch($0.id, targetID)
        }) else {
            recordConsoleActivity(
                title: "Retry unavailable",
                detail: "The original target is offline",
                symbolName: "arrow.clockwise.circle",
                tone: .warning
            )
            return
        }
        Task {
            do {
                _ = try await fileSender.retry(record, to: device)
                rememberSuccessfulDevice(device)
            } catch {
                recordConsoleActivity(
                    title: "Retry failed",
                    detail: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    tone: .warning
                )
            }
        }
    }

    private func deleteHistory(id: String) {
        guard let uuid = UUID(uuidString: id), let transferHistoryStore else { return }
        Task {
            try? await transferHistoryStore.delete(id: uuid)
            try? await transferArtifactStore.remove(ids: [uuid])
            runtimeTransfersByID.removeValue(forKey: uuid)
            await reloadRuntimeHistory()
        }
    }

    private func clearHistory(direction rawValue: String) {
        guard let direction = TransferDirection(rawValue: rawValue), let transferHistoryStore else { return }
        let artifactIDs = Set(runtimeHistory.filter { $0.direction == direction }.map(\.id))
        Task {
            try? await transferHistoryStore.clear(direction: direction)
            try? await transferArtifactStore.remove(ids: artifactIDs)
            runtimeTransfersByID = runtimeTransfersByID.filter { !$0.value.status.isTerminal || $0.value.direction != direction }
            await reloadRuntimeHistory()
        }
    }

    private func transferURLs(for record: TransferRecord) -> [URL] {
        var urls: [URL] = record.files.compactMap { file -> URL? in
            let preferredPaths = record.direction == .incoming
                ? [file.savedPath, file.previewPath, file.sourcePath]
                : [file.sourcePath, file.savedPath, file.previewPath]
            guard let path = preferredPaths.compactMap({ $0 }).first(where: {
                FileManager.default.fileExists(atPath: $0)
            }) else { return nil }
            return URL(fileURLWithPath: path)
        }
        for path in record.retrySpec?.sourcePaths ?? [] where FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            if !urls.contains(where: { $0.standardizedFileURL == url }) {
                urls.append(url)
            }
        }
        return urls
    }

    private func previewTransfer(
        id: String,
        orderedIDs: [String],
        sourceAnchors: [String: AirLaneQuickLookAnchor]
    ) {
        let ids = orderedIDs.contains(id) ? orderedIDs : [id] + orderedIDs
        let groups = ids.compactMap { recordID -> AirLaneQuickLookGroup? in
            guard let record = runtimeRecord(id: recordID) else { return nil }
            let urls = transferURLs(for: record)
            let fileName = record.files.first?.name ?? "Transfer"
            let previewText = record.previewText?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasTextPreview = previewText?.isEmpty == false
            return AirLaneQuickLookGroup(
                id: recordID,
                urls: urls,
                fallbackText: hasTextPreview
                    ? previewText
                    : (urls.isEmpty ? unavailablePreviewText(fileName: fileName) : nil),
                fallbackFileName: hasTextPreview
                    ? fileName
                    : "\(fileName) - unavailable.txt",
                sourceAnchor: sourceAnchors[recordID]
            )
        }
        guard groups.contains(where: { $0.id == id }) else {
            NSSound.beep()
            return
        }
        quickLookController.show(groups: groups, selectedID: id) { [weak self] selectedID in
            self?.settingsWindowController?.store.selectTransferFromQuickLook(selectedID)
        }
    }

    private func unavailablePreviewText(fileName: String) -> String {
        """
        \(fileName)

        The original file is no longer available on this Mac. This transfer was recorded before AirLane retained temporary preview artifacts.
        """
    }

    private func revealTransfer(id: String) {
        guard let record = runtimeRecord(id: id) else { return }
        let urls = transferURLs(for: record)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    private func shareTransfer(id: String) {
        guard let record = runtimeRecord(id: id),
              !transferURLs(for: record).isEmpty,
              let view = settingsWindowController?.window?.contentView else { return }
        let picker = NSSharingServicePicker(items: transferURLs(for: record))
        sharingServicePicker = picker
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    private func exportLogs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "AirLane-Diagnostics-\(ISO8601DateFormatter().string(from: Date()).prefix(10)).log"
        panel.prompt = AirLaneLocalization.localized("Export")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await FileLogger.export(to: url)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                diagnosticsError = error.localizedDescription
                refreshSettingsWindowIfNeeded()
            }
        }
    }

    private func clearLogs() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AirLaneLocalization.localized("Clear AirLane logs?")
        alert.informativeText = AirLaneLocalization.localized("This removes the local diagnostic log history.")
        alert.addButton(withTitle: AirLaneLocalization.localized("Clear Logs"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            try? await FileLogger.clear()
            runtimeLogTail = []
            refreshSettingsWindowIfNeeded()
        }
    }

    private func restartRuntimeFromConsole() {
        Task {
            await restartNetworkingStack(clearTransientDevices: false)
            await refreshDiagnosticsState(includeLogs: true)
        }
    }

    @objc func scanForDevices(_ sender: NSMenuItem) {
        logUserAction("scan-for-devices")
        performManualRescan(reopenMenu: true)
    }
    
    @objc func resetIdentity(_ sender: AnyObject?) {
        logTransfer("🧨 Starting Identity Reset...")
        
        Task { @MainActor in
            // 1. Stop services
            // Silent operation - no UI feedback
            
            await transferServer.stop()
            discoveryService.stop()
            
            // 2. Regenerate Certificate
            do {
                try await CertificateManager.shared.forceRegenerate()
                let newFingerprint = try await CertificateManager.shared.getFingerprint()
                self.fingerprint = newFingerprint
                logTransfer("✅ New Identity Fingerprint: \(newFingerprint)")
                await self.restartNetworkingStack(clearTransientDevices: true)
                
                logTransfer("✨ Identity Reset Complete. Services restarted.")
                
                // Silent completion
                DispatchQueue.main.async {
                    self.updateMenu()
                }
                
            } catch {
                logTransfer("❌ Reset Identity Failed: \(error)")
            }
        }
    }

    @objc func addDeviceByIP() {
        let alert = NSAlert()
        alert.messageText = AirLaneLocalization.localized("Add Manual Device")
        alert.informativeText = AirLaneLocalization.localized("AirLane will remember this endpoint and probe it directly. Add its fingerprint to use verified HTTPS.")
        alert.addButton(withTitle: AirLaneLocalization.localized("Add"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Cancel"))

        let aliasField = NSTextField(string: "")
        aliasField.placeholderString = AirLaneLocalization.localized("Living Room Phone")
        let addressField = NSTextField(string: "")
        addressField.placeholderString = "192.168.1.100"
        let portField = NSTextField(string: String(NetworkPorts.transferPort))
        let fingerprintField = NSTextField(string: "")
        fingerprintField.placeholderString = AirLaneLocalization.localized("Optional SHA-256 fingerprint")
        for field in [aliasField, addressField, portField, fingerprintField] {
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: AirLaneLocalization.localized("Name")), aliasField],
            [NSTextField(labelWithString: AirLaneLocalization.localized("Address")), addressField],
            [NSTextField(labelWithString: AirLaneLocalization.localized("Port")), portField],
            [NSTextField(labelWithString: AirLaneLocalization.localized("Fingerprint")), fingerprintField],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        // NSAlert 不会为 frame 为 zero 的 accessoryView 按 fittingSize 落框，
        // 纯约束驱动的 NSGridView 会整体保持 zero 高度，字段被弹窗布局折叠
        // 不可见。字段宽约束先参与 fittingSize 测量，再以该尺寸落显式
        // frame，accessoryView 才以确定尺寸进入弹窗布局。
        let gridSize = grid.fittingSize
        grid.frame = NSRect(x: 0, y: 0, width: gridSize.width, height: gridSize.height)
        alert.accessoryView = grid

        activateAppBeforeModalPanel()
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }
        let address = addressField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let alias = aliasField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let fingerprint = fingerprintField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, let port = Int(portField.stringValue), (1...65_535).contains(port) else {
            recordConsoleActivity(
                title: "Manual device not added",
                detail: "Enter a valid address and port",
                symbolName: "exclamationmark.triangle.fill",
                tone: .warning
            )
            return
        }
        recordConsoleActivity(
            title: "Connecting to manual device",
            detail: "\(address):\(port)",
            symbolName: "point.3.connected.trianglepath.dotted"
        )
        Task {
            do {
                let device = try await discoveryService.resolveManualPeer(
                    alias: alias,
                    address: address,
                    port: port,
                    expectedFingerprint: fingerprint.isEmpty ? nil : fingerprint
                )
                let peer = ManualPeer(
                    id: device.id,
                    alias: device.alias,
                    address: device.ip,
                    port: device.port,
                    fingerprint: device.id
                )
                runtimeConfiguration.manualPeers.removeAll {
                    DiscoveryIdentity.fingerprintsMatch($0.id, peer.id)
                        || ($0.address.caseInsensitiveCompare(peer.address) == .orderedSame && $0.port == peer.port)
                }
                runtimeConfiguration.manualPeers.append(peer)
                persistRuntimeConfiguration()
                devices[device.id] = device
                selectedDeviceGroupKey = deviceGroupKey(for: device)
                preferredDeviceIdsByGroup[selectedDeviceGroupKey] = device.id
                discoveryService.updatePreferredProbeHosts(prioritizedDiscoveryHosts())
                recordConsoleActivity(
                    title: "Manual device added",
                    detail: "\(device.alias) · \(device.ip):\(device.port)",
                    symbolName: "checkmark.circle.fill",
                    tone: .good
                )
                updateMenu()
                refreshSettingsWindowIfNeeded()
            } catch {
                recordConsoleActivity(
                    title: "Manual device not added",
                    detail: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    tone: .warning
                )
                let failure = NSAlert()
                failure.alertStyle = .warning
                failure.messageText = AirLaneLocalization.localized("Device Could Not Be Added")
                failure.informativeText = error.localizedDescription
                failure.addButton(withTitle: AirLaneLocalization.localized("OK"))
                failure.runModal()
            }
        }
    }

    private func openAndroidRepository() {
        guard let url = URL(string: androidCompanionRepository) else { return }
        NSWorkspace.shared.open(url)
    }

    private func showAndroidIntegrationAlert(featureName: String, description: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = AirLaneLocalization.currentLanguage == .simplifiedChinese
            ? "\(AirLaneLocalization.localized(featureName)) 需要 AirSend 移动客户端"
            : "\(featureName) Requires the AirSend Mobile Client"
        alert.informativeText = AirLaneLocalization.currentLanguage == .simplifiedChinese ? """
        \(AirLaneLocalization.localized(description))

        官方 LocalSend 应用可以手动接收剪贴板内容，但静默后台同步受 AirSend 移动客户端支持。

        此设置需要 Root 级集成（Magisk + LSPosed），适用于有移动客户端修改经验的用户。

        仓库：\(androidCompanionRepository)
        """ : """
        \(description)

        The official LocalSend app can receive clipboard content manually, but silent background sync is supported by the AirSend mobile client.

        This setup requires root-level integration (Magisk + LSPosed) and is intended for users experienced with mobile client modding.

        Repository: \(androidCompanionRepository)
        """
        alert.addButton(withTitle: AirLaneLocalization.localized("Open Repository"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Continue"))

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            openAndroidRepository()
        }
    }

    /// 伴生客户端说明仅对移动目标有意义：桌面端 AirLane 原生支持静默后台接收。
    private func currentSelectionIncludesMobileTarget() -> Bool {
        targetGroupsForCurrentSelection().contains { group in
            group.candidates.contains { device in
                let type = (device.deviceType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return type == DeviceType.mobile.rawValue || type == DeviceType.tablet.rawValue
            }
        }
    }

    private func setUnifiedClipboardSyncEnabled(_ enabled: Bool, showInfoIfEnabling: Bool) {
        let changed = isAutoClipboardSyncEnabled != enabled || isAutoScreenshotSyncEnabled != enabled
        guard changed else { return }

        UserDefaults.standard.set(enabled, forKey: "auto_clipboard_sync_enabled")
        UserDefaults.standard.set(enabled, forKey: autoScreenshotSyncStorage)
        if hasBootstrappedRuntimePersistence {
            runtimeConfiguration.clipboardSyncEnabled = enabled
            runtimeConfiguration.clipboardImageSyncEnabled = enabled
            persistRuntimeConfiguration()
        }
        updateMenu()
        updateAutomationServices()

        guard enabled, showInfoIfEnabling, currentSelectionIncludesMobileTarget() else {
            return
        }

        showAndroidIntegrationAlert(
            featureName: "Clipboard Sync",
            description: "New text and images copied on your Mac will be pushed to the selected mobile client."
        )
    }

    private func setScreenshotFileSyncEnabled(_ enabled: Bool) {
        guard runtimeConfiguration.screenshotSyncEnabled != enabled else { return }
        runtimeConfiguration.screenshotSyncEnabled = enabled
        persistRuntimeConfiguration()
        updateAutomationServices()
        recordConsoleActivity(
            title: enabled ? "Screenshot sync enabled" : "Screenshot sync disabled",
            detail: enabled ? "Watching \(ScreenshotWatcher.defaultCaptureDirectory().path)" : "Screenshot folder watcher stopped",
            symbolName: "camera.viewfinder",
            tone: .neutral
        )
    }

    /// 操作日志开关变更：开启动作落盘；关闭动作走已生效的关闭门控
    /// 自然静默（关闭即不留痕，尊重用户关闭意图），网络日志不受影响。
    /// 配置镜像随真相源同步并落盘（循 isAutoClipboardSyncEnabled 先例，
    /// bootstrap 前只写 UserDefaults，运行期镜像+persist）。
    private func setOperationLogEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: operationLogStorage)
        if hasBootstrappedRuntimePersistence {
            runtimeConfiguration.operationLogEnabled = enabled
            persistRuntimeConfiguration()
        }
        if enabled {
            logUserAction("operation-log-enabled")
        }
        refreshSettingsWindowIfNeeded()
    }

    private func setLaunchAtLoginEnabled(_ enabled: Bool) {
        guard #available(macOS 13.0, *) else { return }
        let service = SMAppService()
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                    logTransfer("🚀 Launch at Login enabled.")
                }
            } else if service.status == .enabled {
                try service.unregister()
                logTransfer("🚀 Launch at Login disabled.")
            }
            runtimeConfiguration.launchAtLoginEnabled = enabled
            persistRuntimeConfiguration()
            updateMenu()
            // 变更点失效：用户意图先入缓存即时呈现，真实注册态后台回填
            // 核实（回填完成后刷设置窗）。
            launchAtLoginEnabledCache = enabled
            refreshLaunchAtLoginStatusCache()
        } catch {
            logTransfer("❌ Failed to toggle Launch at Login: \(error)")
            refreshLaunchAtLoginStatusCache()
        }
    }

    /// 特效开关切换：用户值落 UserDefaults 即时生效（装饰 blur 经环境
    /// 重渲摘除、入场判式早退、窗级 blur 经控制器订阅复位）；已挂树的
    /// settled 入场滤镜由兜底全量剔除立即清残留（不等待 settle 通知）。
    private func setVisualEffectsEnabled(_ enabled: Bool) {
        AirLaneVisualEffectsPreference.setUserValue(enabled)
        logUserAction("set-visual-effects")
        settingsWindowController?.sweepSettledEntranceBlurFilters()
        refreshSettingsWindowIfNeeded()
    }

    /// 恢复智能默认：清用户值回落架构默认（arm64 开 / x86_64 关）。
    private func resetVisualEffectsToSmartDefault() {
        AirLaneVisualEffectsPreference.resetToSmartDefault()
        logUserAction("reset-visual-effects")
        settingsWindowController?.sweepSettledEntranceBlurFilters()
        refreshSettingsWindowIfNeeded()
    }

    /// 静默启动开关切换：用户值落 UserDefaults 即时生效（启动序列只在
    /// 冷启动读一次，运行期切换只改后续启动行为）。
    private func setSilentLaunchEnabled(_ enabled: Bool) {
        AirLaneSilentLaunchPreference.setUserValue(enabled)
        logUserAction("set-silent-launch")
        refreshSettingsWindowIfNeeded()
    }

    /// 传输监听健康变化的端口可见化消费：实际监听端口回写发现宣告
    /// （announce/register 的 port 字段，对端直连值）；非首选端口在听
    /// 记一笔控制台活动（静默降级可查）；failed 终态（构造异常/运行期
    /// 失败/全候选耗尽统称）停止失效宣告并升级三呈现位 banner（幂等，
    /// banner 已在位不重复记活动）；从终态恢复清 banner。
    private func handleTransferServerHealthChange(_ health: TransferServerHealthSnapshot) {
        let announcedPort = TransferListenPortFallback.announcedPort(
            effectiveListenPort: health.effectivePort
        )

        if health.isListening {
            if announcedPort != lastAnnouncedTransferPort {
                discoveryService.setAnnouncedPort(announcedPort)
                lastAnnouncedTransferPort = announcedPort

                if let effectivePort = health.effectivePort,
                   effectivePort != NetworkPorts.transferPort {
                    recordConsoleActivity(
                        title: "Receiver port fallback",
                        detail: "Listening on \(effectivePort) instead of \(NetworkPorts.transferPort)",
                        symbolName: "arrow.triangle.2.circlepath",
                        tone: .neutral
                    )
                }
            }
            if transferListenFailureKind != nil {
                transferListenFailureKind = nil
            }
            return
        }

        if health.listenerState.hasPrefix("failed") {
            // 停发失效宣告无条件执行（幂等）：不依赖 lastAnnouncedTransferPort
            // 的中间快照——plain 首候选即败等边缘下未回写过也不得宣告
            // 失效端口。
            discoveryService.setAnnouncedPort(nil)
            lastAnnouncedTransferPort = nil
            if transferListenFailureKind == nil {
                presentTransferListenFailureBanner(health)
            }
        }
    }

    /// 传输监听终态 banner（webShareListenError 三呈现位同范式——控制
    /// 台活动 + 菜单行 + 设置页警告行，不加系统通知：端口失败是持续
    /// 本机状态而非结果事件，菜单栏图标是用户下次交互的第一触点）。
    /// 失败分类按 listenerState 对全耗尽常量判定（单源
    /// HTTPTransferServer.allListenPortsUnavailableState），两类处置
    /// 指引不同。
    private func presentTransferListenFailureBanner(_ health: TransferServerHealthSnapshot) {
        transferListenFailureKind = health.listenerState == HTTPTransferServer.allListenPortsUnavailableState
            ? .portsBusy
            : .receiverFailed
        recordConsoleActivity(
            title: "Receiver failed to start",
            detail: health.listenerState,
            symbolName: "exclamationmark.triangle.fill",
            tone: .warning
        )
        logTransfer("🚨 [App] Transfer listener terminal failure: \(health.listenerState)")
    }

    private func setCompatibilityModeEnabled(_ enabled: Bool) {
        let targetProtocol: ProtocolType = enabled ? .http : .https
        guard preferredLocalProtocol != targetProtocol else { return }

        preferredLocalProtocol = targetProtocol
        logTransfer(
            enabled
                ? "🌐 Compatibility mode toggled on. Future inbound LAN transfers will prefer plain HTTP."
                : "🔐 Compatibility mode toggled off. Future inbound LAN transfers will prefer HTTPS."
        )
        recordConsoleActivity(
            title: enabled ? "Compatibility mode enabled" : "HTTPS mode enabled",
            detail: enabled ? "Local receiver prefers HTTP compatibility" : "Local receiver prefers HTTPS",
            symbolName: "network",
            tone: .neutral
        )

        Task { @MainActor in
            await restartNetworkingStack()
        }
    }

    @objc func openSettingsWindow(_ sender: AnyObject?) {
        logUserAction("open-settings-window")
        DispatchQueue.main.async {
            let controller = self.ensureSettingsWindowController()
            controller.showSettingsWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let controller = ensureSettingsWindowController()
        controller.showSettingsWindow()
        return false
    }
    
    /// 菜单设备行点击语义：点击＝切换该组键进/出多选集合（多选互不排
    /// 斥），不触发单选连接验证流——connecting 转圈呈现保留在行状态模
    /// 型 `StatusMenuDeviceRowState.connecting`，本路径不触发它；「选为
    /// 发送目标」的可达性确认由发送时失败隔离兜底承担。冲突组子行点击
    /// 把该候选记为组内首选（preferred 语义）；无法解码出行归属的键仅
    /// 记日志不动集合（多选语义不回退广播）。
    func toggleDeviceGroupSelection(actionKey: String) {
        let decoded = decodeSelectionActionKey(actionKey)
        let groupKey: String?
        var preferredCandidateID: String?
        if let directGroupKey = decoded.groupKey {
            groupKey = directGroupKey
        } else if let deviceId = decoded.deviceId, let device = devices[deviceId] {
            groupKey = deviceGroupKey(for: device)
            preferredCandidateID = deviceId
        } else if let legacyDevice = devices[actionKey] {
            groupKey = deviceGroupKey(for: legacyDevice)
            preferredCandidateID = legacyDevice.id
        } else {
            groupKey = nil
        }
        guard let groupKey else {
            logTransfer("⚠️ Selection toggle ignored: action key [\(actionKey)] does not resolve to a device group.")
            return
        }
        if let preferredCandidateID {
            preferredDeviceIdsByGroup[groupKey] = preferredCandidateID
        }
        if selectedDeviceGroupKeys.contains(groupKey) {
            selectedDeviceGroupKeys.remove(groupKey)
        } else {
            selectedDeviceGroupKeys.insert(groupKey)
        }
    }

    /// 广播行＝「全部设备」快捷全选：勾选 → 集合置
    /// `["broadcast"]`（全选意图，其他成员清除）；取消勾选 → 集合为空
    /// （空集＝无发送目标，发送动作按空目标口径提示）。
    func toggleBroadcastSelection() {
        if selectedDeviceGroupKeys.contains(broadcastSelectionKey) {
            selectedDeviceGroupKeys = []
        } else {
            selectedDeviceGroupKeys = [broadcastSelectionKey]
        }
    }

    func toggleFavoriteDeviceGroup(_ groupKey: String) {
        if isFavoriteGroup(groupKey) {
            runtimeConfiguration.favoriteDevices.removeAll { $0 == groupKey }
        } else {
            runtimeConfiguration.favoriteDevices.append(groupKey)
        }
        persistRuntimeConfiguration()
        updateMenu()
        // 菜单打开期间（鼠标星标原位翻转路径）子菜单「收藏/取消收藏」
        // 项题随新收藏态原位对齐；行内星标图形由视图 reflectFavoriteState
        // 行内路径翻转。
        refreshOpenMenuRowStates()
    }

    func forgetDevice(id: String) {
        let decoded = decodeSelectionActionKey(id)
        let groupKey: String
        if let directGroupKey = decoded.groupKey {
            groupKey = directGroupKey
        } else if let deviceId = decoded.deviceId, let device = devices[deviceId] {
            groupKey = deviceGroupKey(for: device)
        } else if let legacyDevice = devices[id] {
            groupKey = deviceGroupKey(for: legacyDevice)
        } else {
            groupKey = id
        }
        
        // 1. Remove from history and favorites ONLY
        // We do NOT remove from 'devices' dictionary so it remains visible in "Other Devices"
        var currentHistory = historyDeviceGroupKeys
        currentHistory.remove(groupKey)
        historyDeviceGroupKeys = currentHistory
        preferredDeviceIdsByGroup.removeValue(forKey: groupKey)
        runtimeConfiguration.favoriteDevices.removeAll { $0 == groupKey }
        persistRuntimeConfiguration()
        
        // 2. If it was selected, fallback to broadcast
        if selectedDeviceGroupKey == groupKey {
            selectedDeviceGroupKey = broadcastSelectionKey
        }
        
        // 3. Update UI
        updateMenu()
        saveDevices()
    }
    
    /// 外部终止信号（SIGTERM/SIGINT）的 quit 行兜底：换版脚本 pkill
    /// 直杀与 Ctrl-C 不经菜单 quit()、也不走 terminate 序列——先取消
    /// 默认处置（SIG_IGN）交 dispatch source 兜住信号，主队列串行
    /// handler 同步落盘后 exit(128 + signo)，异步 Task 在此不可靠。quit
    /// 行语义为进程终止事件（无论发起方）：与操作日志其余「用户动作」
    /// 行不同，终止事件含外部 SIGTERM（换版直杀）与系统注销/重启
    /// （AppleEvent 经 applicationShouldTerminate）。主队列 handler 与
    /// 菜单 quit() 互斥：isQuitting=true 表示终止序列已启动，跳过防双
    /// 记。SIG_IGN 后终止能力依赖主 runloop 存活（主线程死锁时信号
    /// 无人处置），换版 build.sh 脚本因此备 SIGKILL 兜底强杀。
    private func installTerminationSignalLogSources() {
        for signalCode in [SIGTERM, SIGINT] {
            signal(signalCode, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalCode, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.recordQuitActionIfTerminationNotStarted()
                    // 退出码遵循 128+signo 传统语义（SIGTERM→143、
                    // SIGINT→130），供外部脚本区分信号终止与正常退出。
                    exit(128 + signalCode)
                }
            }
            source.resume()
            terminationSignalSources.append(source)
        }
    }

    private func recordQuitActionIfTerminationNotStarted() {
        guard !isQuitting else { return }
        isQuitting = true
        UserActionLog.recordSynchronously(
            "quit",
            isEnabled: isOperationLogEnabled,
            store: FileLogStore.shared
        )
    }

    /// terminate 序列的 quit 行兜底：菜单 quit() 之外的 AppleEvent 退
    /// 出（系统注销/重启/关机）与第三方 terminate 调用均经此拦截——
    /// quit 行语义为进程终止事件，不只覆盖用户点菜单。isQuitting=true
    /// 表示菜单路径已落盘，跳过防双记。返回 .terminateNow：清理已由
    /// 发起方完成（菜单 quit() 全量清理后 terminate；外部退出无 App
    /// 级清理诉求），立即终止。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        recordQuitActionIfTerminationNotStarted()
        return .terminateNow
    }

    @MainActor
    @objc func quit() {
        guard !isQuitting else { return }
        isQuitting = true

        // quit 动作日志同步落盘：进程随后终止，异步 Task 不保证执行；
        // 走 FileLogStore O_APPEND 同步通道（内核原子追加，与 actor 侧
        // 写入并存安全），拒绝静默丢失。isQuitting 同时是双记防护——
        // applicationShouldTerminate 与终止信号 handler 见该位即跳过，
        // 任何路径组合 quit 行只落一次。
        UserActionLog.recordSynchronously(
            "quit",
            isEnabled: isOperationLogEnabled,
            store: FileLogStore.shared
        )
        stopDragProximityMonitoring()
        stopDragReleaseMonitoring()
        dragReleaseRecoveryWorkItem?.cancel()
        discoveryRefreshCompletionWorkItem?.cancel()
        settingsWindowRelativeTimeTimer?.invalidate()
        broadcastTimer?.invalidate()
        cleanupTimer?.invalidate()
        selectedTargetFreshnessTimer?.invalidate()
        selectedTargetRecoveryTimer?.invalidate()
        clipboardService.stop()
        screenshotWatcher.stop()
        webShareServer?.stop()
        webShareServer = nil
        manualPeerProbeTask?.cancel()
        isPublishingPreferredDiscoveryHosts = false
        discoveryService.stop()
        networkPathMonitor.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let appActivationObserver {
            NotificationCenter.default.removeObserver(appActivationObserver)
            self.appActivationObserver = nil
        }
        notificationAuthorizationRecheckTask?.cancel()
        runtimeEventTask?.cancel()
        let pendingConfigurationSave = runtimeConfigurationSaveTask
        Task {
            _ = await pendingConfigurationSave?.value
            NSApplication.shared.terminate(self)
        }
    }
    
    // MARK: - System Integration
    
    private func enableWakelock(reasonID: String = "legacy-transfer") {
        activePowerAssertionReasons.insert(reasonID)
        guard wakelockAssertionID == 0 else { return }
        let reason = "AirLane is transferring files" as CFString
        let result = IOPMAssertionCreateWithName(kIOPMAssertionTypeNoIdleSleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                reason,
                                                &wakelockAssertionID)
        if result == kIOReturnSuccess {
            logTransfer("🔋 Wakelock enabled: Prevent system sleep during transfer.")
        } else {
            logTransfer("⚠️ Failed to enable Wakelock: \(result)")
        }
    }
    
    private func disableWakelock(reasonID: String = "legacy-transfer") {
        activePowerAssertionReasons.remove(reasonID)
        guard activePowerAssertionReasons.isEmpty else { return }
        guard wakelockAssertionID != 0 else { return }
        let result = IOPMAssertionRelease(wakelockAssertionID)
        if result == kIOReturnSuccess {
            logTransfer("🔋 Wakelock disabled: System can now sleep.")
            wakelockAssertionID = 0
        } else {
            logTransfer("⚠️ Failed to disable Wakelock: \(result)")
        }
    }
    
}

private struct SelfTestCaseResult {
    let label: String
    let success: Bool
    let elapsed: TimeInterval
    let errorDescription: String?
}

private struct SelfTestHTTPResponse: Sendable {
    let statusCode: Int
    let body: Data
}

private struct SelfTestPreparedUpload: Sendable {
    let sessionID: String
    let fileID: String
    let token: String
    let fileName: String
    let size: Int64
}

private final class SelfTestExitState: @unchecked Sendable {
    var code: Int32 = 0
}

/// 状态栏图标渲染键：showDot、角标显示文本与「带角标时的明暗外观」
/// 参与变化检测；键不变则不重建、不重复赋值 button.image。模板变体
/// （无角标）由系统按菜单栏主题着色，外观不进键；带角标的合成位图
/// 自备底色，外观切换须重合成一次。
private struct StatusItemIconRenderState: Equatable {
    let showDot: Bool
    let badgeText: String?
    let appearanceName: NSAppearance.Name?

    /// appearanceName 仅在 badgeText 非 nil 时参与渲染键等价判定
    /// （无角标态走系统着色）；badgeText == nil 时实参被有意丢弃。
    init(showDot: Bool, badgeText: String?, appearanceName: NSAppearance.Name?) {
        self.showDot = showDot
        self.badgeText = badgeText
        self.appearanceName = badgeText == nil ? nil : appearanceName
    }
}

/// 状态栏按钮角标：入站在途传输文件数（待确认计入、纯文本不计、
/// 9+ 封顶、零计数不显示）与右下活动圆点，直接合成进 status item
/// 图像位图。按钮保持零子视图——NSStatusBarButton 的子视图（layer
/// 背景角标、常驻拖放目标）令每次系统 replicant 快照都走 SF Symbol
/// 风格化 + 位图捕获 + 子视图布局全拟合的高成本路径且无法收敛，是
/// 菜单栏自维持重绘风暴的根因。角标视觉定档红底白字圆角胶囊 + 等
/// 宽数字，右上角贴边，与 Windows 任务栏覆盖角标语义对齐。
enum StatusItemBadge {
    static let maximumVisibleCount = 9

    /// 基础画布边长，与活动圆点画布共用一套尺寸。
    static let imageSize: CGFloat = 18
    /// 位图烘焙缩放：菜单栏现役密度，自测无屏幕环境也保持确定性。
    private static let imageScale: CGFloat = 2
    private static let dotSize: CGFloat = 8
    private static let badgeHeight: CGFloat = 13

    /// 角标计数语义：入站在途传输的文件数，含待确认；纯文本投递
    /// （预览文本剪贴板消息）不计。
    static func badgeCount(for records: [TransferRecord]) -> Int {
        records
            .filter { $0.direction == .incoming && !$0.status.isTerminal && $0.previewText == nil }
            .reduce(0) { $0 + $1.files.count }
    }

    /// 计数到角标文本：零计数返回 nil（不画角标），超过 9 封顶为 9+，
    /// 其余按数字渲染。
    static func displayText(forCount count: Int) -> String? {
        let count = max(count, 0)
        guard count > 0 else { return nil }
        return count > maximumVisibleCount ? "\(maximumVisibleCount)+" : "\(count)"
    }

    /// 合成状态栏图标位图：底图符号 + 可选右下活动圆点 + 可选右上
    /// 角标胶囊。无角标时产出模板图像（系统随菜单栏明暗着色）；带
    /// 角标时按 tintColor 自备底色并保留胶囊的真实红色。矢量绘制
    /// 句柄仅在合成时执行一次，随即烘焙为位图——后续按钮快照重放
    /// 只做位图搬运，不再触发符号布局。
    static func composeImage(
        baseImage: NSImage?,
        showDot: Bool,
        badgeText: String?,
        tintColor: NSColor
    ) -> NSImage {
        let size = NSSize(width: imageSize, height: imageSize)
        let vectorImage = NSImage(size: size, flipped: true) { rect in
            baseImage?.draw(in: rect)

            if badgeText != nil {
                // 带角标的位图不走系统着色：先把模板符号（默认黑）按
                // 目标外观重着色——sourceAtop 只作用于已绘像素。
                tintColor.setFill()
                rect.fill(using: .sourceAtop)
            }

            if showDot {
                // 右下角活动圆点（标准指示位）。模板变体画白色，进 alpha
                // 蒙版；带角标变体与底图同色。
                let dotRect = NSRect(
                    x: rect.maxX - dotSize - 1,
                    y: rect.maxY - dotSize - 1,
                    width: dotSize,
                    height: dotSize
                )
                (badgeText == nil ? NSColor.white : tintColor).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }

            if let badgeText {
                drawBadge(text: badgeText, in: rect)
            }
            return true
        }
        return rasterize(vectorImage: vectorImage, size: size, isTemplate: badgeText == nil)
    }

    /// 红底白字圆角胶囊，右上角贴边（systemRed 胶囊、13pt 高、等宽
    /// 粗体数字、水平留白 10pt）。
    private static func drawBadge(text: String, in rect: NSRect) {
        let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: badgeFont,
            .foregroundColor: NSColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let badgeWidth = ceil(textSize.width) + 10
        let badgeRect = NSRect(x: rect.maxX - badgeWidth, y: 0, width: badgeWidth, height: badgeHeight)
        NSColor.systemRed.setFill()
        NSBezierPath(
            roundedRect: badgeRect,
            xRadius: badgeHeight / 2,
            yRadius: badgeHeight / 2
        ).fill()
        (text as NSString).draw(
            at: NSPoint(
                x: badgeRect.midX - textSize.width / 2,
                y: badgeRect.midY - textSize.height / 2
            ),
            withAttributes: attributes
        )
    }

    /// 离屏烘焙为 2x 位图（无窗口依赖）；位图 rep 创建失败时退回矢量
    /// 图像（视觉不变，仅绘制句柄按需重放）。
    private static func rasterize(vectorImage: NSImage, size: NSSize, isTemplate: Bool) -> NSImage {
        vectorImage.isTemplate = isTemplate
        let pixelsWide = Int(size.width * imageScale)
        let pixelsHigh = Int(size.height * imageScale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return vectorImage
        }
        rep.size = size
        let baked = NSImage(size: size)
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current = context
        vectorImage.draw(in: NSRect(origin: .zero, size: size))
        context?.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        baked.addRepresentation(rep)
        baked.isTemplate = isTemplate
        return baked
    }
}

private final class SelfTestTextCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func store(_ text: String) {
        lock.withLock { value = text }
    }

    func load() -> String? {
        lock.withLock { value }
    }
}

private final class SelfTestDecisionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.withLock { value += 1 }
    }

    var count: Int {
        lock.withLock { value }
    }
}

/// 接收端 PIN 校验回调收到的 ?pin= 值序列（nil=无 pin 参数）：层二
/// 用例按序断言「首发即带记忆 PIN」与「无记忆首发无 pin」。
private final class SelfTestPinCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var submittedValues: [String?] = []

    func append(_ value: String?) {
        lock.withLock { submittedValues.append(value) }
    }

    var values: [String?] {
        lock.withLock { submittedValues }
    }
}

/// onPinRequired 回调收到的 isRepinning 标志序列：层二用例断言「带记
/// 忆 PIN 发送仍 401」场景弹窗侧收到重记标志。
private final class SelfTestFlagCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedValues: [Bool] = []

    func record(_ value: Bool) {
        lock.withLock { recordedValues.append(value) }
    }

    var values: [Bool] {
        lock.withLock { recordedValues }
    }
}

private enum SelfTestRunner {
    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard env["AIRLANE_SELFTEST"] == "1" else { return }

        let semaphore = DispatchSemaphore(value: 0)
        let exitState = SelfTestExitState()

        Task.detached {
            defer { semaphore.signal() }
            do {
                try await run()
            } catch {
                print("SELFTEST_FATAL \(error.localizedDescription)")
                exitState.code = 1
            }
        }

        // 主线程 pump RunLoop 等待：selftest 中的 MainActor 工作（通知
        // 模块等）需要主队列可调度，纯阻塞等待会与之互相死锁。
        while semaphore.wait(timeout: .now()) != .success {
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        fflush(stdout)
        exit(exitState.code)
    }

    static func run() async throws {
        let env = ProcessInfo.processInfo.environment
        if env["AIRLANE_SELFTEST_LOOPBACK"] == "1" {
            try await runLoopback()
            print("SELFTEST_OK")
            return
        }
        let ip = try requiredEnv("AIRLANE_SELFTEST_DEVICE_IP", env: env)
        let fingerprint = try requiredEnv("AIRLANE_SELFTEST_DEVICE_FINGERPRINT", env: env)
        let alias = env["AIRLANE_SELFTEST_DEVICE_ALIAS"] ?? "AirSend Companion Module"
        let model = env["AIRLANE_SELFTEST_DEVICE_MODEL"] ?? "Android Device"
        let deviceType = env["AIRLANE_SELFTEST_DEVICE_TYPE"] ?? "headless"
        let goodPort = Int(env["AIRLANE_SELFTEST_DEVICE_PORT"] ?? "\(NetworkPorts.transferPort)") ?? Int(NetworkPorts.transferPort)
        let badPort = Int(env["AIRLANE_SELFTEST_BAD_PORT"] ?? "\(goodPort + 1)") ?? (goodPort + 1)
        let deviceUsesHTTPS = (env["AIRLANE_SELFTEST_DEVICE_HTTPS"] ?? "false").lowercased() == "true"
        let localProtocol = ProtocolType(rawValue: env["AIRLANE_SELFTEST_LOCAL_PROTOCOL"] ?? "http") ?? .http
        let localFingerprint = env["AIRLANE_SELFTEST_LOCAL_FINGERPRINT"] ?? "probe-mac-fingerprint"
        let maxFastFailure = Double(env["AIRLANE_SELFTEST_MAX_BAD_ELAPSED"] ?? "16") ?? 16

        let goodDevice = Device(
            id: fingerprint,
            alias: alias,
            ip: ip,
            port: goodPort,
            deviceModel: model,
            deviceType: deviceType,
            version: "5.0.2",
            https: deviceUsesHTTPS,
            download: true,
            lastSeen: Date()
        )
        let badDevice = Device(
            id: fingerprint,
            alias: alias,
            ip: ip,
            port: badPort,
            deviceModel: model,
            deviceType: deviceType,
            version: "5.0.2",
            https: deviceUsesHTTPS,
            download: true,
            lastSeen: Date()
        )

        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("airlane-selftest-\(UUID().uuidString).txt")
        try "airlane-selftest-\(Int(Date().timeIntervalSince1970))".write(to: tempFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let fileSender = FileSender(fingerprint: localFingerprint, localProtocol: localProtocol)
        let clipboardSender = ClipboardSender(fileSender: fileSender)

        let fileBad = await runCase("FILE_BAD_PORT") {
            _ = try await fileSender.sendFiles([tempFile], to: badDevice)
        }
        let fileGood = await runCase("FILE_GOOD_PORT") {
            _ = try await fileSender.sendFiles([tempFile], to: goodDevice)
        }
        let textBad = await runCase("TEXT_BAD_PORT") {
            _ = try await clipboardSender.sendText("selftest-text-bad-port", to: badDevice)
        }
        let textGood = await runCase("TEXT_GOOD_PORT") {
            _ = try await clipboardSender.sendText("selftest-text-good-port", to: goodDevice)
        }

        let mustSucceed = [fileGood, textGood].filter { !$0.success }
        let mustFailFast = [fileBad, textBad].filter { $0.success || $0.elapsed > maxFastFailure }

        if !mustSucceed.isEmpty || !mustFailFast.isEmpty {
            let details = (mustSucceed + mustFailFast)
                .map { "\($0.label)=success:\($0.success),elapsed:\(String(format: "%.2f", $0.elapsed)),error:\($0.errorDescription ?? "nil")" }
                .joined(separator: " | ")
            throw NSError(domain: "SelfTestRunner", code: 1, userInfo: [NSLocalizedDescriptionKey: details])
        }

        print("SELFTEST_OK")
    }

    static func runLoopback() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-loopback-\(UUID().uuidString)", isDirectory: true)
        let firstSource = root.appendingPathComponent("first", isDirectory: true)
        let secondSource = root.appendingPathComponent("second", isDirectory: true)
        let destination = root.appendingPathComponent("received", isDirectory: true)
        try FileManager.default.createDirectory(at: firstSource, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondSource, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let firstFile = firstSource.appendingPathComponent("note.txt")
        let secondFile = secondSource.appendingPathComponent("note.txt")
        try Data("first ordinary text file".utf8).write(to: firstFile)
        try Data("second ordinary text file".utf8).write(to: secondFile)

        // 无 bundle 身份的进程里通知模块必须全程静默（no-op）不崩。
        _ = await runCase("NOTIFICATION_HEADLESS_SILENCE") {
            let service = await NotificationService()
            await service.activate()
            await service.postTransferCompleted(
                title: "selftest",
                body: "selftest",
                revealURLs: [firstFile]
            )
            await service.postTransferFailed(title: "selftest", body: "selftest")
        }

        // 通知动作标题随语言即时重注册：切换语言后构造出的 category
        // 动作标题须为新语言（无 bundle 进程直接断言构造输出，
        // 不触达通知框架；与 app 内语言切换路径同在主 actor 执行）。
        let notificationLanguageCase = await runCase("NOTIFICATION_CATEGORY_LANGUAGE") {
            let original = UserDefaults.standard.object(forKey: AirLaneLocalization.preferenceKey)
            defer {
                if let original {
                    UserDefaults.standard.set(original, forKey: AirLaneLocalization.preferenceKey)
                } else {
                    UserDefaults.standard.removeObject(forKey: AirLaneLocalization.preferenceKey)
                }
            }

            let service = await NotificationService()

            try await MainActor.run {
                func actionTitle(
                    in categories: Set<UNNotificationCategory>,
                    category identifier: String,
                    action actionIdentifier: String
                ) -> String? {
                    categories
                        .first { $0.identifier == identifier }?
                        .actions
                        .first { $0.identifier == actionIdentifier }?
                        .title
                }

                AirLaneLocalization.setCurrentLanguage(AirLaneLanguage.english.rawValue)
                let english = service.notificationCategories()
                guard actionTitle(in: english, category: NotificationService.incomingCategoryIdentifier, action: NotificationService.acceptActionIdentifier) == "Accept",
                      actionTitle(in: english, category: NotificationService.incomingCategoryIdentifier, action: NotificationService.declineActionIdentifier) == "Decline",
                      actionTitle(in: english, category: NotificationService.transferCompletedCategoryIdentifier, action: NotificationService.showInFinderActionIdentifier) == "Show in Finder"
                else {
                    throw selfTestError(104, "English notification action titles did not match")
                }

                AirLaneLocalization.setCurrentLanguage(AirLaneLanguage.simplifiedChinese.rawValue)
                let chinese = service.notificationCategories()
                guard actionTitle(in: chinese, category: NotificationService.incomingCategoryIdentifier, action: NotificationService.acceptActionIdentifier) == "接受",
                      actionTitle(in: chinese, category: NotificationService.incomingCategoryIdentifier, action: NotificationService.declineActionIdentifier) == "拒绝",
                      actionTitle(in: chinese, category: NotificationService.transferCompletedCategoryIdentifier, action: NotificationService.showInFinderActionIdentifier) == "在 Finder 中显示"
                else {
                    throw selfTestError(105, "Simplified Chinese notification action titles did not match")
                }
            }
        }
        guard notificationLanguageCase.success else {
            throw selfTestError(106, "NOTIFICATION_CATEGORY_LANGUAGE failed: \(notificationLanguageCase.errorDescription ?? "nil")")
        }

        // Menu bar badge semantics: files of in-flight incoming transfers
        // (pending confirmation included), text deliveries excluded, 9+ cap,
        // hidden at zero. The badge composites straight into the status item
        // image bitmap (button keeps no subviews); pixel sampling pins the
        // dot/badge composition and the render key pins change detection.
        let badgeCase = await runCase("STATUS_BADGE_COUNT") {
            let file = { (id: String) in
                TransferFileRecord(id: id, name: "\(id).bin", mimeType: "application/octet-stream", size: 1)
            }
            let peer = PeerIdentity(id: "peer", alias: "Phone")
            let pending = TransferRecord(
                direction: .incoming,
                source: .remotePeer,
                peer: peer,
                files: [file("a"), file("b")],
                status: .awaitingAcceptance
            )
            let transferring = TransferRecord(
                direction: .incoming,
                source: .remotePeer,
                peer: peer,
                files: [file("c")],
                status: .transferring
            )
            let textMessage = TransferRecord(
                direction: .incoming,
                source: .remotePeer,
                peer: peer,
                files: [TransferFileRecord(id: "t", name: "clipboard.txt", mimeType: "text/plain", size: 12)],
                status: .awaitingAcceptance,
                previewText: "hello"
            )
            let outgoing = TransferRecord(
                direction: .outgoing,
                source: .filePicker,
                peer: peer,
                files: [file("d"), file("e"), file("f")],
                status: .transferring
            )
            let finished = TransferRecord(
                direction: .incoming,
                source: .remotePeer,
                peer: peer,
                files: [file("g"), file("h")],
                status: .completed
            )
            let count = StatusItemBadge.badgeCount(for: [pending, transferring, textMessage, outgoing, finished])
            guard count == 3 else {
                throw selfTestError(43, "Badge count was \(count), expected 3")
            }

            guard StatusItemBadge.displayText(forCount: 0) == nil else {
                throw selfTestError(44, "Zero count must hide the badge")
            }
            guard StatusItemBadge.displayText(forCount: 12) == "9+" else {
                throw selfTestError(45, "Counts above 9 must cap at 9+")
            }
            guard StatusItemBadge.displayText(forCount: 7) == "7" else {
                throw selfTestError(46, "Counts up to 9 must render as digits")
            }

            // 渲染键变化检测：模板变体（无角标）不随外观变键（系统着色），
            // 带角标位图才区分明暗主题；showDot 恒参与键。
            guard StatusItemIconRenderState(showDot: true, badgeText: nil, appearanceName: .aqua)
                == StatusItemIconRenderState(showDot: true, badgeText: nil, appearanceName: .darkAqua) else {
                throw selfTestError(56, "Template render key must ignore appearance")
            }
            guard StatusItemIconRenderState(showDot: true, badgeText: "7", appearanceName: .aqua)
                != StatusItemIconRenderState(showDot: true, badgeText: "7", appearanceName: .darkAqua) else {
                throw selfTestError(57, "Badge render key must track appearance")
            }
            guard StatusItemIconRenderState(showDot: false, badgeText: nil, appearanceName: nil)
                != StatusItemIconRenderState(showDot: true, badgeText: nil, appearanceName: nil) else {
                throw selfTestError(58, "Render key must distinguish the activity dot")
            }

            var dotTemplate = false
            var badgeNonTemplate = false
            var dotPixelCount = 0
            var badgeCapsulePixelCount = 0
            var badgeTextPixelCount = 0
            await MainActor.run {
                let baseImage = StatusItemSilhouette.templateImage()
                let dotImage = StatusItemBadge.composeImage(
                    baseImage: baseImage,
                    showDot: true,
                    badgeText: nil,
                    tintColor: .black
                )
                dotTemplate = dotImage.isTemplate
                if let rep = dotImage.representations.compactMap({ $0 as? NSBitmapImageRep }).first {
                    // 画布 18pt×2x=36px；rep 首行为顶。右下活动圆点区
                    // （px x≥26,y≥26）须有不透明像素——取向若翻转此处为空。
                    for x in 26...34 {
                        for y in 26...34 {
                            if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                                dotPixelCount += 1
                            }
                        }
                    }
                }

                let badgeImage = StatusItemBadge.composeImage(
                    baseImage: baseImage,
                    showDot: true,
                    badgeText: "7",
                    tintColor: .black
                )
                badgeNonTemplate = !badgeImage.isTemplate
                if let rep = badgeImage.representations.compactMap({ $0 as? NSBitmapImageRep }).first {
                    // 右上角标胶囊区须有红底像素；胶囊中心区须有白字笔画。
                    for x in 0..<36 {
                        for y in 0..<36 {
                            guard let color = rep.colorAt(x: x, y: y),
                                  color.alphaComponent > 0.5 else { continue }
                            let isRed = color.redComponent > 0.6
                                && color.greenComponent < 0.4
                                && color.blueComponent < 0.4
                            let isWhite = color.redComponent > 0.9
                                && color.greenComponent > 0.9
                                && color.blueComponent > 0.9
                            if x >= 18, y <= 18, isRed {
                                badgeCapsulePixelCount += 1
                            }
                            if (10...26).contains(x), (4...22).contains(y), isWhite {
                                badgeTextPixelCount += 1
                            }
                        }
                    }
                }
            }
            guard dotTemplate else {
                throw selfTestError(59, "Dot-only image must stay template for system tinting")
            }
            guard badgeNonTemplate else {
                throw selfTestError(60, "Badge image must be non-template to keep the red capsule")
            }
            guard dotPixelCount > 0 else {
                throw selfTestError(61, "Activity dot pixels missing in the bottom-right region")
            }
            guard badgeCapsulePixelCount > 0 else {
                throw selfTestError(62, "Red capsule pixels missing in the top-right region")
            }
            guard badgeTextPixelCount > 0 else {
                throw selfTestError(63, "White badge digit pixels missing inside the capsule")
            }
        }
        guard badgeCase.success else {
            throw selfTestError(47, "STATUS_BADGE_COUNT failed: \(badgeCase.errorDescription ?? "nil")")
        }

        // Ask-mode admission parity with the Windows access control: trusted
        // senders pass straight through, untrusted senders still prompt.
        let admissionCase = await runCase("ASK_TRUSTED_ADMISSION") {
            guard AppDelegate.incomingRequestAdmission(policy: .ask, senderFingerprint: "aabbcc", isTrusted: true) == .some(true) else {
                throw selfTestError(48, "ask + trusted sender must pass without a prompt")
            }
            guard AppDelegate.incomingRequestAdmission(policy: .ask, senderFingerprint: "aabbcc", isTrusted: false) == nil else {
                throw selfTestError(49, "ask + untrusted sender must go through the confirmation flow")
            }
            guard AppDelegate.incomingRequestAdmission(policy: .ask, senderFingerprint: "", isTrusted: false) == nil else {
                throw selfTestError(50, "ask + empty fingerprint must go through the confirmation flow")
            }
            guard AppDelegate.incomingRequestAdmission(policy: .fullAccess, senderFingerprint: "", isTrusted: false) == .some(true) else {
                throw selfTestError(51, "full access must admit everyone")
            }
            guard AppDelegate.incomingRequestAdmission(policy: .off, senderFingerprint: "aabbcc", isTrusted: true) == .some(false) else {
                throw selfTestError(52, "off must reject everyone")
            }
            guard AppDelegate.incomingRequestAdmission(policy: .trustedOnly, senderFingerprint: "", isTrusted: false) == .some(false) else {
                throw selfTestError(53, "trusted-only must reject an empty fingerprint")
            }
            guard AppDelegate.incomingRequestAdmission(policy: .trustedOnly, senderFingerprint: "aabbcc", isTrusted: true) == .some(true) else {
                throw selfTestError(54, "trusted-only must admit a trusted sender")
            }
        }
        guard admissionCase.success else {
            throw selfTestError(55, "ASK_TRUSTED_ADMISSION failed: \(admissionCase.errorDescription ?? "nil")")
        }

        let port = UInt16(54_000 + Int.random(in: 0..<1_000))
        let receiverCoordinator = TransferCoordinator()
        let receiver = HTTPTransferServer(
            port: port,
            fingerprint: "aabbcc",
            transferCoordinator: receiverCoordinator
        )
        let clipboardCapture = SelfTestTextCapture()
        let decisionCounter = SelfTestDecisionCounter()
        await receiver.setOnTransferRequest { _ in
            decisionCounter.increment()
            return true
        }
        await receiver.setGetSaveDirectory { _ in destination }
        await receiver.setOnTextReceived { text in clipboardCapture.store(text) }
        try await receiver.start()

        do {
            let senderCoordinator = TransferCoordinator()
            let sender = FileSender(
                fingerprint: "ddeeff",
                localProtocol: .http,
                transferCoordinator: senderCoordinator
            )
            let clipboard = ClipboardSender(fileSender: sender)
            let device = Device(
                id: "aabbcc",
                alias: "Loopback Receiver",
                ip: "127.0.0.1",
                port: Int(port),
                deviceModel: "macOS",
                deviceType: DeviceType.desktop.rawValue,
                version: "selftest",
                https: false,
                download: true,
                lastSeen: Date()
            )

            let manualResolver = UDPDiscoveryService(
                fingerprint: "ddeeff",
                protocolType: .http
            )
            let resolved = try await manualResolver.resolveManualPeer(
                alias: "Verified Loopback",
                address: "127.0.0.1",
                port: Int(port),
                expectedFingerprint: "aabbcc"
            )
            guard resolved.id == "aabbcc", resolved.alias == "Verified Loopback" else {
                throw NSError(domain: "SelfTestRunner", code: 15, userInfo: [NSLocalizedDescriptionKey: "Manual peer resolution did not verify endpoint identity"])
            }
            do {
                _ = try await manualResolver.resolveManualPeer(
                    alias: "Wrong Fingerprint",
                    address: "127.0.0.1",
                    port: Int(port),
                    expectedFingerprint: "112233"
                )
                throw NSError(domain: "SelfTestRunner", code: 16, userInfo: [NSLocalizedDescriptionKey: "Manual peer fingerprint mismatch was accepted"])
            } catch ManualPeerProbeError.fingerprintMismatch {
            }

            async let firstSend: UUID = sender.sendFiles([firstFile], to: device)
            async let secondSend: UUID = sender.sendFiles([secondFile], to: device)
            _ = try await (firstSend, secondSend)

            guard clipboardCapture.load() == nil else {
                throw NSError(domain: "SelfTestRunner", code: 10, userInfo: [NSLocalizedDescriptionKey: "Ordinary text files must not update the clipboard"])
            }
            _ = try await clipboard.sendText("loopback clipboard text", to: device)
            guard clipboardCapture.load() == "loopback clipboard text" else {
                throw NSError(domain: "SelfTestRunner", code: 11, userInfo: [NSLocalizedDescriptionKey: "Clipboard identity was not delivered exactly"])
            }

            let receivedFiles = try FileManager.default.contentsOfDirectory(
                at: destination,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            guard receivedFiles.count == 2,
                  receivedFiles.allSatisfy({ $0.lastPathComponent != "clipboard.txt" }) else {
                throw NSError(domain: "SelfTestRunner", code: 12, userInfo: [NSLocalizedDescriptionKey: "Duplicate naming or clipboard persistence failed"])
            }
            let receivedPayloads = try Set(receivedFiles.map { try String(contentsOf: $0, encoding: .utf8) })
            guard receivedPayloads == Set(["first ordinary text file", "second ordinary text file"]) else {
                throw NSError(domain: "SelfTestRunner", code: 13, userInfo: [NSLocalizedDescriptionKey: "Concurrent receiver payloads were corrupted"])
            }

            let senderRecords = await senderCoordinator.list()
            let receiverRecords = await receiverCoordinator.list()
            guard senderRecords.count == 3,
                  receiverRecords.count == 3,
                  senderRecords.allSatisfy({ $0.status == .completed }),
                  receiverRecords.allSatisfy({ $0.status == .completed }) else {
                throw NSError(domain: "SelfTestRunner", code: 14, userInfo: [NSLocalizedDescriptionKey: "Loopback transfer records did not reach independent terminal states"])
            }

            try await runReceiverBoundaryTests(
                port: port,
                destination: destination,
                coordinator: receiverCoordinator
            )

            // PIN gate combined scenario, asserted from the decision callback
            // (the same callback the ask policy alerts hang off): a wrong PIN
            // gets 401 without a decision; a correct PIN retries and still
            // drives the decision, so ask notifications are never short-cut.
            // The pin capture records every submitted ?pin= value in order —
            // remembered-pin sends assert the first request already carries
            // the remembered value (no 401 detour, no prompt).
            let pinCapture = SelfTestPinCapture()
            await receiver.setOnPinValidation { submitted in
                pinCapture.append(submitted)
                return submitted == "2468"
            }
            let peerPinMemory = InMemoryPeerPinStore()

            let decisionsBeforeWrongPin = decisionCounter.count
            let pinRejectingSender = FileSender(
                fingerprint: "ddeeff",
                localProtocol: .http,
                transferCoordinator: senderCoordinator
            )
            await pinRejectingSender.setPeerPinStore(peerPinMemory)
            // 无记忆 + 弹窗回错 PIN + 勾选记住：重试仍 401 收口
            // pin_rejected——只有重试成功才落记忆，错误 PIN 不存。
            await pinRejectingSender.setOnPinRequired { _, _, _ in ("1357", true) }
            do {
                _ = try await pinRejectingSender.sendFiles([firstFile], to: device)
                throw selfTestError(39, "Wrong PIN upload was accepted")
            } catch {
                guard FileSender.isPinRejection(error) else { throw error }
            }
            guard decisionCounter.count == decisionsBeforeWrongPin else {
                throw selfTestError(40, "Rejected PIN reached the receive decision callback")
            }
            var rememberedFingerprints = try await peerPinMemory.listPinnedFingerprints()
            guard !rememberedFingerprints.contains("aabbcc") else {
                throw selfTestError(140, "A retry PIN the receiver still rejects must not be remembered")
            }

            let decisionsBeforeCorrectPin = decisionCounter.count
            await sender.setPeerPinStore(peerPinMemory)
            // 无记忆 + 弹窗回正确 PIN + 不勾记住：重试成功、决策到达、
            // 记忆不落（不勾分支）。
            await sender.setOnPinRequired { _, _, _ in ("2468", false) }
            let pinCorrect = await runCase("PIN_CORRECT_RETRY") {
                _ = try await sender.sendFiles([firstFile], to: device)
            }
            guard pinCorrect.success else {
                throw selfTestError(41, "Correct PIN retry failed: \(pinCorrect.errorDescription ?? "nil")")
            }
            guard decisionCounter.count == decisionsBeforeCorrectPin + 1 else {
                throw selfTestError(42, "Accepted PIN did not reach the receive decision callback")
            }
            rememberedFingerprints = try await peerPinMemory.listPinnedFingerprints()
            guard !rememberedFingerprints.contains("aabbcc") else {
                throw selfTestError(141, "An unchecked remember answer must not be stored")
            }

            try await runPeerPinMemoryMatrix(
                firstFile: firstFile,
                device: device,
                port: Int(port),
                pinCapture: pinCapture,
                peerPinMemory: peerPinMemory,
                senderCoordinator: senderCoordinator
            )

            // 记忆装载链的 Keychain 实证：selftest 进程
            // 无 AppDelegate 生命周期，构造独立实例驱动与生产同形态的
            // refreshRememberedPinSummaries 装载与 makeSettingsSnapshot 快
            // 照装配（生产 service 写入测试指纹，断言后清理恢复）。
            let appDelegate = await AppDelegate()
            let rememberedPinSnapshot = await runCase("REMEMBERED_PIN_SETTINGS_SNAPSHOT") {
                try await appDelegate.runRememberedPinSnapshotSelfTest()
            }
            guard rememberedPinSnapshot.success else {
                throw selfTestError(
                    151,
                    "REMEMBERED_PIN_SETTINGS_SNAPSHOT failed: \(rememberedPinSnapshot.errorDescription ?? "nil")"
                )
            }

            // 删除手动设备联动清除信任指纹：同一 AppDelegate 实例驱动
            // removeManualPeer 生产路径，断言信任联动清、他设备信任与
            // PIN 记忆保留（孤儿形态）、配置文件快照恢复无副作用。
            let manualPeerTrustRemoval = await runCase("MANUAL_PEER_TRUST_REMOVAL") {
                try await appDelegate.runManualPeerTrustRemovalSelfTest()
            }
            guard manualPeerTrustRemoval.success else {
                throw selfTestError(
                    159,
                    "MANUAL_PEER_TRUST_REMOVAL failed: \(manualPeerTrustRemoval.errorDescription ?? "nil")"
                )
            }

            await receiver.stop()
        } catch {
            await receiver.stop()
            throw error
        }

        try await runWebShareTests()
    }

    /// 层二对端 PIN 记忆矩阵（loopback 接收端 PIN=2468、InMemory 记忆
    /// 存储）：首发注入（记忆 PIN 随首个 prepare-upload 直达、零弹
    /// 窗）、401 无条件作废（failFast 与 silent 后指纹均不在记忆列
    /// 表）、silent 零弹窗回调、重记勾选分支、Cancel 收敛（记忆保持
    /// 空）、群发带记忆（failFast 有记忆目标直达、无记忆目标现状
    /// pin_rejected 不回归）、去抖矩阵（纯逻辑）。
    private static func runPeerPinMemoryMatrix(
        firstFile: URL,
        device: Device,
        port: Int,
        pinCapture: SelfTestPinCapture,
        peerPinMemory: InMemoryPeerPinStore,
        senderCoordinator: TransferCoordinator
    ) async throws {
        // 默认弹窗回 Cancel 并计数：silent/failFast/记忆直达路径的零弹
        // 窗断言即「计数器无增量」；Cancel 应答本身只出现在预期场景
        // （显式改写的回调里）。
        let promptCalls = SelfTestDecisionCounter()
        func makeSender() async -> FileSender {
            let sender = FileSender(
                fingerprint: "ddeeff",
                localProtocol: .http,
                transferCoordinator: senderCoordinator
            )
            await sender.setPeerPinStore(peerPinMemory)
            await sender.setOnPinRequired { _, _, _ in
                promptCalls.increment()
                return (nil, false)
            }
            return sender
        }

        // 首发注入：记忆命中时首个 prepare-upload 即带 ?pin=（捕获序列
        // 单次且值命中），无 401 弹窗。
        try await peerPinMemory.savePin(fingerprint: "aabbcc", pin: "2468")
        let captureCountBefore = pinCapture.values.count
        let promptCallsBefore = promptCalls.count
        let rememberedFirst = await runCase("PIN_REMEMBERED_FIRST_REQUEST") {
            let sender = await makeSender()
            _ = try await sender.sendFiles([firstFile], to: device)
        }
        guard rememberedFirst.success else {
            throw selfTestError(112, "PIN_REMEMBERED_FIRST_REQUEST failed: \(rememberedFirst.errorDescription ?? "nil")")
        }
        let capturedValues = pinCapture.values
        guard capturedValues.count == captureCountBefore + 1,
              capturedValues.last == "2468" else {
            throw selfTestError(113, "A remembered PIN must ride the first prepare-upload request")
        }
        guard promptCalls.count == promptCallsBefore else {
            throw selfTestError(114, "A valid remembered PIN must not wake the prompt")
        }

        // 401 无条件作废（failFast）：记忆证伪后指纹不留在记忆列表。
        try await peerPinMemory.savePin(fingerprint: "aabbcc", pin: "0000")
        let failFastInvalidated = await runCase("PIN_MEMORY_INVALIDATED_FAILFAST") {
            let sender = await makeSender()
            do {
                _ = try await sender.sendFiles([firstFile], to: device, pinPolicy: .failFast)
                throw selfTestError(115, "A failFast send with an invalid remembered PIN must fail")
            } catch {
                guard FileSender.isPinRejection(error) else { throw error }
            }
        }
        guard failFastInvalidated.success else {
            throw selfTestError(116, "PIN_MEMORY_INVALIDATED_FAILFAST failed: \(failFastInvalidated.errorDescription ?? "nil")")
        }
        var listedFingerprints = try await peerPinMemory.listPinnedFingerprints()
        guard !listedFingerprints.contains("aabbcc") else {
            throw selfTestError(117, "A 401 must invalidate the remembered PIN before the failFast policy guard")
        }

        // 401 无条件作废（silent）+ 零弹窗回调：静默失败不弹、记忆作
        // 废同 failFast。
        try await peerPinMemory.savePin(fingerprint: "aabbcc", pin: "0000")
        let promptCallsBeforeSilent = promptCalls.count
        let silentInvalidated = await runCase("PIN_MEMORY_INVALIDATED_SILENT") {
            let sender = await makeSender()
            do {
                _ = try await sender.sendFiles([firstFile], to: device, pinPolicy: .silent)
                throw selfTestError(118, "A silent send with an invalid remembered PIN must fail")
            } catch {
                guard FileSender.isPinRejection(error) else { throw error }
            }
        }
        guard silentInvalidated.success else {
            throw selfTestError(119, "PIN_MEMORY_INVALIDATED_SILENT failed: \(silentInvalidated.errorDescription ?? "nil")")
        }
        listedFingerprints = try await peerPinMemory.listPinnedFingerprints()
        guard !listedFingerprints.contains("aabbcc") else {
            throw selfTestError(120, "A 401 must invalidate the remembered PIN before the silent policy guard")
        }
        guard promptCalls.count == promptCallsBeforeSilent else {
            throw selfTestError(121, "A silent 401 must not wake the prompt callback")
        }

        // 重记勾选分支：无记忆 401 → 弹窗回正确 PIN + 勾选记住 → 重试
        // 成功后记忆落库（记住动作归属发送侧）。
        let rememberingSender = FileSender(
            fingerprint: "ddeeff",
            localProtocol: .http,
            transferCoordinator: senderCoordinator
        )
        await rememberingSender.setPeerPinStore(peerPinMemory)
        await rememberingSender.setOnPinRequired { _, _, _ in ("2468", true) }
        let rememberCase = await runCase("PIN_REMEMBER_ON_SUCCESS") {
            _ = try await rememberingSender.sendFiles([firstFile], to: device)
        }
        guard rememberCase.success else {
            throw selfTestError(122, "PIN_REMEMBER_ON_SUCCESS failed: \(rememberCase.errorDescription ?? "nil")")
        }
        let storedPin = try await peerPinMemory.loadPin(fingerprint: "aabbcc")
        guard storedPin == "2468" else {
            throw selfTestError(123, "A remembered prompt answer must be stored after the retry succeeds")
        }

        // 记忆失效重记（isRepinning 直通链路，prompt 策略）：错误记忆
        // → 首发带错 PIN 仍 401 → 作废 → 弹窗收到重记标志 → 回正确
        // PIN。勾选记住：重试成功后覆盖落库（替换已作废旧值）。
        try await peerPinMemory.savePin(fingerprint: "aabbcc", pin: "0000")
        let repinFlagCapture = SelfTestFlagCapture()
        let repinRememberingSender = FileSender(
            fingerprint: "ddeeff",
            localProtocol: .http,
            transferCoordinator: senderCoordinator
        )
        await repinRememberingSender.setPeerPinStore(peerPinMemory)
        await repinRememberingSender.setOnPinRequired { _, _, isRepinning in
            repinFlagCapture.record(isRepinning)
            return ("2468", true)
        }
        let repinReplaceCase = await runCase("PIN_REPIN_REPLACE_MEMORY") {
            _ = try await repinRememberingSender.sendFiles([firstFile], to: device)
        }
        guard repinReplaceCase.success else {
            throw selfTestError(142, "PIN_REPIN_REPLACE_MEMORY failed: \(repinReplaceCase.errorDescription ?? "nil")")
        }
        guard repinFlagCapture.values == [true] else {
            throw selfTestError(143, "A 401 after a remembered pin was submitted must wake the prompt with the repinning flag")
        }
        let replacedPin = try await peerPinMemory.loadPin(fingerprint: "aabbcc")
        guard replacedPin == "2468" else {
            throw selfTestError(144, "A repin answer must replace the invalidated memory entry")
        }

        // 记忆失效重记不勾分支：作废已删旧值、弹窗回正确 PIN 但不勾
        // 记住 → 重试成功也不落库（记忆保持空态）。
        try await peerPinMemory.savePin(fingerprint: "aabbcc", pin: "0000")
        let repinUnrememberedFlagCapture = SelfTestFlagCapture()
        let repinUnrememberedSender = FileSender(
            fingerprint: "ddeeff",
            localProtocol: .http,
            transferCoordinator: senderCoordinator
        )
        await repinUnrememberedSender.setPeerPinStore(peerPinMemory)
        await repinUnrememberedSender.setOnPinRequired { _, _, isRepinning in
            repinUnrememberedFlagCapture.record(isRepinning)
            return ("2468", false)
        }
        let repinUnrememberedCase = await runCase("PIN_REPIN_WITHOUT_REMEMBER") {
            _ = try await repinUnrememberedSender.sendFiles([firstFile], to: device)
        }
        guard repinUnrememberedCase.success else {
            throw selfTestError(145, "PIN_REPIN_WITHOUT_REMEMBER failed: \(repinUnrememberedCase.errorDescription ?? "nil")")
        }
        guard repinUnrememberedFlagCapture.values == [true] else {
            throw selfTestError(146, "An invalidated memory must still mark the repin prompt even when remembering is declined")
        }
        let unrememberedPin = try await peerPinMemory.loadPin(fingerprint: "aabbcc")
        guard unrememberedPin == nil else {
            throw selfTestError(147, "A declined remember answer after invalidation must leave the memory empty")
        }

        // Cancel 收敛：无记忆 401 → 弹窗被放弃 → 传输取消，记忆保持空
        //（下次发送回到无记忆流程再弹窗）。
        try await peerPinMemory.deletePin(fingerprint: "aabbcc")
        let promptCallsBeforeCancel = promptCalls.count
        let cancelCase = await runCase("PIN_CANCEL_KEEP_EMPTY") {
            let sender = await makeSender()
            do {
                _ = try await sender.sendFiles([firstFile], to: device)
                throw selfTestError(124, "An abandoned PIN prompt must cancel the transfer")
            } catch is CancellationError {
            }
        }
        guard cancelCase.success else {
            throw selfTestError(125, "PIN_CANCEL_KEEP_EMPTY failed: \(cancelCase.errorDescription ?? "nil")")
        }
        listedFingerprints = try await peerPinMemory.listPinnedFingerprints()
        guard !listedFingerprints.contains("aabbcc") else {
            throw selfTestError(126, "An abandoned prompt must leave the memory empty")
        }
        guard promptCalls.count == promptCallsBeforeCancel + 1 else {
            throw selfTestError(127, "The cancel scenario must have woken the prompt exactly once")
        }

        // 群发（failFast）：带记忆目标首发直达（零弹窗），无记忆目标
        // 现状不回归（401→pin_rejected 该台失败、零弹窗、指纹不落记
        // 忆）；经 MultiTargetSendCoordinator 并行派发（共享出站队列）。
        try await peerPinMemory.savePin(fingerprint: "aabbcc", pin: "2468")
        let groupDevice = Device(
            id: "eeffgg",
            alias: "Loopback Receiver 2",
            ip: "127.0.0.1",
            port: port,
            deviceModel: "macOS",
            deviceType: DeviceType.desktop.rawValue,
            version: "selftest",
            https: false,
            download: true,
            lastSeen: Date()
        )
        let groupSender = await makeSender()
        let coordinator = MultiTargetSendCoordinator(
            queue: OutboundTransferQueue(),
            failureCodeResolver: { FileSender.failureCode(from: $0) }
        )
        let groupTargets = [
            SendBatchTarget(key: "remembered", displayName: "Remembered Receiver"),
            SendBatchTarget(key: "unremembered", displayName: "Unremembered Receiver"),
        ]
        let promptCallsBeforeGroup = promptCalls.count
        let groupResult = await coordinator.sendToTargets(groupTargets) { target in
            let targetDevice = target.key == "remembered" ? device : groupDevice
            return try await groupSender.sendFiles(
                [firstFile],
                to: targetDevice,
                pinPolicy: .failFast
            )
        }
        guard groupResult.summary.kind == .partiallySucceeded,
              groupResult.summary.succeededCount == 1,
              groupResult.summary.failedTargets.count == 1,
              groupResult.summary.failedTargets.first?.key == "unremembered",
              groupResult.summary.failedTargets.first?.failureCode == "pin_rejected" else {
            throw selfTestError(128, "A failFast multi-target batch must carry the remembered pin and fail the unremembered peer")
        }
        guard promptCalls.count == promptCallsBeforeGroup else {
            throw selfTestError(129, "A failFast multi-target batch must never wake the prompt callback")
        }
        listedFingerprints = try await peerPinMemory.listPinnedFingerprints()
        guard listedFingerprints.contains("aabbcc"),
              !listedFingerprints.contains("eeffgg") else {
            throw selfTestError(130, "The multi-target batch must keep the remembered fingerprint and not store the failed one")
        }

        // 去抖矩阵（纯逻辑）：闸关不发不记账（不占会话名额）、首次提
        // 醒、同键单次（归一化同键）、异键各一次、成功重置后可再提
        // 醒。
        let debounceCase = await runCase("PIN_NOTICE_DEBOUNCE") {
            var debounce = PeerPinNoticeDebounce()
            guard !debounce.shouldNotify(fingerprint: "aabb", notificationsEnabled: false) else {
                throw selfTestError(131, "A closed notification gate must suppress the notice")
            }
            guard debounce.shouldNotify(fingerprint: "aabb", notificationsEnabled: true) else {
                throw selfTestError(132, "A gate-closed attempt must not consume the session notice slot")
            }
            guard !debounce.shouldNotify(fingerprint: " AABB ", notificationsEnabled: true) else {
                throw selfTestError(133, "The same device (normalized key) must not notify twice in the session")
            }
            guard debounce.shouldNotify(fingerprint: "eeffgg", notificationsEnabled: true) else {
                throw selfTestError(134, "A different device must get its own notice")
            }
            debounce.reset(fingerprint: " AABB ")
            guard debounce.shouldNotify(fingerprint: "aabb", notificationsEnabled: true) else {
                throw selfTestError(135, "A successful send must reset the debounce for the next failure")
            }
        }
        guard debounceCase.success else {
            throw selfTestError(136, "PIN_NOTICE_DEBOUNCE failed: \(debounceCase.errorDescription ?? "nil")")
        }
    }

    // Web share selftests: the share server binds the loopback address on
    // the dedicated web share port (53319) and never touches the discovery
    // or transfer ports.
    static func runWebShareTests() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("airlane-webshare-\(UUID().uuidString)", isDirectory: true)
        let destination = root.appendingPathComponent("received", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sharedFile = root.appendingPathComponent("web-share-note.txt")
        let sharedPayload = Data("web share download payload".utf8)
        try sharedPayload.write(to: sharedFile)

        let transferPort = UInt16(54_000 + Int.random(in: 0..<1_000))
        let coordinator = TransferCoordinator()
        let transferServer = HTTPTransferServer(
            port: transferPort,
            fingerprint: "aabbcc",
            transferCoordinator: coordinator
        )
        await transferServer.setGetSaveDirectory { _ in destination }
        let decisionCounter = SelfTestDecisionCounter()
        await transferServer.setOnTransferRequest { _ in
            decisionCounter.increment()
            return true
        }
        try await transferServer.start()
        defer { Task { await transferServer.stop() } }

        let service = WebShareService()
        let server = WebShareServer(service: service, alias: "WebShare SelfTest Mac")
        server.setTransferServer(transferServer)
        try server.start(bindAddress: "127.0.0.1")
        defer { server.stop() }

        let port = NetworkPorts.webSharePort

        // Listener lifecycle: an inactive share answers 404 on the index.
        let lifecycleCase = await runCase("WEBSHARE_LISTENER_LIFECYCLE") {
            let inactive = try await sendLoopbackRequest(port: port, method: "GET", path: "/")
            guard inactive.statusCode == 404 else {
                throw selfTestError(60, "Inactive web share index returned HTTP \(inactive.statusCode)")
            }

            try await service.start(
                files: [(url: sharedFile, contentType: "text/plain")],
                options: WebShareOptions(autoAccept: false)
            )
            let active = try await sendLoopbackRequest(port: port, method: "GET", path: "/")
            guard active.statusCode == 200 else {
                throw selfTestError(61, "Active web share index returned HTTP \(active.statusCode)")
            }

            await service.stop()
            let stopped = try await sendLoopbackRequest(port: port, method: "GET", path: "/")
            guard stopped.statusCode == 404 else {
                throw selfTestError(62, "Stopped web share index returned HTTP \(stopped.statusCode)")
            }
        }
        guard lifecycleCase.success else {
            throw selfTestError(63, "WEBSHARE_LISTENER_LIFECYCLE failed: \(lifecycleCase.errorDescription ?? "nil")")
        }

        // Guest pages: both modes render with their endpoints and the PIN
        // gate flag flips with the PIN state.
        let htmlCase = await runCase("WEBSHARE_HTML_PAGES") {
            try await service.start(
                files: [(url: sharedFile, contentType: "text/plain")],
                options: WebShareOptions()
            )
            let sendPage = try await sendLoopbackRequest(port: port, method: "GET", path: "/")
            guard sendPage.statusCode == 200,
                  let html = String(data: sendPage.body, encoding: .utf8) else {
                throw selfTestError(64, "Send page did not render")
            }
            guard html.contains("/api/localsend/v2/prepare-download"),
                  html.contains("pinRequired = false"),
                  html.contains("WebShare SelfTest Mac") else {
                throw selfTestError(65, "Send page is missing the download endpoint, PIN flag, or title")
            }

            await service.startReceive(options: WebShareOptions())
            let receivePage = try await sendLoopbackRequest(port: port, method: "GET", path: "/")
            guard receivePage.statusCode == 200,
                  let receiveHtml = String(data: receivePage.body, encoding: .utf8) else {
                throw selfTestError(66, "Receive page did not render")
            }
            guard receiveHtml.contains("/api/localsend/v2/prepare-web-upload"),
                  receiveHtml.contains("/api/localsend/v2/upload") else {
                throw selfTestError(67, "Receive page is missing the upload endpoints")
            }

            await service.setPin("4321")
            let pinPage = try await sendLoopbackRequest(port: port, method: "GET", path: "/")
            guard pinPage.statusCode == 200,
                  let pinHtml = String(data: pinPage.body, encoding: .utf8),
                  pinHtml.contains("pinRequired = true") else {
                throw selfTestError(68, "PIN-required page did not flip the gate flag")
            }
            await service.stop()
        }
        guard htmlCase.success else {
            throw selfTestError(69, "WEBSHARE_HTML_PAGES failed: \(htmlCase.errorDescription ?? "nil")")
        }

        // PIN gate: no PIN set means requests pass without one; a wrong PIN
        // answers 401, three wrong attempts lock the address with 429 (even
        // for the correct PIN during the cooldown).
        let pinCase = await runCase("WEBSHARE_PIN_SEMANTICS") {
            await service.startReceive(options: WebShareOptions(autoAccept: true))

            let openGate = try await sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/prepare-download"
            )
            guard openGate.statusCode == 200 else {
                throw selfTestError(70, "Request without a PIN passed the open gate as HTTP \(openGate.statusCode)")
            }

            await service.setPin("1234")
            let missingPin = try await sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/prepare-download",
                queryItems: [URLQueryItem(name: "pin", value: "")]
            )
            guard missingPin.statusCode == 401 else {
                throw selfTestError(71, "Missing PIN returned HTTP \(missingPin.statusCode) instead of 401")
            }

            for attempt in 1...3 {
                let wrongPin = try await sendLoopbackRequest(
                    port: port,
                    method: "POST",
                    path: "/api/localsend/v2/prepare-download",
                    queryItems: [URLQueryItem(name: "pin", value: "9999")]
                )
                guard wrongPin.statusCode == 401 else {
                    throw selfTestError(72, "Wrong PIN attempt \(attempt) returned HTTP \(wrongPin.statusCode) instead of 401")
                }
            }

            let lockedWrongPin = try await sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/prepare-download",
                queryItems: [URLQueryItem(name: "pin", value: "9999")]
            )
            guard lockedWrongPin.statusCode == 429 else {
                throw selfTestError(73, "Fourth wrong PIN returned HTTP \(lockedWrongPin.statusCode) instead of 429")
            }

            let lockedCorrectPin = try await sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/prepare-download",
                queryItems: [URLQueryItem(name: "pin", value: "1234")]
            )
            guard lockedCorrectPin.statusCode == 429 else {
                throw selfTestError(74, "Correct PIN during lockout returned HTTP \(lockedCorrectPin.statusCode) instead of 429")
            }

            await service.stop()
        }
        guard pinCase.success else {
            throw selfTestError(75, "WEBSHARE_PIN_SEMANTICS failed: \(pinCase.errorDescription ?? "nil")")
        }

        // Session decisions: a parked browser session shows pending, accept
        // unblocks the download listing, decline answers 403.
        let decisionCase = await runCase("WEBSHARE_SESSION_DECISION") {
            try await service.start(
                files: [(url: sharedFile, contentType: "text/plain")],
                options: WebShareOptions(autoAccept: false)
            )

            async let pendingResponse = sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/prepare-download",
                userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            )
            try? await Task.sleep(nanoseconds: 300_000_000)
            let pendingState = await service.snapshot()
            guard let pendingRequest = pendingState.requests.first, pendingRequest.pending else {
                throw selfTestError(76, "Browser session did not show up as pending")
            }

            let accepted = await service.accept(sessionId: pendingRequest.sessionId)
            guard accepted else {
                throw selfTestError(77, "Accepting the pending browser session failed")
            }

            let response = try await pendingResponse
            guard response.statusCode == 200,
                  let payload = try? JSONDecoder().decode(WebSharePrepareDownloadResponse.self, from: response.body) else {
                throw selfTestError(78, "Accepted prepare-download returned HTTP \(response.statusCode) without a listing")
            }
            guard payload.sessionId == pendingRequest.sessionId,
                  payload.files.count == 1,
                  payload.files.first?.fileName == sharedFile.lastPathComponent else {
                throw selfTestError(79, "Accepted listing did not describe the offered file")
            }

            async let declinedResponse = sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/prepare-download",
                userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Safari/537.36"
            )
            try? await Task.sleep(nanoseconds: 300_000_000)
            let decliningState = await service.snapshot()
            guard let decliningRequest = decliningState.requests.last, decliningRequest.pending else {
                throw selfTestError(80, "Second browser session did not park for a decision")
            }
            let declined = await service.decline(sessionId: decliningRequest.sessionId)
            guard declined else {
                throw selfTestError(81, "Declining the pending browser session failed")
            }
            let declinedResult = try await declinedResponse
            guard declinedResult.statusCode == 403 else {
                throw selfTestError(82, "Declined prepare-download returned HTTP \(declinedResult.statusCode) instead of 403")
            }
        }
        guard decisionCase.success else {
            throw selfTestError(83, "WEBSHARE_SESSION_DECISION failed: \(decisionCase.errorDescription ?? "nil")")
        }

        // Full download flow: the accepted session streams the file bytes.
        let downloadCase = await runCase("WEBSHARE_DOWNLOAD_FLOW") {
            try await service.start(
                files: [(url: sharedFile, contentType: "text/plain")],
                options: WebShareOptions(autoAccept: true)
            )

            let listing = try await sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/prepare-download",
                userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            )
            guard listing.statusCode == 200,
                  let payload = try? JSONDecoder().decode(WebSharePrepareDownloadResponse.self, from: listing.body),
                  let entry = payload.files.first else {
                throw selfTestError(84, "Download flow could not obtain the listing")
            }

            let download = try await sendLoopbackRequest(
                port: port,
                method: "GET",
                path: "/api/localsend/v2/download",
                queryItems: [
                    URLQueryItem(name: "sessionId", value: payload.sessionId),
                    URLQueryItem(name: "fileId", value: entry.id),
                ],
                userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            )
            guard download.statusCode == 200, download.body == sharedPayload else {
                throw selfTestError(85, "Downloaded bytes did not match the offered file")
            }

            let unknownFile = try await sendLoopbackRequest(
                port: port,
                method: "GET",
                path: "/api/localsend/v2/download",
                queryItems: [
                    URLQueryItem(name: "sessionId", value: payload.sessionId),
                    URLQueryItem(name: "fileId", value: "missing-file"),
                ]
            )
            guard unknownFile.statusCode == 404 else {
                throw selfTestError(86, "Unknown file download returned HTTP \(unknownFile.statusCode) instead of 404")
            }
        }
        guard downloadCase.success else {
            throw selfTestError(87, "WEBSHARE_DOWNLOAD_FLOW failed: \(downloadCase.errorDescription ?? "nil")")
        }

        // Browser upload flow: auto-accept admits the upload through the
        // receive pipeline; a replayed token is rejected.
        let uploadCase = await runCase("WEBSHARE_UPLOAD_FLOW") {
            await service.startReceive(options: WebShareOptions(autoAccept: true))

            let fileID = UUID().uuidString
            let uploadPayload = Data("browser upload payload".utf8)
            let prepareBody = try JSONEncoder().encode(WebShareUploadPrepareRequest(files: [
                .init(id: fileID, fileName: "browser-note.txt", size: Int64(uploadPayload.count), fileType: "text/plain")
            ]))
            let prepared = try await sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/prepare-web-upload",
                body: prepareBody,
                contentType: "application/json",
                userAgent: "Mozilla/5.0 (X11; Linux x86_64; rv:121.0) Gecko/20100101 Firefox/121.0"
            )
            guard prepared.statusCode == 200,
                  let preparedPayload = try? JSONDecoder().decode(PrepareUploadResponseDto.self, from: prepared.body),
                  let token = preparedPayload.files[fileID] else {
                throw selfTestError(88, "prepare-web-upload returned HTTP \(prepared.statusCode) without tokens")
            }

            let decisionsBeforeUpload = decisionCounter.count
            let uploaded = try await sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/upload",
                queryItems: [
                    URLQueryItem(name: "sessionId", value: preparedPayload.sessionId),
                    URLQueryItem(name: "fileId", value: fileID),
                    URLQueryItem(name: "token", value: token),
                ],
                body: uploadPayload,
                contentType: "text/plain"
            )
            guard uploaded.statusCode == 200 else {
                throw selfTestError(89, "Browser upload returned HTTP \(uploaded.statusCode)")
            }
            guard decisionCounter.count == decisionsBeforeUpload else {
                throw selfTestError(90, "Auto-accepted web upload still woke the receive decision callback")
            }

            let savedURL = destination.appendingPathComponent("browser-note.txt")
            guard FileManager.default.fileExists(atPath: savedURL.path),
                  try Data(contentsOf: savedURL) == uploadPayload else {
                throw selfTestError(91, "Browser upload was not published with its exact bytes")
            }

            let replay = try await sendLoopbackRequest(
                port: port,
                method: "POST",
                path: "/api/localsend/v2/upload",
                queryItems: [
                    URLQueryItem(name: "sessionId", value: preparedPayload.sessionId),
                    URLQueryItem(name: "fileId", value: fileID),
                    URLQueryItem(name: "token", value: token),
                ],
                body: uploadPayload,
                contentType: "text/plain"
            )
            guard replay.statusCode == 403 else {
                throw selfTestError(92, "Replayed web upload token returned HTTP \(replay.statusCode) instead of 403")
            }
        }
        guard uploadCase.success else {
            throw selfTestError(93, "WEBSHARE_UPLOAD_FLOW failed: \(uploadCase.errorDescription ?? "nil")")
        }

        // UA descriptions for representative browser strings.
        let uaCase = await runCase("WEBSHARE_UA_DETECT") {
            let unknownLabel = AirLaneLocalization.localized("Unknown")
            let browserLabel = AirLaneLocalization.localized("Browser")
            let expectations: [(String?, String)] = [
                ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", "Chrome (Windows)"),
                ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36 Edg/120.0.0.0", "Edge (Windows)"),
                ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", "Safari (iOS)"),
                ("Mozilla/5.0 (X11; Linux x86_64; rv:121.0) Gecko/20100101 Firefox/121.0", "Firefox (Linux)"),
                ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", "Safari (macOS)"),
                ("Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36", "Chrome (Android)"),
                ("WeirdClient/1.0", browserLabel),
                ("", unknownLabel),
                (nil as String?, unknownLabel),
            ]
            for (userAgent, expected) in expectations {
                let described = WebShareUserAgent.describe(userAgent)
                guard described == expected else {
                    throw selfTestError(94, "UA \"\(userAgent ?? "nil")\" described as \"\(described)\", expected \"\(expected)\"")
                }
            }
        }
        guard uaCase.success else {
            throw selfTestError(95, "WEBSHARE_UA_DETECT failed: \(uaCase.errorDescription ?? "nil")")
        }

        // QR rendering: the system generator produces a non-empty square
        // bitmap with both module colors and correction level M.
        let qrCase = await runCase("QR_CODE_GENERATION") {
            guard WebShareQrCodeRenderer.inputCorrectionLevel == "M" else {
                throw selfTestError(96, "QR correction level is not M")
            }
            guard let image = WebShareQrCodeRenderer.render(text: "http://127.0.0.1:\(port)") else {
                throw selfTestError(97, "QR renderer produced no image")
            }
            guard let representation = image.representations.first as? NSBitmapImageRep else {
                throw selfTestError(98, "QR image has no bitmap representation")
            }
            guard representation.pixelsWide == WebShareQrCodeRenderer.defaultSideLength,
                  representation.pixelsHigh == WebShareQrCodeRenderer.defaultSideLength else {
                throw selfTestError(99, "QR bitmap is \(representation.pixelsWide)x\(representation.pixelsHigh), expected square \(WebShareQrCodeRenderer.defaultSideLength)")
            }
            guard let bytes = representation.bitmapData else {
                throw selfTestError(100, "QR bitmap has no raw data")
            }
            let byteCount = representation.bytesPerRow * representation.pixelsHigh
            var hasBlack = false
            var hasWhite = false
            for offset in stride(from: 0, to: byteCount, by: 4) {
                let red = bytes[offset]
                let green = bytes[offset + 1]
                let blue = bytes[offset + 2]
                if red == 0, green == 0, blue == 0 {
                    hasBlack = true
                } else if red == 255, green == 255, blue == 255 {
                    hasWhite = true
                }
                if hasBlack, hasWhite { break }
            }
            guard hasBlack, hasWhite else {
                throw selfTestError(101, "QR bitmap does not contain both dark and light modules")
            }

            guard WebShareQrCodeRenderer.render(text: "") == nil else {
                throw selfTestError(102, "Empty text must not render a QR code")
            }
        }
        guard qrCase.success else {
            throw selfTestError(103, "QR_CODE_GENERATION failed: \(qrCase.errorDescription ?? "nil")")
        }
    }

    static func runReceiverBoundaryTests(
        port: UInt16,
        destination: URL,
        coordinator: TransferCoordinator
    ) async throws {
        try await testUploadTokenReplay(port: port, destination: destination, coordinator: coordinator)
        try await testUploadSizeMismatch(port: port, destination: destination, coordinator: coordinator)
        try await testTruncatedUpload(port: port, destination: destination, coordinator: coordinator)
        try await testReceiverCancellation(port: port, destination: destination, coordinator: coordinator)
        print("RECEIVER_BOUNDARY_TESTS_OK")
    }

    static func testUploadTokenReplay(
        port: UInt16,
        destination: URL,
        coordinator: TransferCoordinator
    ) async throws {
        let payload = Data("single-use upload token".utf8)
        let prepared = try await prepareLoopbackUpload(
            port: port,
            fileName: "token-replay.txt",
            size: Int64(payload.count)
        )
        let firstUpload = try await uploadLoopbackPayload(port: port, prepared: prepared, payload: payload)
        guard firstUpload.statusCode == 200 else {
            throw selfTestError(20, "Initial token upload returned HTTP \(firstUpload.statusCode)")
        }

        let replay = try await uploadLoopbackPayload(port: port, prepared: prepared, payload: payload)
        guard replay.statusCode == 403 else {
            throw selfTestError(21, "Replayed upload token returned HTTP \(replay.statusCode) instead of 403")
        }

        _ = try await waitForReceiverRecord(
            fileName: prepared.fileName,
            status: .completed,
            coordinator: coordinator
        )
        let matches = try FileManager.default.contentsOfDirectory(
            at: destination,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).filter { $0.lastPathComponent == prepared.fileName }
        guard matches.count == 1,
              try Data(contentsOf: matches[0]) == payload else {
            throw selfTestError(22, "Token replay created duplicate or corrupted destination data")
        }
        try assertReceiverStagingRemoved(sessionID: prepared.sessionID)
    }

    static func testUploadSizeMismatch(
        port: UInt16,
        destination: URL,
        coordinator: TransferCoordinator
    ) async throws {
        let prepared = try await prepareLoopbackUpload(
            port: port,
            fileName: "size-mismatch.txt",
            size: 32
        )
        let response = try await uploadLoopbackPayload(
            port: port,
            prepared: prepared,
            payload: Data("short".utf8)
        )
        guard response.statusCode == 400 else {
            throw selfTestError(23, "Size mismatch returned HTTP \(response.statusCode) instead of 400")
        }

        let record = try await waitForReceiverRecord(
            fileName: prepared.fileName,
            status: .failed,
            coordinator: coordinator
        )
        guard record.failure?.code == "size_mismatch" else {
            throw selfTestError(24, "Size mismatch did not retain its structured failure code")
        }
        try assertDestinationMissing(fileName: prepared.fileName, destination: destination)
        try assertReceiverStagingRemoved(sessionID: prepared.sessionID)
    }

    static func testTruncatedUpload(
        port: UInt16,
        destination: URL,
        coordinator: TransferCoordinator
    ) async throws {
        let prepared = try await prepareLoopbackUpload(
            port: port,
            fileName: "truncated-upload.txt",
            size: 64
        )
        let response = try sendTruncatedLoopbackUpload(
            port: port,
            prepared: prepared,
            bodyPrefix: Data("partial".utf8)
        )
        guard response.statusCode == 500 else {
            throw selfTestError(25, "Truncated upload returned HTTP \(response.statusCode) instead of 500")
        }

        let record = try await waitForReceiverRecord(
            fileName: prepared.fileName,
            status: .failed,
            coordinator: coordinator
        )
        guard record.failure?.code == "receive_upload_failed" else {
            throw selfTestError(26, "Truncated upload did not retain its structured failure code")
        }
        try assertDestinationMissing(fileName: prepared.fileName, destination: destination)
        try assertReceiverStagingRemoved(sessionID: prepared.sessionID)
    }

    static func testReceiverCancellation(
        port: UInt16,
        destination: URL,
        coordinator: TransferCoordinator
    ) async throws {
        async let cancelledPreparation = prepareLoopbackUpload(
            port: port,
            fileName: "cancelled-upload.txt",
            size: 16
        )
        let survivorPayload = Data("independent session".utf8)
        async let survivorPreparation = prepareLoopbackUpload(
            port: port,
            fileName: "cancel-survivor.txt",
            size: Int64(survivorPayload.count)
        )
        let (prepared, survivor) = try await (cancelledPreparation, survivorPreparation)

        let cancellation = try await sendLoopbackRequest(
            port: port,
            method: "POST",
            path: "/api/localsend/v2/cancel",
            queryItems: [URLQueryItem(name: "sessionId", value: prepared.sessionID)]
        )
        guard cancellation.statusCode == 200 else {
            throw selfTestError(27, "Receiver cancellation returned HTTP \(cancellation.statusCode)")
        }

        let secondCancellation = try await sendLoopbackRequest(
            port: port,
            method: "POST",
            path: "/api/localsend/v2/cancel",
            queryItems: [URLQueryItem(name: "sessionId", value: prepared.sessionID)]
        )
        guard secondCancellation.statusCode == 404 else {
            throw selfTestError(28, "Cancelled receiver session remained reusable")
        }

        let payload = Data(repeating: 0x61, count: Int(prepared.size))
        let uploadAfterCancel = try await uploadLoopbackPayload(
            port: port,
            prepared: prepared,
            payload: payload
        )
        guard uploadAfterCancel.statusCode == 403 else {
            throw selfTestError(29, "Cancelled session accepted an upload token")
        }

        let survivorUpload = try await uploadLoopbackPayload(
            port: port,
            prepared: survivor,
            payload: survivorPayload
        )
        guard survivorUpload.statusCode == 200 else {
            throw selfTestError(39, "Cancelling one receiver session disrupted an independent session")
        }

        _ = try await waitForReceiverRecord(
            fileName: prepared.fileName,
            status: .cancelled,
            coordinator: coordinator
        )
        _ = try await waitForReceiverRecord(
            fileName: survivor.fileName,
            status: .completed,
            coordinator: coordinator
        )
        try assertDestinationMissing(fileName: prepared.fileName, destination: destination)
        try assertReceiverStagingRemoved(sessionID: prepared.sessionID)
        let survivorURL = destination.appendingPathComponent(survivor.fileName)
        guard try Data(contentsOf: survivorURL) == survivorPayload else {
            throw selfTestError(40, "Independent receiver session completed with corrupted data")
        }
        try assertReceiverStagingRemoved(sessionID: survivor.sessionID)
    }

    static func prepareLoopbackUpload(
        port: UInt16,
        fileName: String,
        size: Int64
    ) async throws -> SelfTestPreparedUpload {
        let fileID = UUID().uuidString
        let request = PrepareUploadRequestDto(
            info: RegisterDto(
                alias: "Boundary Test Sender",
                version: "selftest",
                deviceModel: "macOS",
                deviceType: DeviceType.desktop.rawValue,
                fingerprint: "boundary-test-sender",
                macAddress: nil,
                port: nil,
                protocolType: ProtocolType.http.rawValue,
                download: true
            ),
            files: [
                fileID: FileDto(
                    id: fileID,
                    fileName: fileName,
                    size: size,
                    fileType: "application/octet-stream",
                    sha256: nil,
                    preview: nil
                ),
            ]
        )
        let body = try JSONEncoder().encode(request)
        let response = try await sendLoopbackRequest(
            port: port,
            method: "POST",
            path: "/api/localsend/v2/prepare-upload",
            body: body,
            contentType: "application/json"
        )
        guard response.statusCode == 200 else {
            throw selfTestError(30, "Prepare upload returned HTTP \(response.statusCode)")
        }
        let decoded = try JSONDecoder().decode(PrepareUploadResponseDto.self, from: response.body)
        guard let token = decoded.files[fileID] else {
            throw selfTestError(31, "Prepare upload omitted the file token")
        }
        return SelfTestPreparedUpload(
            sessionID: decoded.sessionId,
            fileID: fileID,
            token: token,
            fileName: fileName,
            size: size
        )
    }

    static func uploadLoopbackPayload(
        port: UInt16,
        prepared: SelfTestPreparedUpload,
        payload: Data
    ) async throws -> SelfTestHTTPResponse {
        try await sendLoopbackRequest(
            port: port,
            method: "POST",
            path: "/api/localsend/v2/upload",
            queryItems: uploadQueryItems(for: prepared),
            body: payload,
            contentType: "application/octet-stream"
        )
    }

    static func sendLoopbackRequest(
        port: UInt16,
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data = Data(),
        contentType: String? = nil,
        userAgent: String? = nil
    ) async throws -> SelfTestHTTPResponse {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components.url else {
            throw selfTestError(32, "Could not construct loopback URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 5
        request.httpBody = body
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if let userAgent {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        let (responseBody, rawResponse) = try await URLSession.shared.data(for: request)
        guard let response = rawResponse as? HTTPURLResponse else {
            throw selfTestError(33, "Loopback response was not HTTP")
        }
        return SelfTestHTTPResponse(statusCode: response.statusCode, body: responseBody)
    }

    static func sendTruncatedLoopbackUpload(
        port: UInt16,
        prepared: SelfTestPreparedUpload,
        bodyPrefix: Data
    ) throws -> SelfTestHTTPResponse {
        let socketFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socketFD >= 0 else { throw posixSelfTestError("socket") }
        defer { Darwin.close(socketFD) }

        var yes: Int32 = 1
        guard setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw posixSelfTestError("setsockopt(SO_NOSIGPIPE)")
        }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        guard setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.stride)) == 0,
              setsockopt(socketFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.stride)) == 0 else {
            throw posixSelfTestError("setsockopt(timeout)")
        }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.stride)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else {
            throw selfTestError(34, "Could not encode loopback address")
        }
        let connectResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.stride))
            }
        }
        guard connectResult == 0 else { throw posixSelfTestError("connect") }

        let target = uploadRequestTarget(for: prepared)
        var requestData = Data(
            "POST \(target) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(prepared.size)\r\nConnection: close\r\n\r\n".utf8
        )
        requestData.append(bodyPrefix)
        try sendAll(requestData, to: socketFD)
        guard Darwin.shutdown(socketFD, SHUT_WR) == 0 else {
            throw posixSelfTestError("shutdown")
        }

        var responseData = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let received = buffer.withUnsafeMutableBytes { rawBuffer in
                Darwin.recv(socketFD, rawBuffer.baseAddress, rawBuffer.count, 0)
            }
            if received > 0 {
                responseData.append(contentsOf: buffer.prefix(received))
                continue
            }
            if received == 0 { break }
            if errno == EINTR { continue }
            throw posixSelfTestError("recv")
        }

        guard let headerEnd = responseData.range(of: Data("\r\n\r\n".utf8)),
              let statusLine = String(
                data: responseData.subdata(in: responseData.startIndex..<headerEnd.lowerBound),
                encoding: .utf8
              )?.components(separatedBy: "\r\n").first,
              let statusCode = Int(statusLine.split(separator: " ").dropFirst().first ?? "") else {
            throw selfTestError(35, "Could not parse truncated upload response")
        }
        return SelfTestHTTPResponse(
            statusCode: statusCode,
            body: responseData.subdata(in: headerEnd.upperBound..<responseData.endIndex)
        )
    }

    static func sendAll(_ data: Data, to socketFD: Int32) throws {
        var offset = 0
        while offset < data.count {
            let sent = data.withUnsafeBytes { rawBuffer -> Int in
                guard let baseAddress = rawBuffer.baseAddress else { return -1 }
                return Darwin.send(socketFD, baseAddress.advanced(by: offset), rawBuffer.count - offset, 0)
            }
            if sent > 0 {
                offset += sent
                continue
            }
            if sent < 0, errno == EINTR { continue }
            throw posixSelfTestError("send")
        }
    }

    static func uploadQueryItems(for prepared: SelfTestPreparedUpload) -> [URLQueryItem] {
        [
            URLQueryItem(name: "sessionId", value: prepared.sessionID),
            URLQueryItem(name: "fileId", value: prepared.fileID),
            URLQueryItem(name: "token", value: prepared.token),
        ]
    }

    static func uploadRequestTarget(for prepared: SelfTestPreparedUpload) -> String {
        var components = URLComponents()
        components.path = "/api/localsend/v2/upload"
        components.queryItems = uploadQueryItems(for: prepared)
        let query = components.percentEncodedQuery.map { "?\($0)" } ?? ""
        return components.percentEncodedPath + query
    }

    static func waitForReceiverRecord(
        fileName: String,
        status: TransferStatus,
        coordinator: TransferCoordinator,
        timeout: TimeInterval = 2
    ) async throws -> TransferRecord {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let record = await coordinator.list().last(where: {
                $0.files.contains(where: { $0.name == fileName }) && $0.status == status
            }) {
                return record
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        } while Date() < deadline
        throw selfTestError(36, "Timed out waiting for \(fileName) to reach \(status.rawValue)")
    }

    static func assertDestinationMissing(fileName: String, destination: URL) throws {
        let path = destination.appendingPathComponent(fileName).path
        guard !FileManager.default.fileExists(atPath: path) else {
            throw selfTestError(37, "Failed receiver session published \(fileName)")
        }
    }

    static func assertReceiverStagingRemoved(sessionID: String) throws {
        let stagingPath = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("AirLane", isDirectory: true)
            .appendingPathComponent(".incoming-staging", isDirectory: true)
            .appendingPathComponent(sessionID, isDirectory: true)
            .path
        guard !FileManager.default.fileExists(atPath: stagingPath) else {
            throw selfTestError(38, "Receiver staging directory survived terminal session \(sessionID)")
        }
    }

    static func selfTestError(_ code: Int, _ message: String) -> NSError {
        NSError(
            domain: "SelfTestRunner",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    static func posixSelfTestError(_ operation: String, code: Int32 = errno) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(code),
            userInfo: [NSLocalizedDescriptionKey: "\(operation) failed: \(String(cString: strerror(code)))"]
        )
    }

    static func runCase(_ label: String, operation: @escaping () async throws -> Void) async -> SelfTestCaseResult {
        let start = Date()
        do {
            try await operation()
            let elapsed = Date().timeIntervalSince(start)
            print("\(label)_SUCCESS elapsed=\(String(format: "%.2f", elapsed))s")
            return SelfTestCaseResult(label: label, success: true, elapsed: elapsed, errorDescription: nil)
        } catch {
            let elapsed = Date().timeIntervalSince(start)
            print("\(label)_FAIL elapsed=\(String(format: "%.2f", elapsed))s error=\(error.localizedDescription)")
            return SelfTestCaseResult(label: label, success: false, elapsed: elapsed, errorDescription: error.localizedDescription)
        }
    }

    static func requiredEnv(_ key: String, env: [String: String]) throws -> String {
        if let value = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            return value
        }
        throw NSError(domain: "SelfTestRunner", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing env \(key)"])
    }
}

/// Exit path for a second launch: activates the instance that already holds
/// the single-instance lock, then exits. When LaunchServices cannot see any
/// other application with the app bundle id (for example a lock held by an
/// unregistered process), the gate still refuses to double-run and exits
/// conservatively.
private enum ExistingInstanceActivator {
    /// App bundle id, read at runtime from the running bundle so the
    /// activator follows whatever CFBundleIdentifier the app is packaged
    /// with; the hardcoded fallback only covers bundle-less runs (for
    /// example `swift run`, where `Bundle.main.bundleIdentifier` is nil) —
    /// distributed builds always carry it in Info.plist.
    private static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.airlane.mac"

    static func activateAndExit() -> Never {
        let ownProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.processIdentifier != ownProcessIdentifier }

        if let existing = others.first {
            let activated = existing.activate(options: [.activateAllWindows])
            logTransfer("🚪 another instance is running; activated existing instance (pid \(existing.processIdentifier), activate=\(activated)); exiting")
        } else {
            logTransfer("⚠️ another instance is running; no other \(bundleIdentifier) application found to activate; exiting conservatively")
        }
        exit(0)
    }
}

// Execution Entry Point
SelfTestRunner.runIfRequested()

// Single-instance gate: when another instance already holds the lock, hand
// focus to it and exit instead of double-running the app.
if SingleInstanceGate.acquire() == .alreadyRunning {
    ExistingInstanceActivator.activateAndExit()
}

let app = NSApplication.shared
// App 内外观档位在窗口创建前应用（system 档清除强制回落系统）：此
// 后创建的窗口与自绘视图首帧即按强制外观解析深浅，避免首帧按系统外
// 观渲染、切换档位后再跳变。
AirLaneAppearance.applyStoredAppearance()
let delegate = AppDelegate()
app.delegate = delegate
app.run()

/// 自动链路（.silent）PIN 拒绝提醒的去抖（纯逻辑、内存态）：键=归一
/// 化指纹（不含别名防撞名误判），同键会话内只提醒一次；通知闸
/// （ClipboardSync 分类闸+母闸的合成结果）关闭时不提醒也不记账——闸
/// 重新开启后的首次失败才提醒，闸关闭期间不占用会话内的唯一提醒名
/// 额；该设备任一发送成功后经 reset 清除，下次失败可再提醒一次。
struct PeerPinNoticeDebounce: Sendable {
    private var lastNotifiedAtByFingerprint: [String: Date] = [:]

    /// 是否应提醒：通知闸开启且该指纹未提醒过才提醒并记账。
    mutating func shouldNotify(fingerprint: String, notificationsEnabled: Bool) -> Bool {
        guard notificationsEnabled else { return false }
        let key = PeerPinIdentity.normalizedFingerprint(fingerprint)
        guard !key.isEmpty, lastNotifiedAtByFingerprint[key] == nil else { return false }
        lastNotifiedAtByFingerprint[key] = Date()
        return true
    }

    /// 该设备任一发送成功后清除去抖键（下次失败可再提醒一次）。
    mutating func reset(fingerprint: String) {
        lastNotifiedAtByFingerprint.removeValue(
            forKey: PeerPinIdentity.normalizedFingerprint(fingerprint)
        )
    }
}

/// 传输监听终态失败分类（可见化文案二形判据）：端口候选全耗尽与其他
/// 失败（证书/参数/EACCES 类）——菜单短文案与设置页处置指引按类派生
/// 键（英文键经 AirLaneLocalization 转简体中文），banner 触发点按
/// listenerState 对全耗尽常量（HTTPTransferServer.
/// allListenPortsUnavailableState）判定归类。
enum TransferListenFailureKind: String {
    case portsBusy
    case receiverFailed

    /// 设置页网络节警告行的完整处置指引键：端口占用处置（含防火墙
    /// 「允许传入连接」指引——备选高位端口首次监听会触发该系统弹窗，
    /// 属预期行为非故障）与通用失败处置两形。
    var guidanceKey: String {
        switch self {
        case .portsBusy:
            "Ports 53317-53319 are busy. Close the app using those ports or restart AirLane. If the firewall asks to allow incoming connections, click Allow."
        case .receiverFailed:
            "The receiver could not start. Restart AirLane and check the network settings. If the firewall asks to allow incoming connections, click Allow."
        }
    }

    /// 菜单失败行的短文案键（行宽 296pt 呈现精简短语）。
    var menuSummaryKey: String {
        switch self {
        case .portsBusy:
            "Ports 53317-53319 are busy"
        case .receiverFailed:
            "Receiver could not start"
        }
    }
}
