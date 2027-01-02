import Cocoa
import AirLaneConsoleSupport
import AirLaneRuntimeCore
import Combine
import Darwin
import SwiftUI

/// debug 判别键（非用户面，默认 false 零行为差）：Intel 复测若仍卡
/// 顿，供三形态交叉定位——
/// A：仅 forceRasterize 开 → 预期卡顿消失＝栅格化位图缓存是关键
///    （件 1 修法有效面）；
/// B：仅 forceFlat 开 → 预期卡顿消失＝毛玻璃跨窗采样是关键（件 2
///    修法有效面）；
/// C：两键同开（位图缓存+纯平窗双关）→ 仍卡＝残留面另查（主线程
///    杂音/渲染管线外因素）。
/// 键读走 UserDefaults，写法（终端）：defaults write <bundle-id>
/// airlane.debug.rasterize.forceEnabled -bool true（forceFlat 同理）。
enum AirLaneSettingsDebugForcingKeys {
    static let forceRasterizeEnabled = "airlane.debug.rasterize.forceEnabled"
    static let windowMaterialForceFlat = "airlane.debug.windowMaterial.forceFlat"

    static var forceRasterization: Bool {
        UserDefaults.standard.bool(forKey: forceRasterizeEnabled)
    }

    static var windowMaterialFlat: Bool {
        UserDefaults.standard.bool(forKey: windowMaterialForceFlat)
    }
}

extension Notification.Name {
    static let airLaneSettingsEntranceDidSettle = Notification.Name(
        "AirLaneSettingsEntranceDidSettle"
    )

    /// TAB 切页通知（AirLaneSettingsView.selectCategory 变更页签时投
    /// 递）：控制器据此复位栅格化——整树经 .id(trigger) 身份重建，新
    /// 页入场动画在 rasterize=true 下运行会每帧全窗重栅格化（Intel 核
    /// 显合成放大主根因），须在动画开始前复位 false。
    static let airLaneSettingsPageWillChange = Notification.Name(
        "AirLaneSettingsPageWillChange"
    )
}

struct AirLaneSettingsDeviceSummary: Identifiable, Hashable {
    let id: String
    let title: String
    let model: String
    let deviceType: String
    /// 规范化后的原始设备类型（如 "mobile"/"desktop"）：图标等不依赖
    /// 展示语言的匹配用它，`deviceType` 只承担本地化后的显示文案。
    let deviceTypeRaw: String
    let ipAddress: String
    let port: Int
    let protocolLabel: String
    let versionLabel: String
    let fingerprintSuffix: String
    let peerCount: Int
    let isSelected: Bool
    let isManual: Bool
    let isOnline: Bool
    /// 设备的本地别名（nil=未设，title 即对端名）：改名行回显与编辑
    /// 入口共用。
    let localAlias: String?
}

enum AirLaneConsoleHealthTone: String, Hashable {
    case good
    case warning
    case neutral
}

struct AirLaneActivitySummary: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let createdAt: Date
    let symbolName: String
    let tone: AirLaneConsoleHealthTone

    var timeLabel: String {
        AirLaneRelativeTimeFormatter.label(since: createdAt)
    }
}

struct AirLaneTransferSummary: Identifiable, Hashable {
    let id: String
    let direction: String
    let source: String
    let peerTitle: String
    let fileTitle: String
    let detail: String
    let fileKind: AirLaneTransferFileKind
    let status: String
    let progress: Double
    let byteProgress: String
    let startedAt: Date
    let savedPaths: [String]
    let previewText: String?
    let failureMessage: String?
    /// 持久化失败码（同点自 record.failure?.code）：历史行经
    /// FailureReasonPresentation 按码取归类文案；nil 时（无码记录）
    /// 直显 failureMessage。
    let failureCode: String?
    let canCancel: Bool
    let canRetry: Bool
    let hasAvailableFiles: Bool
    /// 历史检索投影（HistoryFilter 匹配面）：全量文件名与全量路径（发送
    /// 取源路径、接收取保存路径）+数值字节量（排序键）。行渲染不消费，
    /// 仅供设置窗 transfersActivity 搜索过滤。
    let fileNames: [String]
    let searchFilePaths: [String]
    let totalBytes: Int64

    var timeLabel: String {
        AirLaneRelativeTimeFormatter.label(since: startedAt)
    }
}

/// 检索投影适配（与类型同文件声明 Sendable）：设置窗摘要与存储记录共
/// 用 HistoryFilter 单一纯函数（direction 字符串由 TransferDirection
/// .rawValue 生成，解码失败仅理论可能，回退 outgoing 保投影完备）。
extension AirLaneTransferSummary: TransferHistorySearchEntry {
    var historySearchID: String { id }
    var historySearchDirection: TransferDirection {
        TransferDirection(rawValue: direction) ?? .outgoing
    }
    var historySearchTitle: String { fileTitle }
    var historySearchFileNames: [String] { fileNames }
    var historySearchPeerAlias: String { peerTitle }
    var historySearchFilePaths: [String] { searchFilePaths }
    var historySearchPreview: String? { previewText }
    var historySearchTime: Date { startedAt }
    var historySearchSize: Int64 { totalBytes }
}

struct AirLaneManualPeerSummary: Identifiable, Hashable {
    let id: String
    let alias: String
    let endpoint: String
    let fingerprintSuffix: String?
}

struct AirLaneTrustedPeerSummary: Identifiable, Hashable {
    let id: String
    let title: String
    let fingerprintSuffix: String
    let isOnline: Bool
}

/// 已记住 PIN 的对端设备（Trusted Devices 页 Remembered PINs 分区）：
/// 值永不进入快照——只带归一化指纹、设备别名与在线状态；孤儿条目
/// （指纹不在当前 peers，对端重装等）仍可清除（键直接删）。
struct AirLaneRememberedPinSummary: Identifiable, Hashable {
    let id: String
    let title: String
    let fingerprintSuffix: String
    /// 指纹不在当前已知设备中：列表 dim 显示并标注 offline peer，不自
    /// 动清理，由用户自行 Clear。
    let isOfflinePeer: Bool
}

/// 诊断行可携带的动作标识：快照只传身份，具体执行由视图层经
/// store.actions 对应入口接线（诊断行右侧按钮），不随快照存闭包。
enum AirLaneDiagnosticAction: Hashable {
    case openNotificationSystemSettings
}

struct AirLaneDiagnosticSummary: Identifiable, Hashable {
    let id: String
    let title: String
    let value: String
    let detail: String?
    let symbolName: String
    let tone: AirLaneConsoleHealthTone
    let action: AirLaneDiagnosticAction?
}

/// A browser that opened the web share link, shown as a request card.
struct AirLaneWebShareRequestSummary: Identifiable, Hashable {
    let id: String
    let deviceInfo: String
    let ip: String
    let pending: Bool
}

/// Web share section state: link mode, offered files, pending browser
/// requests, and the link URLs to hand out.
struct AirLaneWebShareSummary: Equatable {
    var active: Bool = false
    var mode: String = "send"
    var fileCount: Int = 0
    var totalBytes: Int64 = 0
    var requests: [AirLaneWebShareRequestSummary] = []
    var autoAccept: Bool = false
    var pin: String? = nil
    var urls: [String] = []
    var listenError: String? = nil

    var isReceive: Bool { mode == "receive" }
}

/// 接收 PIN 存储状态（设置页 PIN 行三态内联渲染）：值永不进入快照
/// ——设置窗只携带状态，不携带秘密。
enum AirLaneReceiverPinStatus: Equatable {
    /// 秘密在库（钥匙串条目可读且有值）。
    case stored
    /// 秘密存储不可读（钥匙串锁定/ACL 拒绝等）：接收保护实际未生效，
    /// 闸按 fail-open 放行——该态经内联状态与 console 活动强制可见。
    case unavailable
    /// 未设置。
    case notSet
}

struct AirLaneSettingsSnapshot: Equatable {
    var clipboardSyncEnabled: Bool
    var screenshotSyncEnabled: Bool
    var launchAtLoginEnabled: Bool
    var compatibilityModeEnabled: Bool
    /// 界面模糊特效生效值与生效来源（门面 effectiveValue/effectiveSource
    /// 的快照镜像）：环境根注入与开关行呈现消费。
    var effectsEnabled: Bool
    var effectsSource: AirLaneVisualEffectsSource
    /// 静默启动生效值（门面镜像）：设置页开关行呈现。
    var silentLaunchEnabled: Bool
    var discoveredDeviceCount: Int
    var rememberedDeviceCount: Int
    var isDiscoveryRefreshing: Bool
    var discoveryRefreshSummary: String
    var selectedTargetTitle: String
    var selectedTargetSubtitle: String
    var selectedTargetIsBroadcast: Bool
    var canSendToSelectedTarget: Bool
    var protocolLabel: String
    var fingerprintSuffix: String
    var currentVersion: String
    var nearbyDevices: [AirLaneSettingsDeviceSummary]
    var healthTitle: String
    var healthDetail: String
    var healthTone: AirLaneConsoleHealthTone
    var preflightSummary: String
    var recentActivities: [AirLaneActivitySummary]
    var activeTransfers: [AirLaneTransferSummary]
    var sentHistory: [AirLaneTransferSummary]
    var receivedHistory: [AirLaneTransferSummary]
    var receivePolicy: String
    var notificationsEnabled: Bool
    /// 四分类子开关的快照取值：母闸关闭时行置灰但取值保留（重新开启
    /// 即恢复各自生效），由 Actions 回写配置真相源。
    var incomingRequestNotificationsEnabled: Bool
    var transferResultNotificationsEnabled: Bool
    var clipboardSyncNotificationsEnabled: Bool
    var webShareNotificationsEnabled: Bool
    var operationLogEnabled: Bool
    var notificationAuthorizationDenied: Bool
    var pinEnabled: Bool
    var receiverPinStatus: AirLaneReceiverPinStatus
    var downloadDestination: String
    var mediaDestination: String
    var screenshotWatchFolder: String
    var screenshotWatcherStatus: String
    /// 截图同步排除模式列表（glob，`*`/`?`）：自动化区编辑列表的数
    /// 源；空列表＝维持全发。
    var screenshotExcludeNamePatterns: [String]
    var historyLimitPerDirection: Int
    var manualPeers: [AirLaneManualPeerSummary]
    var trustedPeers: [AirLaneTrustedPeerSummary]
    /// Remembered PINs 分区数据源（值永不入快照——只带指纹与别名与状
    /// 态）；存储不可用时快照列表为空且 isPeerPinStorageAvailable 为
    /// false（分区显示状态行禁列清单）。
    var rememberedPins: [AirLaneRememberedPinSummary]
    var isPeerPinStorageAvailable: Bool
    /// 本机自别名（effectiveSelfAlias 快照——设置页 Identity「设备名
    /// 称」输入行的回显值；对端可见）。
    var deviceSelfAlias: String = ""
    /// 组键迁移丢弃的一次性摘要（键名列表；空=无待呈摘要；用户确认
    /// 后清除）。
    var deviceMigrationNotice: [String] = []
    var webShare: AirLaneWebShareSummary
    /// 传输监听终态失败文案（webShare.listenError 同范式）：设置页网络
    /// 节警告行呈现；nil＝无失败。
    var transferListenError: String?
    var diagnostics: [AirLaneDiagnosticSummary]
    var diagnosticsUpdatedAt: Date?
    var isDiagnosticsRunning: Bool = false
    /// 诊断结果 sheet 呈现位：双入口（状态页总览胶囊与设置诊断工具区
    /// 行）共用同一 run/呈现链，任何 tab 下 sheet 挂设置窗（窗内模态，
    /// 不锁全 app）；关闭经 store.actions.dismissDiagnosticsResult 回
    /// 写。
    var isDiagnosticsResultPresented: Bool = false
    var logTail: [String]
}

@MainActor
final class AirLaneSettingsStore: ObservableObject {
    struct Actions {
        let setClipboardSyncEnabled: (Bool) -> Void
        let setScreenshotSyncEnabled: (Bool) -> Void
        /// 截图同步排除模式整表回写（glob 模式列表；写入经配置归一化
        /// 幂等去空）。
        let setScreenshotExcludeNamePatterns: ([String]) -> Void
        let setLaunchAtLoginEnabled: (Bool) -> Void
        let setCompatibilityModeEnabled: (Bool) -> Void
        let setLanguage: (String) -> Void
        let setAppearance: (String) -> Void
        let setEffectsEnabled: (Bool) -> Void
        let resetEffectsToSmartDefault: () -> Void
        let setSilentLaunchEnabled: (Bool) -> Void
        let sendClipboardNow: () -> Void
        let chooseFilesToSend: () -> Void
        let rescan: () -> Void
        let addDeviceByIP: () -> Void
        let clearDiscoveredDevices: () -> Void
        let resetIdentity: () -> Void
        let selectBroadcastTarget: () -> Void
        let selectDeviceTarget: (String) -> Void
        let openAndroidRepository: () -> Void
        let runDiagnostics: () -> Void
        let dismissDiagnosticsResult: () -> Void
        let setReceivePolicy: (String) -> Void
        let setNotificationsEnabled: (Bool) -> Void
        let setIncomingRequestNotificationsEnabled: (Bool) -> Void
        let setTransferResultNotificationsEnabled: (Bool) -> Void
        let setClipboardSyncNotificationsEnabled: (Bool) -> Void
        let setWebShareNotificationsEnabled: (Bool) -> Void
        let setOperationLogEnabled: (Bool) -> Void
        let openNotificationSystemSettings: () -> Void
        let setPinEnabled: (Bool) -> Void
        let setPinCode: () -> Void
        let setHistoryLimitPerDirection: (Int) -> Void
        let chooseWebShareFiles: () -> Void
        let startWebReceive: () -> Void
        let stopWebShare: () -> Void
        let setWebShareAutoAccept: (Bool) -> Void
        let setWebSharePin: () -> Void
        let clearWebSharePin: () -> Void
        let acceptWebShareRequest: (String) -> Void
        let declineWebShareRequest: (String) -> Void
        let copyWebShareLink: (String) -> Void
        let trustKnownDevice: () -> Void
        let revokeTrustedPeer: (String) -> Void
        let clearRememberedPin: (String) -> Void
        let removeManualPeer: (String) -> Void
        /// 设置自别名（设备名称输入行提交）：空串清除自别名回退电脑名。
        let setDeviceSelfAlias: (String) -> Void
        /// 设备本地别名编辑（键=设备组键；空串清除别名回退对端名）。
        let setDeviceAlias: (String, String) -> Void
        /// 迁移摘要确认（一次性摘要清除）。
        let dismissDeviceMigrationNotice: () -> Void
        let selectDownloadDestination: () -> Void
        let selectMediaDestination: () -> Void
        let cancelTransfer: (String) -> Void
        let retryTransfer: (String) -> Void
        let deleteHistory: (String) -> Void
        let clearHistory: (String) -> Void
        let previewTransfer: (String, [String], [String: AirLaneQuickLookAnchor]) -> Void
        let revealTransfer: (String) -> Void
        let shareTransfer: (String) -> Void
        let exportLogs: () -> Void
        let clearLogs: () -> Void
        let restartRuntime: () -> Void
    }

    @Published private(set) var snapshot: AirLaneSettingsSnapshot
    @Published private(set) var quickLookSelectionID: String?
    @Published private(set) var isWindowPresented = false
    let actions: Actions

    init(snapshot: AirLaneSettingsSnapshot, actions: Actions) {
        self.snapshot = snapshot
        self.actions = actions
    }

    /// 等值快照不重发刷新：objectWillChange 仅由快照变化驱动——相对时
    /// 间标签等派生文案在数据不变时保持旧文案，随下一次快照变化更新。
    func update(snapshot: AirLaneSettingsSnapshot) {
        guard snapshot != self.snapshot else { return }
        self.snapshot = snapshot
    }

    func selectTransferFromQuickLook(_ id: String) {
        quickLookSelectionID = id
    }

    func setWindowPresented(_ isPresented: Bool) {
        isWindowPresented = isPresented
    }
}

@MainActor
final class AirLaneSettingsWindowController: NSWindowController, NSWindowDelegate {
    private static let defaultSize = NSSize(width: 920, height: 640)
    private static let minimumSize = NSSize(width: 800, height: 520)
    private static let backgroundBlurRadius: Int32 = 50
    /// 栅格化转换时延（v3 时序）：开窗首帧栅格→live 动画期、换页 live
    /// 串→静默恢复，两处同值（约 0.3 秒——首帧栅格/提交串静默的收敛
    /// 窗口）。
    private static let rasterizationTransitionDelay: TimeInterval = 0.3

    let store: AirLaneSettingsStore
    var onWindowVisibilityChanged: ((Bool) -> Void)?
    var onWindowRenderingActivityChanged: ((Bool) -> Void)?
    var onWindowDidBecomeKey: (() -> Void)?
    /// F3 换页重建窗请求（selectCategory 页面变更通知到达时发起）：
    /// 参数为旧窗 frame 记忆——main.swift 持有窗生命周期，控制器不自
    /// 销毁，经本回调请求「关旧窗→新建路径重建→frame 复位→
    /// makeKeyAndOrderFront」。
    var onWindowRebuildRequested: ((NSRect) -> Void)?
    private let glassContainer: AirLaneSettingsGlassContainer
    private let hostingView: AirLaneSettingsHostingView<AirLaneSettingsView>
    private var didConfigureWindowBackgroundBlur = false
    private var visualEffectsChangeCancellable: AnyCancellable?

    init(store: AirLaneSettingsStore) {
        self.store = store

        let rootView = AirLaneSettingsView(store: store)
        let glassContainer = AirLaneSettingsGlassContainer()
        let hostingView = AirLaneSettingsHostingView(rootView: rootView)
        self.glassContainer = glassContainer
        self.hostingView = hostingView
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        glassContainer.rootView.frame = NSRect(origin: .zero, size: Self.defaultSize)
        glassContainer.rootView.autoresizingMask = [.width, .height]
        glassContainer.installContentView(hostingView)
        window.contentView = glassContainer.rootView
        window.title = "AirLane"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // 空白区拖拽版本分叉：15+ 走 SwiftUI WindowDragSurface 自定义拖拽面
        // （保持 false 不抢 AppKit 手势）；13/14 无 WindowDragGesture（15+ API），
        // 退化为 AppKit 空白区拖拽（isMovableByWindowBackground，10.4+），
        // 使设置窗空白区可拖动。
        if #available(macOS 15, *) {
            window.isMovableByWindowBackground = false
        } else {
            window.isMovableByWindowBackground = true
        }
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isReleasedWhenClosed = false
        window.minSize = Self.minimumSize
        window.setContentSize(Self.defaultSize)
        window.toolbarStyle = .unifiedCompact

        super.init(window: window)
        shouldCascadeWindows = false
        self.window?.delegate = self
        self.window?.identifier = NSUserInterfaceItemIdentifier("AirLaneSettingsWindow")
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsEntranceDidSettle(_:)),
            name: .airLaneSettingsEntranceDidSettle,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsPageWillChange(_:)),
            name: .airLaneSettingsPageWillChange,
            object: nil
        )
        configureWindowBackgroundBlurIfNeeded()
        // 窗级背景 blur 随特效开关即时重估：快照变化（objectWillChange）
        // 落地后读门面真相源重跑配置/复位——开关切换在窗开着时生效，
        // 窗关闭时由下次 showSettingsWindow 的配置点覆盖。
        visualEffectsChangeCancellable = store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.configureWindowBackgroundBlurIfNeeded()
            }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 显示设置窗（preservingFrame：F3 重建路径传入旧窗 frame 记忆，
    /// 新窗按记忆复位不跳位；默认 nil 走居中——菜单/reopen/静默启动
    /// 入口零语义变化）。
    func showSettingsWindow(preservingFrame preservedFrame: NSRect? = nil) {
        guard let window else { return }
        configureWindowBackgroundBlurIfNeeded()
        cancelRasterizationTimers()
        // v3 时序：开窗首帧静态树栅格化（true 先于 show 置位——
        // order-front 首帧重绘即栅格化缓存，特效开态窗立即可见，live×
        // 数十 blur 的首渲卡死不再发生；特效关态此值即终态）。
        hostingView.setSettledRasterizationEnabled(
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .windowWillShow,
                effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue,
                debugForceRasterization: AirLaneSettingsDebugForcingKeys.forceRasterization
            ),
            scale: window.backingScaleFactor
        )
        if AirLaneVisualEffectsPreference.effectiveValue {
            // 特效开态：首帧栅格后约 0.3 秒转 live 动画期（入场动画帧
            // live 提交，窗已显示渐变可见）；入场 settle 先到则由 settle
            // 链恢复 true 并取消本定时（竞争取消）。
            perform(
                #selector(transitionToLiveRasterization),
                with: nil,
                afterDelay: Self.rasterizationTransitionDelay
            )
        }
        store.setWindowPresented(true)
        onWindowVisibilityChanged?(true)
        if !window.isVisible {
            if let preservedFrame {
                window.setFrame(preservedFrame, display: false)
            } else {
                window.center()
            }
        }
        showWindow(nil)
        activateAppBeforeModalPanel()
        window.makeKeyAndOrderFront(nil)
        reportRenderingActivity()
    }

    func windowWillClose(_ notification: Notification) {
        store.setWindowPresented(false)
        onWindowRenderingActivityChanged?(false)
        onWindowVisibilityChanged?(false)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // 设置窗成为 key 窗口是补查外部状态（如通知授权被用户在系统
        // 设置里改动）的时机，具体刷新由 main.swift 侧回调接线。
        onWindowDidBecomeKey?()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        reportRenderingActivity()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        reportRenderingActivity()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        reportRenderingActivity()
    }

    var isActivelyRenderingContent: Bool {
        guard let window else { return false }
        return window.isVisible
            && !window.isMiniaturized
            && window.occlusionState.contains(.visible)
    }

    private func reportRenderingActivity() {
        onWindowRenderingActivityChanged?(isActivelyRenderingContent)
    }

    private func configureWindowBackgroundBlurIfNeeded() {
        guard glassContainer.usesWindowLevelBackgroundBlur,
              let window else {
            return
        }

        // 窗底材质随特效重估（开窗与快照变化订阅两入口收口于此）：
        // 关态毛玻璃降纯色窗底（跨窗采样成倍放大于 Intel 核显），开态
        // 恢复毛玻璃；与窗级 CGS blur 的配置/复位同点联动。
        glassContainer.applyVisualEffectsMaterial(
            effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue,
            debugForceFlat: AirLaneSettingsDebugForcingKeys.windowMaterialFlat
        )

        // forceFlat 判别键的窗形态补全（B 形态判别力修复，与 F1 无关
        // 独立小修）：仅隐藏毛玻璃不关断透明窗的跨窗采样面（isOpaque=
        // false + .clear 背景 + fullSizeContentView 的窗在合成器侧仍走
        // 跨窗采样路径）——键开启时窗转不透明纯色底（isOpaque=true +
        // windowBackgroundColor，FlatBackdropView 纯色层承接视觉）、
        // 窗级 blur 一并复位跳过（判别键优先于特效态，B 形态彻底隔离
        // 跨窗采样路径）；键关闭时复位透明窗形态并按特效态走原窗级
        // blur 配置/复位（幂等）。
        if AirLaneSettingsDebugForcingKeys.windowMaterialFlat {
            if didConfigureWindowBackgroundBlur {
                didConfigureWindowBackgroundBlur = false
                _ = AirLaneWindowBackgroundBlur.apply(to: window, radius: 0)
                glassContainer.resetWindowLevelBackgroundBlur()
            }
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
            return
        }
        window.isOpaque = false
        window.backgroundColor = .clear

        if AirLaneVisualEffectsPreference.effectiveValue {
            guard !didConfigureWindowBackgroundBlur,
                  AirLaneWindowBackgroundBlur.apply(
                    to: window,
                    radius: Self.backgroundBlurRadius
                  ) else {
                return
            }
            didConfigureWindowBackgroundBlur = true
            window.backgroundColor = .clear
            glassContainer.useWindowLevelBackgroundBlur()
        } else {
            // 特效关态：CGSSetWindowBackgroundBlurRadius 不配置；已配置
            // 的窗口复位（半径 0 + blendingMode 回 .behindWindow 原生形
            // 态）。窗级 blur 的全窗采样代价大于任何单个 SwiftUI blur，
            // Intel 13 上必须随开关同关。
            guard didConfigureWindowBackgroundBlur else { return }
            didConfigureWindowBackgroundBlur = false
            _ = AirLaneWindowBackgroundBlur.apply(to: window, radius: 0)
            glassContainer.resetWindowLevelBackgroundBlur()
        }
    }

    @objc private func settingsEntranceDidSettle(_ notification: Notification) {
        // settle 先到：取消在途栅格化定时（live 转换或静默恢复——竞争
        // 取消，恢复语义由下方 settle 链承担）。
        cancelRasterizationTimers()
        NSObject.cancelPreviousPerformRequests(
            withTarget: self,
            selector: #selector(removeSettledEntranceBlurFilters),
            object: nil
        )
        perform(
            #selector(removeSettledEntranceBlurFilters),
            with: nil,
            afterDelay: 0.12
        )
    }

    /// TAB 切页（F3 换页重建窗，治深浅停摆）：三判别实验实证「关旧窗
    /// 重开新窗→深色换页 1.5 秒正常」+「窗首切快次切冻」——换页即重建
    /// 窗，永远走 fresh 窗首切快路径；栅格化 v3 时序在新窗生命周期自然
    /// 重走（show→true 首帧→ON 0.3 秒 live→settle/静默恢复链保留，
    /// 新窗内语义不变）。重建经 onWindowRebuildRequested 交 main.swift
    /// （控制器不销毁自己）：frame 记忆保位置不跳；选中持久化
    /// （airlane.console.selectedCategory.v2）先落后通知——新窗构建时
    /// selectedCategoryRawValue 已是新页，直接渲染最终页无闪烁；重建
    /// 期间二次换页无窗可点（旧窗已 orderOut），在途通知合并为最终页
    /// 单次渲染。关+开约 200ms 级（对照停摆 30-70 秒）。换页前清空挂
    /// 起的合成请求（栅格化定时与 settle 剔除 perform——重建销毁旧树
    /// 后旧请求无意义且 NSObject perform 会延长控制器生命周期）。
    @objc private func settingsPageWillChange(_ notification: Notification) {
        guard let window else { return }
        cancelPendingCompositorRequests()
        onWindowRebuildRequested?(window.frame)
    }

    /// 窗重建前的挂起请求清空：栅格化定时与 settle 剔除 perform 一并
    /// 取消（换页重建路径与窗关闭路径共用）。
    func cancelPendingCompositorRequests() {
        cancelRasterizationTimers()
        NSObject.cancelPreviousPerformRequests(
            withTarget: self,
            selector: #selector(removeSettledEntranceBlurFilters),
            object: nil
        )
    }

    /// F3.1 热切换预渲（新窗 offscreen 逼首帧，不上屏）：frame 记忆复
    /// 位+v3 首帧栅格置位（首帧在栅格化形态下渲出——live×数十 blur 的
    /// 首渲卡死路径不走）+整窗强制渲（display()——displayIfNeeded 只处
    /// 理标脏，未上屏新窗无脏可清）。预渲后 makeKeyAndOrderFront 上屏
    /// 呈现已渲内容——观感旧页瞬时替换（无双窗同屏、无空窗期）；选中
    /// 持久化先落保证预渲直渲目标页。show 阶段的 frame 复位与栅格置位
    /// 幂等重复，无冲突。
    func prewarmOffscreen(preservingFrame preservedFrame: NSRect) {
        guard let window else { return }
        window.setFrame(preservedFrame, display: false)
        hostingView.setSettledRasterizationEnabled(
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .windowWillShow,
                effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue,
                debugForceRasterization: AirLaneSettingsDebugForcingKeys.forceRasterization
            ),
            scale: window.backingScaleFactor
        )
        window.display()
    }

    /// 开窗首帧栅格后的 live 动画期转换（仅特效开态调度）：入场动画
    /// 帧 live 提交。
    @objc private func transitionToLiveRasterization() {
        guard let window else { return }
        hostingView.setSettledRasterizationEnabled(
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .entranceAnimationLive,
                effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue,
                debugForceRasterization: AirLaneSettingsDebugForcingKeys.forceRasterization
            ),
            scale: window.backingScaleFactor
        )
    }

    /// 静态静默届满恢复（静态 settle 机制）：提交串静默约 0.3 秒后一
    /// 次栅格化。F3 换页重建窗后换页走新窗路径（show→true 首帧即关态
    /// 终态），本恢复点无派发场景——方法保留（矩阵锚与 F3 回退备份）。
    /// F1 displayIfNeeded 补偿实证无效已撤（错误时点同步渲染致病扩
    /// 散——浅色次切换回归），停摆治本走 F3 换页重建窗路径。
    @objc private func restoreRasterizationAfterQuiescence() {
        guard let window else { return }
        hostingView.setSettledRasterizationEnabled(
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .entranceQuiesced,
                effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue,
                debugForceRasterization: AirLaneSettingsDebugForcingKeys.forceRasterization
            ),
            scale: window.backingScaleFactor
        )
    }

    /// 栅格化定时器取消（竞争取消惯例）：开窗重置与 settle 先到时，
    /// 清在途的 live 转换/静默恢复定时。
    private func cancelRasterizationTimers() {
        NSObject.cancelPreviousPerformRequests(
            withTarget: self,
            selector: #selector(transitionToLiveRasterization),
            object: nil
        )
        NSObject.cancelPreviousPerformRequests(
            withTarget: self,
            selector: #selector(restoreRasterizationAfterQuiescence),
            object: nil
        )
    }

    @objc private func removeSettledEntranceBlurFilters() {
        hostingView.removeSettledEntranceBlurFilters()
        guard let window else { return }
        hostingView.setSettledRasterizationEnabled(
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .entranceDidSettle,
                effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue,
                debugForceRasterization: AirLaneSettingsDebugForcingKeys.forceRasterization
            ),
            scale: window.backingScaleFactor
        )
        // F1 displayIfNeeded 补偿实证无效已撤（同静默恢复点），停摆治
        // 本走 F3 换页重建窗路径。
    }

    /// 特效开关切换的兜底全量剔除（不等待 settle 通知，亦不携带 settle
    /// 路径的栅格化恢复——切换恰逢入场动画进行中时恢复 true 会提前终
    /// 结复位语义）：已挂树的 settled 入场滤镜立即移除；切换随后的环
    /// 境重渲由 SwiftUI 树更新摘除 blur 修饰符，本扫描清残留。
    func sweepSettledEntranceBlurFilters() {
        hostingView.removeSettledEntranceBlurFilters()
    }
}

/// 设置窗材质底：随窗口有效外观分支——深色走 HUD 深玻璃（深色观感），
/// 浅色走 menu 近白毛玻璃（正规浅色窗底）。外观切换经
/// viewDidChangeEffectiveAppearance 即时换材质。深浅判别复用
/// AirLaneSettingsView 侧的 NSAppearance.matchesDarkAppearance。
@MainActor
private final class AirLaneSettingsMaterialView: NSVisualEffectView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyMaterial(for: effectiveAppearance)
    }

    func applyMaterial(for appearance: NSAppearance) {
        material = appearance.matchesDarkAppearance ? .hudWindow : .menu
    }
}

/// 特效关态的纯色窗底层（非 26 分支与毛玻璃互斥同位）：draw 时解析
/// NSColor.windowBackgroundColor（动态色，浅深随系统外观自动），外观
/// 切换重渲——零跨窗采样、零模糊合成，纯平绘制成本。
@MainActor
private final class AirLaneSettingsFlatBackdropView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
private final class AirLaneSettingsGlassContainer {
    private let containerView: NSView
    private let materialView: NSView
    /// 非 26 分支的纯色窗底层（26 无——系统玻璃材质不受特效开关作用，
    /// 26 无 Intel 机型）：与毛玻璃同位互斥显隐，特效关态呈现（BOSS
    /// 定档：毛玻璃属特效范畴，关态即关——NSVisualEffectView
    /// .behindWindow 全窗跨窗采样在 Intel 核显上成倍放大）。
    private let flatBackdropView: NSView?
    private let foregroundView: NSView
    let usesWindowLevelBackgroundBlur: Bool

    var rootView: NSView {
        containerView
    }

    init() {
        let containerView = NSView(frame: .zero)
        let foregroundView = NSView(frame: .zero)

        let systemMajorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        if #available(macOS 26.0, *), systemMajorVersion == 26 {
            let glassView = NSGlassEffectView()
            glassView.style = .regular
            glassView.cornerRadius = 18
            glassView.tintColor = nil
            glassView.wantsLayer = true
            materialView = glassView
            flatBackdropView = nil
            usesWindowLevelBackgroundBlur = false
        } else {
            let visualEffectView = AirLaneSettingsMaterialView()
            visualEffectView.blendingMode = .behindWindow
            visualEffectView.state = .active
            visualEffectView.isEmphasized = false
            visualEffectView.wantsLayer = true
            visualEffectView.applyMaterial(for: visualEffectView.effectiveAppearance)
            materialView = visualEffectView
            flatBackdropView = AirLaneSettingsFlatBackdropView()
            usesWindowLevelBackgroundBlur = true
        }

        self.containerView = containerView
        self.foregroundView = foregroundView

        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.clear.cgColor
        containerView.layer?.isOpaque = false

        if let flatBackdropView {
            flatBackdropView.translatesAutoresizingMaskIntoConstraints = false
            containerView.addSubview(flatBackdropView)
        }
        materialView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(materialView)

        foregroundView.translatesAutoresizingMaskIntoConstraints = false
        foregroundView.wantsLayer = true
        foregroundView.layer?.backgroundColor = NSColor.clear.cgColor
        foregroundView.layer?.isOpaque = false
        containerView.addSubview(foregroundView, positioned: .above, relativeTo: materialView)

        NSLayoutConstraint.activate([
            materialView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            materialView.topAnchor.constraint(equalTo: containerView.topAnchor),
            materialView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            materialView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            foregroundView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            foregroundView.topAnchor.constraint(equalTo: containerView.topAnchor),
            foregroundView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            foregroundView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])
        if let flatBackdropView {
            NSLayoutConstraint.activate([
                flatBackdropView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                flatBackdropView.topAnchor.constraint(equalTo: containerView.topAnchor),
                flatBackdropView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                flatBackdropView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            ])
        }

        // 构造按当前生效值初始化显隐（开窗/切换重估点在控制器的
        // configureWindowBackgroundBlurIfNeeded）。
        applyVisualEffectsMaterial(
            effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue,
            debugForceFlat: AirLaneSettingsDebugForcingKeys.windowMaterialFlat
        )
    }

    func installContentView(_ contentView: NSView) {
        contentView.translatesAutoresizingMaskIntoConstraints = false
        foregroundView.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: foregroundView.leadingAnchor),
            contentView.topAnchor.constraint(equalTo: foregroundView.topAnchor),
            contentView.trailingAnchor.constraint(equalTo: foregroundView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: foregroundView.bottomAnchor),
        ])
    }

    /// 特效开关驱动的窗底材质重估（开窗/切换共用，控制器
    /// configureWindowBackgroundBlurIfNeeded 收口调用）：开态毛玻璃、
    /// 关态纯色窗底互斥显隐（隐藏视图零采样零合成成本）；判别键
    /// forceFlat 强制纯平（B 形态定位）。26 分支无纯色层不重估。
    func applyVisualEffectsMaterial(effectsEnabled: Bool, debugForceFlat: Bool) {
        guard let flatBackdropView else { return }
        let useFlat = !effectsEnabled || debugForceFlat
        flatBackdropView.isHidden = !useFlat
        materialView.isHidden = useFlat
    }

    func useWindowLevelBackgroundBlur() {
        guard let visualEffectView = materialView as? NSVisualEffectView else { return }
        visualEffectView.blendingMode = .withinWindow
    }

    /// 窗级背景 blur 复位（特效关闭）：blendingMode 回 .behindWindow
    /// （非 26 分支的原生形态），视觉退回标准毛玻璃材质。
    func resetWindowLevelBackgroundBlur() {
        guard let visualEffectView = materialView as? NSVisualEffectView else { return }
        visualEffectView.blendingMode = .behindWindow
    }
}

@MainActor
private enum AirLaneWindowBackgroundBlur {
    private typealias DefaultConnectionFunction = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias SetBlurFunction = @convention(c) (
        UnsafeMutableRawPointer?,
        Int,
        Int32
    ) -> Int32

    private struct Functions {
        let defaultConnection: DefaultConnectionFunction
        let setBlur: SetBlurFunction
    }

    private static let functions: Functions? = {
        let frameworkPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let handle = dlopen(frameworkPath, RTLD_LAZY | RTLD_LOCAL),
              let defaultConnectionSymbol = dlsym(handle, "CGSDefaultConnectionForThread"),
              let setBlurSymbol = dlsym(handle, "CGSSetWindowBackgroundBlurRadius") else {
            return nil
        }

        return Functions(
            defaultConnection: unsafeBitCast(
                defaultConnectionSymbol,
                to: DefaultConnectionFunction.self
            ),
            setBlur: unsafeBitCast(
                setBlurSymbol,
                to: SetBlurFunction.self
            )
        )
    }()

    static func apply(to window: NSWindow, radius: Int32) -> Bool {
        guard let functions,
              let connection = functions.defaultConnection() else {
            return false
        }

        return functions.setBlur(connection, window.windowNumber, radius) == 0
    }
}

/// settled 入场滤镜剔除（纯函数面）：设置窗合成树中入场动画终态遗留
/// gaussianBlur 的识别与数组剔除。识别判据=「gaussianBlur」描述 +
/// inputRadius ∈ (0, 0.01]（进行中动画半径 > 0.01 不误删，滚动中
/// settle 与新入场交错时只摘已终滤镜）；置 0 半径但保留对象的形态
/// 仍让滤镜参与每个合成周期（Intel 核显逐帧 churn），剔除后零挂树。
/// internal static 形态供 CALayer 构造回归。
enum AirLaneSettingsEntranceFilterSweep {
    /// 从根 layer 递归扫全树：命中 settled gaussianBlur 的 filters 数组
    /// 按剔除结果重写，返回全树剔除计数。
    static func sweepLayerHierarchyRemovingSettledEntranceFilters(_ rootLayer: CALayer) -> Int {
        var removedCount = 0

        func visit(_ currentLayer: CALayer) {
            if let filters = currentLayer.filters, !filters.isEmpty {
                let sweep = removingSettledEntranceFilters(from: filters)
                if sweep.removedCount > 0 {
                    currentLayer.filters = sweep.remaining
                    removedCount += sweep.removedCount
                }
            }
            currentLayer.sublayers?.forEach(visit)
        }

        visit(rootLayer)
        return removedCount
    }

    /// 单个数组的 settled 滤镜剔除（纯函数）：从数组移除该对象、保留
    /// 非入场滤镜；未命中时原数组原样返回（不产生新数组身份）。
    static func removingSettledEntranceFilters(
        from filters: [Any]
    ) -> (remaining: [Any]?, removedCount: Int) {
        guard !filters.isEmpty else { return (nil, 0) }

        var remaining: [Any] = []
        var removedCount = 0
        for filter in filters {
            if isSettledEntranceFilter(filter) {
                removedCount += 1
                continue
            }
            remaining.append(filter)
        }
        guard removedCount > 0 else { return (filters, 0) }
        return (remaining, removedCount)
    }

    private static func isSettledEntranceFilter(_ filter: Any) -> Bool {
        guard String(describing: filter) == "gaussianBlur",
              let filterObject = filter as? NSObject,
              let radius = filterObject.value(forKey: "inputRadius") as? NSNumber else {
            return false
        }
        return radius.doubleValue > 0 && radius.doubleValue <= 0.01
    }
}

private final class AirLaneSettingsHostingView<Content: View>: NSHostingView<Content> {
    private let zeroSafeAreaLayoutGuide = NSLayoutGuide()

    required init(rootView: Content) {
        super.init(rootView: rootView)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        addLayoutGuide(zeroSafeAreaLayoutGuide)
        NSLayoutConstraint.activate([
            zeroSafeAreaLayoutGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            zeroSafeAreaLayoutGuide.topAnchor.constraint(equalTo: topAnchor),
            zeroSafeAreaLayoutGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
            zeroSafeAreaLayoutGuide.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    func removeSettledEntranceBlurFilters() {
        guard let layer else { return }

        var removedCount = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        removedCount = AirLaneSettingsEntranceFilterSweep
            .sweepLayerHierarchyRemovingSettledEntranceFilters(layer)
        CATransaction.commit()

        if removedCount > 0 {
            // 语义钉死（老M 复测 R2 口径）：剔除后 settled 滤镜零挂树，
            // 后续 sweep 只剔新入场的 settled——每次页切换恰一笔
            // removed N（N>0）；幂等置零式中和的重复计数（单程数十笔）
            // 不再出现。日志词为「removed」（非「neutralized」），且特
            // 效关闭态（Intel 智能默认关）无入场动画即无 settle 通知、
            // 本扫描不触发——0 笔在该态是设计行为，复测须在特效开启
            // 态按 removed 计数对表。
            NSLog(
                "AirLane settings compositor: removed %d settled entrance blur filters",
                removedCount
            )
        }
    }

    func setSettledRasterizationEnabled(_ isEnabled: Bool, scale: CGFloat) {
        guard let layer else { return }
        layer.shouldRasterize = isEnabled
        layer.rasterizationScale = max(scale, 1)
        // 栅格化置位点统一打目标值（R3 复测口径）：事件上下文由调用侧
        // 语义承载（开窗首帧栅格/live 动画期/换页 live 串/settle 与静
        // 默恢复），本行即目标值序列的单源观测点。
        NSLog(
            "AirLane settings compositor: settled rasterization -> %@",
            isEnabled ? "true" : "false"
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool {
        false
    }

    override var safeAreaRect: NSRect {
        bounds
    }

    override var safeAreaInsets: NSEdgeInsets {
        .init()
    }

    override var safeAreaLayoutGuide: NSLayoutGuide {
        zeroSafeAreaLayoutGuide
    }
}
