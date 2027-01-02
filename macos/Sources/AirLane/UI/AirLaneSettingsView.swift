import AppKit
import AirLaneConsoleSupport
import AirLaneRuntimeCore
import SwiftUI

private typealias AirLaneState<Value> = SwiftUI.State<Value>

private enum AirLaneSettingsMetrics {
    static let cardCornerRadius: CGFloat = 12
    static let cardContentInset: CGFloat = 14
    static let transferRowSpacing: CGFloat = 8
    static let transferViewportHeightRatio: CGFloat = 0.40
    static let transferViewportMinimumHeight: CGFloat = 180
    static let transferViewportMaximumHeight: CGFloat = 320
    static let transferViewportMinimumCap: CGFloat = 240
    static let transferEstimatedRowHeight: CGFloat = 78
    static let transferRowEntranceOffset: CGFloat = 6
    static let transferRowEntranceMaximumBlur: CGFloat = 3
    static let transferRowEntranceDuration: TimeInterval = 0.68
    static let transferRowEntranceStaggerMilliseconds = 50
    static let transferRowEntranceMaximumStaggerIndex = 3
    static let transferRowEntranceInitialOpacity = 0.18
    static let transferInitialPageEntrancePhaseDuration: TimeInterval = 1.65
    static let actionCornerRadius: CGFloat = 7
    static let pageEntranceOffset: CGFloat = 14
    static let pageEntranceDuration: TimeInterval = 0.78
    static let pageEntranceBounce = 0.10
    static let pageEntranceMaximumBlur: CGFloat = 6
    static let pageEntranceRevealFraction: CGFloat = 0.38
    static let pageEntranceSurfaceOffset: CGFloat = 8
    static let pageEntranceSurfaceDuration: TimeInterval = 0.72
    static let pageEntranceSurfaceBounce = 0.05
    static let pageEntranceStaggerMilliseconds = 78
    static let pageEntranceMaximumStaggerIndex = 28
    static let pageTransitionTriggerDuration: TimeInterval = 0.001
}

extension NSAppearance {
    /// 深色系外观判别（结果按 name rawValue 键缓存）：canonical 主族
    /// bestMatch（darkAqua 对照 aqua）命中 darkAqua 记深（标准深色与
    /// vibrantDark 族均由主族命中）；accessibility/highContrast/
    /// increaseContrast 系深色变体与 legacy 名不进主族对照，按外观名
    /// 含 "Dark" 记深。两段合计覆盖全部深色变体，浅色族两段均不命中。
    /// bestMatch 是跨 objc 桥的外观探测且深色渲染链高频调用（Ink 动
    /// 态墨色逐视图解析、材质子类外观切换），同名外观判别结果恒定，
    /// 进程生命周期缓存安全（appearance 的 name 即结果键）。
    var matchesDarkAppearance: Bool {
        NSAppearanceDarkMatchCache.shared.matchesDark(for: self)
    }
}

/// matchesDarkAppearance 判别结果缓存（锁保护，跨线程可安全访问：
/// NSColor 动态 resolver 的渲染解析可能脱离主线程）。
private final class NSAppearanceDarkMatchCache: @unchecked Sendable {
    static let shared = NSAppearanceDarkMatchCache()

    private var cache: [String: Bool] = [:]
    private let lock = NSLock()

    func matchesDark(for appearance: NSAppearance) -> Bool {
        let key = appearance.name.rawValue
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let matches = Self.evaluateDarkMatch(for: appearance)
        lock.lock()
        cache[key] = matches
        lock.unlock()
        return matches
    }

    private static func evaluateDarkMatch(for appearance: NSAppearance) -> Bool {
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua { return true }
        return appearance.name.rawValue.contains("Dark")
    }
}

/// 设置窗自适应墨色：浅色模式渲染黑、深色模式渲染白，浓度按模式独立
/// 定档——浅色呈正规浅色窗层次（深字压近白玻璃面），深色保持白调玻璃
/// 观感。动态分支随窗口有效外观解析，系统外观切换即时重渲。
private enum AirLaneSettingsInk {
    static func shade(light: Double, dark: Double) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.matchesDarkAppearance
                    ? NSColor(white: 1, alpha: dark)
                    : NSColor(white: 0, alpha: light)
            }
        )
    }
}

private enum AirLaneSettingsTextTone {
    /// 次级文本：浅色黑 60%（对浅色玻璃面实测约 5.2:1 以上），深色
    /// 白 60%（深色观感不变）。
    static let secondary = AirLaneSettingsInk.shade(light: 0.60, dark: 0.60)
}

private enum AirLaneSettingsCategory: String, CaseIterable, Identifiable {
    case status
    case devices
    case transfers
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .status:
            return "Status"
        case .devices:
            return "Devices"
        case .transfers:
            return "Transfers"
        case .settings:
            return "Settings"
        }
    }

    var subtitle: String {
        switch self {
        case .status:
            return "Runtime health, automation, and diagnostics."
        case .devices:
            return "Current target, nearby devices, and discovery."
        case .transfers:
            return "Send and receive activity, progress, and history."
        case .settings:
            return "Automation, receiving, network, diagnostics, and identity."
        }
    }

    var symbol: String {
        switch self {
        case .status:
            return "waveform.path.ecg"
        case .devices:
            return "macbook.and.iphone"
        case .transfers:
            return "arrow.left.arrow.right"
        case .settings:
            return "gearshape"
        }
    }
}

private enum AirLaneTransferHistoryFilter: String, CaseIterable, Identifiable {
    case outgoing = "Send"
    case incoming = "Receive"

    var id: String { rawValue }
    var direction: String { self == .outgoing ? "outgoing" : "incoming" }
    var symbolName: String { self == .outgoing ? "arrow.up" : "arrow.down" }
}

private enum AirLaneSettingsPageSection: String, Identifiable {
    case statusOverview
    case statusHealth
    case statusRecentActivity
    case devicesCurrentTarget
    case devicesLAN
    case devicesManual
    case transfersMode
    case transfersActivity
    case transfersQueue
    case transfersOptions
    case settingsAutomation
    case settingsReceiving
    case settingsTrustedDevices
    case settingsWebShare
    case settingsNetwork
    case settingsHistory
    case settingsUpdates
    case settingsDiagnostics
    case settingsDiagnosticTools
    case settingsLogs
    case settingsIdentity
    case settingsAbout

    var id: String { rawValue }

    var order: Int {
        switch self {
        case .statusOverview, .devicesCurrentTarget, .transfersMode, .settingsAutomation:
            return 2
        case .statusHealth, .devicesLAN, .transfersActivity:
            return 4
        case .settingsReceiving:
            return 6
        case .transfersQueue:
            return 7
        case .devicesManual:
            return 9
        case .settingsTrustedDevices, .transfersOptions:
            return 10
        case .statusRecentActivity:
            return 11
        case .settingsWebShare:
            return 12
        case .settingsNetwork:
            return 14
        case .settingsHistory:
            return 17
        case .settingsUpdates:
            return 19
        case .settingsDiagnostics:
            return 23
        case .settingsDiagnosticTools:
            return 26
        case .settingsLogs:
            return 28
        case .settingsIdentity:
            return 30
        case .settingsAbout:
            return 32
        }
    }
}

struct AirLaneSettingsView: View {
    private let edgeBlurHeight: CGFloat = 54
    private let topEdgeBlurHeight: CGFloat = 76
    private let edgeBlurSidebarOffset: CGFloat = 236
    private var sidebarContentTopInset: CGFloat { topEdgeBlurHeight + 8 }
    private var detailContentTopInset: CGFloat { topEdgeBlurHeight - 2 }

    @ObservedObject var store: AirLaneSettingsStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("airlane.console.selectedCategory.v2")
    private var selectedCategoryRawValue = AirLaneSettingsCategory.status.rawValue
    @AppStorage(AirLaneLocalization.preferenceKey)
    private var languageCode = AirLaneLocalization.defaultLanguage.rawValue
    @AppStorage(AirLaneAppearance.preferenceKey)
    private var appearanceModeRaw = AirLaneAppearance.defaultMode.rawValue

    @AirLaneState private var transferHistoryFilter = AirLaneTransferHistoryFilter.outgoing
    /// transfersActivity 检索态（三开关+时间范围+排序；方向由 Send/Receive
    /// tab 承载，本态恒 nil）：过滤在视图层对快照条目即时执行——同构于
    /// Windows HistoryPage 对已取条目的页内过滤，单一 HistoryFilter 纯
    /// 函数双端共享。
    @AirLaneState private var historySearch = HistoryFilter()
    @AirLaneState private var selectedTransferID: String?
    @AirLaneState private var quickLookAnchorRegistry = AirLaneQuickLookAnchorRegistry()
    @AirLaneState private var webShareQrURL: String?

    private var snapshot: AirLaneSettingsSnapshot {
        store.snapshot
    }

    private var selectedCategory: AirLaneSettingsCategory {
        AirLaneSettingsCategory(rawValue: selectedCategoryRawValue) ?? .status
    }

    private var primaryDiagnostics: [AirLaneDiagnosticSummary] {
        let preferredOrder = ["network", "receiver", "storage"]
        return preferredOrder.compactMap { id in
            snapshot.diagnostics.first { $0.id == id }
        }
    }

    /// 诊断行动作只在快照里带身份，执行闭包统一在这里经 store.actions
    /// 接线（与既有行组件收 action 闭包的模式一致），新增动作走同一 switch。
    private func diagnosticRowAction(_ diagnostic: AirLaneDiagnosticSummary) -> (title: String, run: () -> Void)? {
        switch diagnostic.action {
        case .openNotificationSystemSettings:
            return (AirLaneLocalization.localized("Open System Settings"), { store.actions.openNotificationSystemSettings() })
        case nil:
            return nil
        }
    }

    private var selectedActiveTransfers: [AirLaneTransferSummary] {
        snapshot.activeTransfers.filter { $0.direction == transferHistoryFilter.direction }
    }

    private var selectedTransferHistory: [AirLaneTransferSummary] {
        transferHistoryFilter == .outgoing ? snapshot.sentHistory : snapshot.receivedHistory
    }

    private var selectedTransferActivity: [AirLaneTransferSummary] {
        // 活动传输与历史统一走 HistoryFilter（同一纯函数语义）：默认过滤
        // 器等价于原先的 startedAt 降序（外加 ID 稳定次序），检索激活后
        // 对两段条目一致收窄；非法正则返回空集并经面板内联提示呈现。
        historySearch.applied(
            to: selectedActiveTransfers + selectedTransferHistory,
            today: Date()
        ).entries
    }

    private var transferContentEntranceID: String {
        "\(AirLaneSettingsCategory.transfers.rawValue).\(transferHistoryFilter.rawValue)"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 210)
                .background(SettingsSidebarBackground())
                .overlay(alignment: .trailing) {
                    SettingsSidebarEdgeFade()
                        .frame(width: 18)
                        .allowsHitTesting(false)
                }

            SettingsSidebarSeparator()
                .frame(width: 26)

            detail
        }
        // 特效开关根注入（单点）：快照 effectsEnabled（门面 effectiveValue
        // 经 main.swift 装配）进环境树，environment 值变化驱动全树重估——
        // 装饰 blur 的 @ViewBuilder 分支与入场宿主判式同步生效。取值形
        // 态与 accessibilityReduceMotion 同构，75 处入场调用点零签名变更。
        .environment(\.airLaneEffectsEnabled, snapshot.effectsEnabled)
        .background(WindowDragSurface())
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(minWidth: 800, minHeight: 520)
        .id("airlane-settings-language|\(languageCode)")
        .overlay(alignment: .top) {
            edgeFadeOverlay(
                direction: .top,
                height: topEdgeBlurHeight,
                sidebarOffset: 0
            )
        }
        .overlay(alignment: .bottom) {
            edgeFadeOverlay(
                direction: .bottom,
                height: edgeBlurHeight,
                sidebarOffset: edgeBlurSidebarOffset
            )
        }
        .sheet(isPresented: Binding(
            get: { webShareQrURL != nil },
            set: { presented in
                if !presented { webShareQrURL = nil }
            }
        )) {
            if let webShareQrURL {
                SettingsWebShareQrPanel(url: webShareQrURL)
            }
        }
        .sheet(isPresented: Binding(
            get: { snapshot.isDiagnosticsResultPresented },
            set: { presented in
                if !presented { store.actions.dismissDiagnosticsResult() }
            }
        )) {
            // 诊断结果 sheet 挂根视图：不随 category 切换消失，任何 tab
            // 下都在设置窗内模态呈现；关闭（按钮/系统手势）统一走
            // dismissDiagnosticsResult action 回写呈现位。
            SettingsDiagnosticsResultPanel(
                diagnostics: snapshot.diagnostics,
                diagnosticsUpdatedAt: snapshot.diagnosticsUpdatedAt,
                isDiagnosticsRunning: snapshot.isDiagnosticsRunning,
                dismissAction: { store.actions.dismissDiagnosticsResult() }
            )
        }
    }

    private func edgeFadeOverlay(
        direction: SettingsEdgeFadeDirection,
        height: CGFloat,
        sidebarOffset: CGFloat
    ) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: sidebarOffset)

            SettingsEdgeFade(direction: direction)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }

    private var sidebar: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 2) {
                        AirLaneText("AirLane")
                            .font(.title3)
                            .fontWeight(.semibold)
                        AirLaneText("Console")
                            .font(.caption)
                            .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(AirLaneSettingsCategory.allCases) { category in
                            Button {
                                selectCategory(category)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: category.symbol)
                                        .frame(width: 16)
                                        .foregroundStyle(Color(nsColor: .systemBlue))
                                    AirLaneText(category.title)
                                        .font(.system(size: 13, weight: .medium))
                                    Spacer()
                                }
                            }
                            .buttonStyle(SettingsSidebarButtonStyle(isSelected: selectedCategory == category))
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.top, sidebarContentTopInset)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
        }
    }

    private var detail: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if store.isWindowPresented {
                        VStack(alignment: .leading, spacing: 4) {
                            AirLaneText(selectedCategory.title)
                                .font(.title2)
                                .fontWeight(.semibold)
                                .settingsPageEntrance(trigger: selectedCategory.rawValue, order: 0)
                            AirLaneText(selectedCategory.subtitle)
                                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .settingsPageEntrance(trigger: selectedCategory.rawValue, order: 1)
                        }

                        pageContent(for: selectedCategory, availableHeight: proxy.size.height)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, detailContentTopInset)
                .padding(.bottom, 34)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
        }
    }

    private var animatedTransferHistoryFilter: Binding<AirLaneTransferHistoryFilter> {
        Binding(
            get: { transferHistoryFilter },
            set: { selectTransferHistoryFilter($0) }
        )
    }

    private func pageContent(
        for category: AirLaneSettingsCategory,
        availableHeight: CGFloat
    ) -> some View {
        let sections = pageSections(for: category)

        return VStack(alignment: .leading, spacing: 0) {
            // 槽位按节动态计数：节定义（settings 页 12 节）与固定槽常量
            // （11）失配会让末位 About 节永不渲染——按 sections 数量驱动
            // 消除常量槽，任何节增删即时反映。
            ForEach(sections.indices, id: \.self) { slot in
                let section = sections[slot]
                let trigger = sectionEntranceTrigger(for: section, category: category)
                let rowStartOrder = section == .transfersMode
                    ? section.order
                    : section.order + 2

                SettingsAnimatedCard(
                    title: pageSectionTitle(section),
                    trigger: "\(trigger)|section=\(section.id)",
                    order: section.order,
                    usesCardBackground: section != .transfersMode,
                    headerAccessory: {
                        pageSectionHeaderAccessory(section)
                    },
                    content: {
                        pageSectionRows(
                            section,
                            trigger: trigger,
                            startOrder: rowStartOrder,
                            availableHeight: availableHeight
                        )
                    }
                )
                .padding(.top, slot == 0 ? 0 : 14)
            }
        }
        .onAppear {
            if category == .transfers {
                reconcileTransferSelection()
            }
        }
        .settingsOnChange(of: category) { _, newCategory in
            if newCategory == .transfers {
                reconcileTransferSelection()
            }
        }
        .settingsOnChange(of: transferHistoryFilter) { _, _ in
            selectedTransferID = selectedTransferActivity.first?.id
        }
        .settingsOnChange(of: selectedTransferActivity.map(\.id)) { _, _ in
            reconcileTransferSelection()
        }
        .settingsOnChange(of: store.quickLookSelectionID) { _, id in
            guard let id,
                  selectedTransferActivity.contains(where: { $0.id == id }) else { return }
            selectedTransferID = id
        }
    }

    private func pageSections(
        for category: AirLaneSettingsCategory
    ) -> [AirLaneSettingsPageSection] {
        switch category {
        case .status:
            return [
                .statusOverview,
                .statusHealth,
                .statusRecentActivity,
            ]
        case .devices:
            return [.devicesCurrentTarget, .devicesLAN, .devicesManual]
        case .transfers:
            return [.transfersMode, .transfersActivity, .transfersQueue, .transfersOptions]
        case .settings:
            return [
                .settingsAutomation,
                .settingsReceiving,
                .settingsTrustedDevices,
                .settingsWebShare,
                .settingsNetwork,
                .settingsHistory,
                .settingsUpdates,
                .settingsDiagnostics,
                .settingsDiagnosticTools,
                .settingsLogs,
                .settingsIdentity,
                .settingsAbout,
            ]
        }
    }

    private func pageSectionTitle(
        _ section: AirLaneSettingsPageSection
    ) -> String? {
        switch section {
        case .statusOverview:
            return "Status"
        case .statusHealth:
            return "Health"
        case .statusRecentActivity:
            return "Recent Activity"
        case .devicesCurrentTarget:
            return "Current Target"
        case .devicesLAN:
            return "LAN Devices"
        case .devicesManual:
            return "Manual Devices"
        case .transfersMode:
            return nil
        case .transfersActivity:
            return "Activity"
        case .transfersQueue:
            return "Transfer Queue"
        case .transfersOptions:
            return transferHistoryFilter == .outgoing ? "Send Options" : "Receive Options"
        case .settingsAutomation:
            return "General"
        case .settingsReceiving:
            return "Receiving"
        case .settingsTrustedDevices:
            return "Trusted Devices"
        case .settingsWebShare:
            return "Web Share"
        case .settingsNetwork:
            return "Network"
        case .settingsHistory:
            return "History"
        case .settingsUpdates:
            return "Startup"
        case .settingsDiagnostics:
            return "Diagnostics"
        case .settingsDiagnosticTools:
            return "Diagnostic Tools"
        case .settingsLogs:
            return "Logs"
        case .settingsIdentity:
            return "Identity"
        case .settingsAbout:
            return "About"
        }
    }

    private func sectionEntranceTrigger(
        for section: AirLaneSettingsPageSection,
        category: AirLaneSettingsCategory
    ) -> String {
        switch section {
        case .transfersActivity, .transfersQueue, .transfersOptions:
            return transferContentEntranceID
        default:
            return category.rawValue
        }
    }

    @ViewBuilder
    private func pageSectionHeaderAccessory(
        _ section: AirLaneSettingsPageSection
    ) -> some View {
        if section == .devicesLAN {
            SettingsDiscoveryHeaderActions(
                isRefreshing: snapshot.isDiscoveryRefreshing,
                refreshAction: { store.actions.rescan() },
                addByIPAction: { store.actions.addDeviceByIP() },
                broadcastAction: { store.actions.selectBroadcastTarget() }
            )
        }
    }

    private func webShareFileSummary(count: Int, totalBytes: Int64) -> String {
        let size = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return AirLaneLocalization.currentLanguage == .simplifiedChinese
            ? "\(count) 项 · \(size)"
            : "\(count) item\(count == 1 ? "" : "s") · \(size)"
    }

    private func transferViewportHeight(availableHeight: CGFloat) -> CGFloat {
        let maximumHeight = min(
            AirLaneSettingsMetrics.transferViewportMaximumHeight,
            max(
                AirLaneSettingsMetrics.transferViewportMinimumCap,
                availableHeight * AirLaneSettingsMetrics.transferViewportHeightRatio
            )
        )
        let estimatedContentHeight =
            CGFloat(selectedTransferActivity.count) * AirLaneSettingsMetrics.transferEstimatedRowHeight
            + CGFloat(max(0, selectedTransferActivity.count - 1)) * AirLaneSettingsMetrics.transferRowSpacing
            + AirLaneSettingsMetrics.cardContentInset * 2

        return min(
            maximumHeight,
            max(
                AirLaneSettingsMetrics.transferViewportMinimumHeight,
                estimatedContentHeight
            )
        )
    }

    @ViewBuilder
    private func pageSectionRows(
        _ section: AirLaneSettingsPageSection,
        trigger: String,
        startOrder: Int,
        availableHeight: CGFloat
    ) -> some View {
        switch section {
        case .statusOverview:
            SettingsConnectionOverviewRow(
                snapshot: snapshot,
                action: { store.actions.runDiagnostics() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=status-overview",
                order: startOrder
            )

        case .statusHealth:
            let diagnosticCount = primaryDiagnostics.count

            ForEach(Array(primaryDiagnostics.enumerated()), id: \.element.id) { index, diagnostic in
                SettingsDiagnosticRow(
                    diagnostic: diagnostic,
                    action: diagnosticRowAction(diagnostic)
                )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=status-diagnostic-\(diagnostic.id)",
                        order: startOrder + index
                    )
            }

            SettingsToggleRow(
                title: "Clipboard Sync",
                detail: "Sync copied text and images to the current target device.",
                isOn: Binding(
                    get: { snapshot.clipboardSyncEnabled },
                    set: { store.actions.setClipboardSyncEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=status-clipboard",
                order: startOrder + diagnosticCount
            )

            SettingsToggleRow(
                title: "Screenshot Sync",
                detail: "Send new macOS screenshots to one trusted target.",
                isOn: Binding(
                    get: { snapshot.screenshotSyncEnabled },
                    set: { store.actions.setScreenshotSyncEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=status-screenshot",
                order: startOrder + diagnosticCount + 1
            )

        case .statusRecentActivity:
            Group {
                if snapshot.recentActivities.isEmpty {
                    SettingsEmptyStateRow(
                        title: "No recent activity",
                        message: "Discovery, transfers, and diagnostics will appear here."
                    )
                } else {
                    SettingsActivityList(
                        activities: snapshot.recentActivities,
                        maximumVisibleRows: 3
                    )
                }
            }
            .settingsPageEntrance(
                trigger: "\(trigger)|row=status-recent-activity",
                order: startOrder
            )

        case .devicesCurrentTarget:
            SettingsCurrentTargetRow(snapshot: snapshot)
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=current-target",
                    order: startOrder
                )

        case .devicesLAN:
            SettingsDevicesSummaryRow(snapshot: snapshot)
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=lan-summary",
                    order: startOrder
                )

            if !snapshot.deviceMigrationNotice.isEmpty {
                SettingsMigrationNoticeRow(
                    notice: snapshot.deviceMigrationNotice,
                    dismissAction: { store.actions.dismissDeviceMigrationNotice() }
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=lan-migration-notice",
                    order: startOrder + 1
                )
            }

            if snapshot.nearbyDevices.isEmpty {
                SettingsEmptyStateRow(
                    title: "No devices found",
                    message: "Make sure the other device is on the same LAN, then rescan."
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=lan-empty",
                    order: startOrder + 2
                )
            } else {
                ForEach(Array(snapshot.nearbyDevices.enumerated()), id: \.element.id) { index, device in
                    SettingsDeviceRow(
                        device: device,
                        isCompatibilityModeEnabled: snapshot.compatibilityModeEnabled,
                        selectAction: {
                            store.actions.selectDeviceTarget(device.id)
                        },
                        renameAction: { alias in
                            store.actions.setDeviceAlias(device.id, alias)
                        }
                    )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=lan-device-\(device.id)",
                        order: startOrder + index + 2
                    )
                }
            }

        case .devicesManual:
            if snapshot.manualPeers.isEmpty {
                SettingsEmptyStateRow(
                    title: "No manual devices",
                    message: "Direct endpoints appear here."
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=manual-empty",
                    order: startOrder
                )
            } else {
                ForEach(Array(snapshot.manualPeers.enumerated()), id: \.element.id) { index, peer in
                    SettingsManualPeerRow(
                        peer: peer,
                        removeAction: { store.actions.removeManualPeer(peer.id) }
                    )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=manual-peer-\(peer.id)",
                        order: startOrder + index
                    )
                }
            }

            SettingsInlineCommandRow(
                title: "Add Manual Device",
                symbolName: "plus",
                action: { store.actions.addDeviceByIP() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=manual-add",
                order: startOrder + snapshot.manualPeers.count + 1
            )

        case .transfersMode:
            SettingsTransferModeBar(
                filter: animatedTransferHistoryFilter,
                historyCount: selectedTransferHistory.count,
                clearAction: { requestClearSelectedHistory() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=transfer-mode",
                order: startOrder
            )

        case .transfersActivity:
            let unfilteredTransferCount = selectedActiveTransfers.count + selectedTransferHistory.count
            // 检索面板只在有可搜内容或检索已激活时出现——空历史的新装
            // 形态保持原空态呈现，不加噪声。
            if unfilteredTransferCount > 0 || historySearch.isActive {
                SettingsTransferSearchPanel(
                    filter: $historySearch,
                    matchCount: selectedTransferActivity.count,
                    totalCount: unfilteredTransferCount
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=transfer-search",
                    order: startOrder
                )
            }

            if selectedTransferActivity.isEmpty {
                if historySearch.isActive {
                    SettingsTransferSearchEmptyState()
                        .settingsPageEntrance(
                            trigger: "\(trigger)|row=transfer-search-empty",
                            order: startOrder
                        )
                } else {
                    SettingsTransferEmptyState(direction: transferHistoryFilter)
                        .settingsPageEntrance(
                            trigger: "\(trigger)|row=transfer-activity-empty",
                            order: startOrder
                        )
                }
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical) {
                        SettingsEntranceGate(
                            trigger: trigger,
                            spacing: AirLaneSettingsMetrics.transferRowSpacing,
                            activationDelay: TimeInterval(
                                startOrder * AirLaneSettingsMetrics.pageEntranceStaggerMilliseconds
                            ) / 1_000
                        ) { usesInitialPageEntrance in
                            ForEach(
                                Array(selectedTransferActivity.enumerated()),
                                id: \.element.id
                            ) { index, transfer in
                                let orderedIDs = selectedTransferActivity.map(\.id)
                                SettingsTransferRow(
                                    transfer: transfer,
                                    isSelected: selectedTransferID == transfer.id,
                                    quickLookAnchor: quickLookAnchorRegistry.anchor(for: transfer.id),
                                    selectAction: { selectedTransferID = transfer.id },
                                    previewAction: {
                                        store.actions.previewTransfer(
                                            transfer.id,
                                            orderedIDs,
                                            quickLookAnchorRegistry.anchors(for: orderedIDs)
                                        )
                                    },
                                    cancelAction: { store.actions.cancelTransfer(transfer.id) },
                                    retryAction: { store.actions.retryTransfer(transfer.id) },
                                    revealAction: { store.actions.revealTransfer(transfer.id) },
                                    shareAction: { store.actions.shareTransfer(transfer.id) },
                                    deleteAction: { store.actions.deleteHistory(transfer.id) }
                                )
                                .settingsTransferRowEntrance(
                                    trigger: "\(trigger)|row=transfer-\(transfer.id)",
                                    index: index,
                                    style: usesInitialPageEntrance ? .page : .incremental
                                )
                                .id(transfer.id)
                            }
                        }
                        .padding(AirLaneSettingsMetrics.cardContentInset)
                    }
                    .frame(height: transferViewportHeight(availableHeight: availableHeight))
                    .scrollContentBackground(.hidden)
                    .settingsOnChange(of: selectedTransferID) { _, id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.16)) {
                            scrollProxy.scrollTo(id)
                        }
                    }
                }
            }

        case .transfersQueue:
            if transferHistoryFilter == .outgoing {
                SettingsTransferActionRow(
                    title: "Choose Files",
                    detail: snapshot.canSendToSelectedTarget
                        ? "Send to \(snapshot.selectedTargetTitle)"
                        : "Choose an online target first",
                    symbolName: "folder.badge.plus",
                    isEnabled: snapshot.canSendToSelectedTarget,
                    action: { store.actions.chooseFilesToSend() }
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=queue-choose-files",
                    order: startOrder
                )

                SettingsTransferActionRow(
                    title: "Nearby Targets",
                    detail: "\(snapshot.selectedTargetTitle) · \(snapshot.discoveredDeviceCount) online",
                    symbolName: snapshot.selectedTargetIsBroadcast
                        ? "square.grid.2x2"
                        : "dot.radiowaves.left.and.right",
                    action: { selectCategory(.devices) }
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=queue-nearby-targets",
                    order: startOrder + 1
                )
            } else {
                SettingsTransferInfoRow(
                    title: "Receive Requests",
                    detail: selectedActiveTransfers.isEmpty
                        ? "No active requests"
                        : "\(selectedActiveTransfers.count) active",
                    symbolName: "tray.and.arrow.down"
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=queue-receive-requests",
                    order: startOrder
                )
            }

        case .transfersOptions:
            if transferHistoryFilter == .outgoing {
                SettingsTransferActionRow(
                    title: "Send Clipboard",
                    detail: "Text or image from the clipboard",
                    symbolName: "clipboard",
                    isEnabled: snapshot.canSendToSelectedTarget,
                    action: { store.actions.sendClipboardNow() }
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=options-send-clipboard",
                    order: startOrder
                )
            } else {
                SettingsReceivePolicyRow(
                    selection: Binding(
                        get: { snapshot.receivePolicy },
                        set: { store.actions.setReceivePolicy($0) }
                    )
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=options-receive-policy",
                    order: startOrder
                )

                SettingsDestinationRow(
                    title: "Files",
                    path: snapshot.downloadDestination,
                    action: { store.actions.selectDownloadDestination() }
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=options-files",
                    order: startOrder + 1
                )

                SettingsDestinationRow(
                    title: "Images & Video",
                    path: snapshot.mediaDestination,
                    action: { store.actions.selectMediaDestination() }
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=options-media",
                    order: startOrder + 2
                )
            }

        case .settingsAutomation:
            SettingsLanguageRow(
                selection: Binding(
                    get: { languageCode },
                    set: { newValue in
                        languageCode = newValue
                        store.actions.setLanguage(newValue)
                    }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=general-language",
                order: startOrder
            )

            SettingsAppearanceRow(
                selection: Binding(
                    get: { appearanceModeRaw },
                    set: { newValue in
                        appearanceModeRaw = newValue
                        store.actions.setAppearance(newValue)
                    }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=general-appearance",
                order: startOrder + 1
            )

            SettingsVisualEffectsRow(
                snapshot: snapshot,
                isOn: Binding(
                    get: { snapshot.effectsEnabled },
                    set: { store.actions.setEffectsEnabled($0) }
                ),
                resetToSmartDefault: { store.actions.resetEffectsToSmartDefault() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=general-effects",
                order: startOrder + 2
            )

            SettingsSilentLaunchRow(
                isOn: Binding(
                    get: { snapshot.silentLaunchEnabled },
                    set: { store.actions.setSilentLaunchEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=general-silent-launch",
                order: startOrder + 3
            )

            SettingsToggleRow(
                title: "Clipboard Sync",
                detail: "Sync copied text and images to the current target device.",
                isOn: Binding(
                    get: { snapshot.clipboardSyncEnabled },
                    set: { store.actions.setClipboardSyncEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=automation-clipboard",
                order: startOrder + 4
            )

            SettingsToggleRow(
                title: "Screenshot Sync",
                detail: "Watch new screenshots and send them to one trusted target.",
                isOn: Binding(
                    get: { snapshot.screenshotSyncEnabled },
                    set: { store.actions.setScreenshotSyncEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=automation-screenshot",
                order: startOrder + 5
            )

            SettingsValueRow(
                title: "Screenshot watcher",
                value: snapshot.screenshotWatcherStatus,
                detail: snapshot.screenshotWatchFolder
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=automation-watcher",
                order: startOrder + 6
            )

            SettingsScreenshotExclusionRow(
                patterns: snapshot.screenshotExcludeNamePatterns,
                commitAction: { store.actions.setScreenshotExcludeNamePatterns($0) }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=automation-screenshot-exclusions",
                order: startOrder + 7
            )

            SettingsToggleRow(
                title: "Operation Log",
                detail: "Write a short entry to the local log for menu, receive, and settings actions.",
                isOn: Binding(
                    get: { snapshot.operationLogEnabled },
                    set: { store.actions.setOperationLogEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=automation-operation-log",
                order: startOrder + 8
            )

        case .settingsReceiving:
            SettingsReceivePolicyRow(
                selection: Binding(
                    get: { snapshot.receivePolicy },
                    set: { store.actions.setReceivePolicy($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-policy",
                order: startOrder
            )

            SettingsToggleRow(
                title: "PIN Protection",
                detail: "Require a PIN before a sender can start an upload. Set a code to activate it.",
                isOn: Binding(
                    get: { snapshot.pinEnabled },
                    set: { store.actions.setPinEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-pin",
                order: startOrder + 1
            )

            SettingsInlineCommandRow(
                title: "Set PIN…",
                symbolName: "key.horizontal",
                action: { store.actions.setPinCode() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-pin-code",
                order: startOrder + 2
            )

            // PIN 行内联状态（强制可见底线，不经通知门控）：存储在库常
            // 态提示；不可读警示接收保护未生效；未设置不加行（开关副题
            // 已引导）。秘密值永不进入本行。
            switch snapshot.receiverPinStatus {
            case .stored:
                SettingsPinStatusRow(
                    text: "PIN stored securely in the keychain.",
                    symbolName: "checkmark.shield",
                    isWarning: false
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=receiving-pin-status",
                    order: startOrder + 3
                )
            case .unavailable:
                SettingsPinStatusRow(
                    text: "PIN storage unavailable. Receiver protection is not active. Enter a PIN to restore it.",
                    symbolName: "exclamationmark.triangle.fill",
                    isWarning: true
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=receiving-pin-status",
                    order: startOrder + 3
                )
            case .notSet:
                EmptyView()
            }

            SettingsToggleRow(
                title: "Notifications",
                detail: "Master switch for the four notification categories below.",
                isOn: Binding(
                    get: { snapshot.notificationsEnabled },
                    set: { store.actions.setNotificationsEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-notifications",
                order: startOrder + 4
            )

            SettingsNotificationCategoryRow(
                title: "Incoming Requests",
                detail: "System notifications for ask-first receive prompts.",
                isMasterEnabled: snapshot.notificationsEnabled,
                isOn: Binding(
                    get: { snapshot.incomingRequestNotificationsEnabled },
                    set: { store.actions.setIncomingRequestNotificationsEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-notifications-incoming",
                order: startOrder + 5
            )

            SettingsNotificationCategoryRow(
                title: "Transfer Results",
                detail: "Completion and failure notices for file transfers.",
                isMasterEnabled: snapshot.notificationsEnabled,
                isOn: Binding(
                    get: { snapshot.transferResultNotificationsEnabled },
                    set: { store.actions.setTransferResultNotificationsEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-notifications-results",
                order: startOrder + 6
            )

            SettingsNotificationCategoryRow(
                title: "Clipboard Sync",
                detail: "Clipboard text and image notices between devices.",
                isMasterEnabled: snapshot.notificationsEnabled,
                isOn: Binding(
                    get: { snapshot.clipboardSyncNotificationsEnabled },
                    set: { store.actions.setClipboardSyncNotificationsEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-notifications-clipboard",
                order: startOrder + 7
            )

            SettingsNotificationCategoryRow(
                title: "Web Share",
                detail: "Web upload completions and web clipboard notices.",
                isMasterEnabled: snapshot.notificationsEnabled,
                isOn: Binding(
                    get: { snapshot.webShareNotificationsEnabled },
                    set: { store.actions.setWebShareNotificationsEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-notifications-web",
                order: startOrder + 8
            )

            if snapshot.notificationAuthorizationDenied {
                SettingsInlineCommandRow(
                    title: "System notification permission is off — open System Settings",
                    symbolName: "bell.slash",
                    action: { store.actions.openNotificationSystemSettings() }
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=receiving-notifications-blocked",
                    order: startOrder + 9
                )
            }

            SettingsDestinationRow(
                title: "Files",
                path: snapshot.downloadDestination,
                action: { store.actions.selectDownloadDestination() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-files",
                order: startOrder + 10
            )

            SettingsDestinationRow(
                title: "Images & Video",
                path: snapshot.mediaDestination,
                action: { store.actions.selectMediaDestination() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=receiving-media",
                order: startOrder + 11
            )

        case .settingsTrustedDevices:
            if snapshot.trustedPeers.isEmpty {
                SettingsEmptyStateRow(
                    title: "No trusted devices",
                    message: "Trust is only needed for unattended receiving and automation."
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=trusted-empty",
                    order: startOrder
                )
            } else {
                ForEach(Array(snapshot.trustedPeers.enumerated()), id: \.element.id) { index, peer in
                    SettingsTrustedPeerRow(
                        peer: peer,
                        revokeAction: { store.actions.revokeTrustedPeer(peer.id) }
                    )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=trusted-peer-\(peer.id)",
                        order: startOrder + index
                    )
                }
            }

            SettingsInlineCommandRow(
                title: "Trust Device…",
                symbolName: "person.badge.shield.checkmark",
                action: { store.actions.trustKnownDevice() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=trusted-add",
                order: startOrder + snapshot.trustedPeers.count + 1
            )

            // Remembered PINs 分区：对端 PIN 的设备级记忆（401 弹窗勾选
            // Remember 产生）管理面——PIN 值永不显示，行内 Clear 删除记
            // 忆（对端再次开 PIN 时回到弹窗流程）；孤儿条目（指纹不在当
            // 前 peers）dim+offline 标注，不做自动清理。存储不可用时显
            // 示状态行禁列清单；存储可用而无记忆显示空态行——分区标题
            // 常驻使任何快照形态（装载前后/清除后）都有稳定视觉锚，不
            // 出现整区消失的状态黑洞。
            SettingsSectionTitleRow(title: "Remembered PINs")
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=remembered-pins-title",
                    order: startOrder + snapshot.trustedPeers.count + 2
                )
            if snapshot.isPeerPinStorageAvailable {
                if snapshot.rememberedPins.isEmpty {
                    SettingsPinStatusRow(
                        text: "No remembered PINs yet. Sending to a PIN-protected peer will offer to remember it.",
                        symbolName: "key.slash",
                        isWarning: false
                    )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=remembered-pins-empty",
                        order: startOrder + snapshot.trustedPeers.count + 3
                    )
                } else {
                    ForEach(
                        Array(snapshot.rememberedPins.enumerated()),
                        id: \.element.id
                    ) { index, entry in
                        SettingsRememberedPinRow(
                            entry: entry,
                            clearAction: { store.actions.clearRememberedPin(entry.id) }
                        )
                        .settingsPageEntrance(
                            trigger: "\(trigger)|row=remembered-pin-\(entry.id)",
                            order: startOrder + snapshot.trustedPeers.count + 3 + index
                        )
                    }
                }
            } else {
                SettingsPinStatusRow(
                    text: "Remembered PIN storage is unavailable. Peers asking for a PIN will prompt again.",
                    symbolName: "exclamationmark.triangle.fill",
                    isWarning: true
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=remembered-pins-unavailable",
                    order: startOrder + snapshot.trustedPeers.count + 3
                )
            }

        case .settingsWebShare:
            SettingsWebShareModeRow(
                summary: snapshot.webShare,
                startShareAction: { store.actions.chooseWebShareFiles() },
                startReceiveAction: { store.actions.startWebReceive() },
                stopAction: { store.actions.stopWebShare() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=webshare-mode",
                order: startOrder
            )

            if let listenError = snapshot.webShare.listenError {
                SettingsWebShareNoticeRow(
                    message: listenError,
                    symbolName: "exclamationmark.triangle.fill"
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=webshare-error",
                    order: startOrder + 1
                )
            }

            if snapshot.webShare.active {
                if snapshot.webShare.isReceive {
                    SettingsValueRow(
                        title: "Receive page",
                        value: "Browsers can upload files here"
                    )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=webshare-receive",
                        order: startOrder + 2
                    )
                } else {
                    SettingsValueRow(
                        title: "Offered files",
                        value: webShareFileSummary(
                            count: snapshot.webShare.fileCount,
                            totalBytes: snapshot.webShare.totalBytes
                        )
                    )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=webshare-files",
                        order: startOrder + 2
                    )
                }

                ForEach(Array(snapshot.webShare.urls.enumerated()), id: \.offset) { index, url in
                    SettingsWebShareLinkRow(
                        url: url,
                        copyAction: { store.actions.copyWebShareLink(url) },
                        showQrAction: { webShareQrURL = url }
                    )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=webshare-link-\(index)",
                        order: startOrder + 3 + index
                    )
                }

                if snapshot.webShare.requests.isEmpty {
                    SettingsEmptyStateRow(
                        title: "No active requests",
                        message: "Browsers that open the link will ask for your approval here."
                    )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=webshare-requests-empty",
                        order: startOrder + 4
                    )
                } else {
                    ForEach(Array(snapshot.webShare.requests.enumerated()), id: \.element.id) { index, request in
                        SettingsWebShareRequestRow(
                            request: request,
                            acceptAction: { store.actions.acceptWebShareRequest(request.id) },
                            declineAction: { store.actions.declineWebShareRequest(request.id) }
                        )
                        .settingsPageEntrance(
                            trigger: "\(trigger)|row=webshare-request-\(request.id)",
                            order: startOrder + 4 + index
                        )
                    }
                }

                SettingsToggleRow(
                    title: "Auto Accept",
                    detail: "Approve browser requests without confirmation.",
                    isOn: Binding(
                        get: { snapshot.webShare.autoAccept },
                        set: { store.actions.setWebShareAutoAccept($0) }
                    )
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=webshare-autoaccept",
                    order: startOrder + 5
                )

                SettingsToggleRow(
                    title: "Require PIN",
                    detail: "Browsers must enter this PIN before downloading or uploading.",
                    isOn: Binding(
                        get: { snapshot.webShare.pin != nil },
                        set: { enabled in
                            if enabled {
                                store.actions.setWebSharePin()
                            } else {
                                store.actions.clearWebSharePin()
                            }
                        }
                    )
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=webshare-pin",
                    order: startOrder + 6
                )

                if let pin = snapshot.webShare.pin {
                    SettingsValueRow(title: "Current PIN", value: pin)
                        .settingsPageEntrance(
                            trigger: "\(trigger)|row=webshare-pin-value",
                            order: startOrder + 7
                        )
                    // 存量迁移提醒（口令启用即常显）：链接含访问令牌，旧
                    // 明文链接不再直接可用（访客需输口令或用新链接）。
                    SettingsWebSharePinNoticeRow()
                        .settingsPageEntrance(
                            trigger: "\(trigger)|row=webshare-pin-notice",
                            order: startOrder + 8
                        )
                }

                SettingsInlineCommandRow(
                    title: snapshot.webShare.pin == nil ? "Set PIN…" : "Change PIN…",
                    symbolName: "key.horizontal",
                    action: { store.actions.setWebSharePin() }
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=webshare-pin-set",
                    order: startOrder + 9
                )
            }

        case .settingsNetwork:
            // 传输监听终态警告行（SettingsWebShareNoticeRow 同构）：
            // 失败态与处置指引（端口占用处置 + 防火墙允许指引）。
            let hasListenErrorRow = snapshot.transferListenError != nil
            let baseOrder = startOrder + (hasListenErrorRow ? 1 : 0)
            if let listenError = snapshot.transferListenError {
                SettingsWebShareNoticeRow(
                    message: listenError,
                    symbolName: "exclamationmark.triangle.fill"
                )
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=network-listen-error",
                    order: startOrder
                )
            }

            SettingsToggleRow(
                title: "Compatibility Mode",
                detail: "Use the simpler HTTP path on tricky networks.",
                isOn: Binding(
                    get: { snapshot.compatibilityModeEnabled },
                    set: { store.actions.setCompatibilityModeEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=network-compatibility",
                order: baseOrder
            )

            SettingsValueRow(title: "Current transport", value: snapshot.protocolLabel)
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=network-transport",
                    order: baseOrder + 1
                )

        case .settingsHistory:
            SettingsHistoryLimitRow(
                value: snapshot.historyLimitPerDirection,
                action: { store.actions.setHistoryLimitPerDirection($0) }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=history-limit",
                order: startOrder
            )

        case .settingsUpdates:
            SettingsToggleRow(
                title: "Launch at login",
                detail: "Start AirLane when you sign in.",
                isOn: Binding(
                    get: { snapshot.launchAtLoginEnabled },
                    set: { store.actions.setLaunchAtLoginEnabled($0) }
                )
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=updates-launch",
                order: startOrder
            )

        case .settingsDiagnostics:
            SettingsValueRow(
                title: "Last diagnostics",
                value: snapshot.diagnosticsUpdatedAt.map {
                    AirLaneRelativeTimeFormatter.label(since: $0)
                } ?? "Not yet run"
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=diagnostics-updated-at",
                order: startOrder
            )

            ForEach(Array(snapshot.diagnostics.enumerated()), id: \.element.id) { index, diagnostic in
                SettingsDiagnosticRow(
                    diagnostic: diagnostic,
                    action: diagnosticRowAction(diagnostic)
                )
                    .settingsPageEntrance(
                        trigger: "\(trigger)|row=diagnostic-\(diagnostic.id)",
                        order: startOrder + 1 + index
                    )
            }

        case .settingsDiagnosticTools:
            SettingsInlineCommandRow(
                title: snapshot.isDiagnosticsRunning ? "Running diagnostics…" : "Run Diagnostics",
                symbolName: "waveform.path.ecg",
                action: { store.actions.runDiagnostics() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=diagnostic-tools-run",
                order: startOrder
            )

            SettingsInlineCommandRow(
                title: "Restart Runtime",
                symbolName: "arrow.triangle.2.circlepath",
                action: { store.actions.restartRuntime() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=diagnostic-tools-restart",
                order: startOrder + 1
            )

            SettingsInlineCommandRow(
                title: "Export Logs",
                symbolName: "square.and.arrow.up",
                action: { store.actions.exportLogs() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=diagnostic-tools-export",
                order: startOrder + 2
            )

        case .settingsLogs:
            SettingsLogTailView(lines: snapshot.logTail)
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=logs-tail",
                    order: startOrder
                )

            SettingsInlineCommandRow(
                title: "Clear Logs",
                symbolName: "trash",
                role: .destructive,
                action: { store.actions.clearLogs() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=logs-clear",
                order: startOrder + 1
            )

        case .settingsIdentity:
            SettingsDeviceNameRow(
                value: snapshot.deviceSelfAlias,
                commitAction: { store.actions.setDeviceSelfAlias($0) }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=identity-device-name",
                order: startOrder
            )

            SettingsValueRow(title: "Fingerprint", value: snapshot.fingerprintSuffix)
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=identity-fingerprint",
                    order: startOrder + 1
                )

            SettingsInlineCommandRow(
                title: "Reset Identity",
                symbolName: "key.slash",
                role: .destructive,
                action: { store.actions.resetIdentity() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=identity-reset",
                order: startOrder + 2
            )

            SettingsInlineCommandRow(
                title: "Clear Devices",
                symbolName: "person.2.slash",
                role: .destructive,
                action: { store.actions.clearDiscoveredDevices() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=identity-clear-devices",
                order: startOrder + 3
            )

        case .settingsAbout:
            SettingsValueRow(title: "Version", value: snapshot.currentVersion)
                .settingsPageEntrance(
                    trigger: "\(trigger)|row=about-version",
                    order: startOrder
                )

            SettingsInlineCommandRow(
                // 上游 AirSend 的 Android 伴生仓（vendored fork 指向来源，非 AirLane 自有仓）
                title: "Open AirSend Repository",
                symbolName: "arrow.up.right.square",
                action: { store.actions.openAndroidRepository() }
            )
            .settingsPageEntrance(
                trigger: "\(trigger)|row=about-repository",
                order: startOrder + 1
            )
        }
    }

    private func selectCategory(_ category: AirLaneSettingsCategory) {
        guard category != selectedCategory else { return }

        // 换页呈现按架构分派（IL4FDE，同特效智能默认
        // AirLaneVisualEffectsPreference #if arch(arm64) 先例）：选中
        // 先落（@AppStorage 持久化 airlane.console.selectedCategory.v2）
        // 恒执行于门外。Intel slice 追发 F3 换页重建窗通知（同步链内
        // 发起重建，旧树来不及渲染新页即销毁；重建的新窗构建时
        // selectedCategoryRawValue 已是新页，直接渲染最终页无闪烁）
        // ——根治老M 机 macOS 13 换页停摆；ARM slice 不发通知走
        // SwiftUI 状态直切（@AppStorage 已落触发重渲染+现有
        // settingsPageEntrance 入场动画）即原生平滑——BOSS 本机 ARM
        // 无停摆不需要重建。
        selectedCategoryRawValue = category.rawValue
#if !arch(arm64)
        NotificationCenter.default.post(
            name: .airLaneSettingsPageWillChange,
            object: nil
        )
#endif
    }

    private func selectTransferHistoryFilter(_ filter: AirLaneTransferHistoryFilter) {
        guard filter != transferHistoryFilter else { return }

        if reduceMotion {
            transferHistoryFilter = filter
            return
        }

        withAnimation(
            .linear(duration: AirLaneSettingsMetrics.pageTransitionTriggerDuration)
        ) {
            transferHistoryFilter = filter
        }
    }

    private func requestClearSelectedHistory() {
        guard !selectedTransferHistory.isEmpty else { return }

        let directionTitle = transferHistoryFilter == .outgoing ? "Sent" : "Received"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AirLaneLocalization.localized("Clear \(directionTitle) History?")
        alert.informativeText = AirLaneLocalization.localized(
            "This removes completed and failed transfer records. Saved files are not deleted."
        )
        alert.addButton(withTitle: AirLaneLocalization.localized("Clear History"))
        alert.addButton(withTitle: AirLaneLocalization.localized("Cancel"))

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.actions.clearHistory(transferHistoryFilter.direction)
    }

    private func reconcileTransferSelection() {
        if let selectedTransferID,
           selectedTransferActivity.contains(where: { $0.id == selectedTransferID }) {
            return
        }
        selectedTransferID = selectedTransferActivity.first?.id
    }

}

private struct WindowDragSurface: View {
    var body: some View {
        // 空白区拖拽版本分叉：15+ 走 WindowDragGesture+allowsWindowActivationEvents
        // （原体验）；13/14 无这两个 15+ API，拖拽退化为 AppKit 空白区拖拽
        // （AirLaneSettingsWindowController 侧 isMovableByWindowBackground = true）。
        if #available(macOS 15, *) {
            dragSurface
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
        } else {
            dragSurface
        }
    }

    private var dragSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

private struct SettingsSidebarSeparator: View {
    @Environment(\.airLaneEffectsEnabled) private var effectsEnabled

    var body: some View {
        ZStack {
            mainLayer
            seamLayer
        }
        .padding(.vertical, 28)
        .compositingGroup()
    }

    /// 装饰 blur 条件挂载（特效开关作用面）：关闭时整个 `.blur` 修饰符
    /// 不上树（CAFilter 零挂载）；不采用 blur(radius: 0) 等效写法——
    /// radius 0 是否仍挂 CAFilter 属运行时未确认项，条件分支不押注。
    @ViewBuilder
    private var mainLayer: some View {
        if effectsEnabled {
            mainGradient
                .blur(radius: 5)
        } else {
            mainGradient
        }
    }

    @ViewBuilder
    private var seamLayer: some View {
        if effectsEnabled {
            seamGradient
                .frame(width: 0.5)
                .offset(x: -4)
                .blur(radius: 1.0)
        } else {
            seamGradient
                .frame(width: 0.5)
                .offset(x: -4)
        }
    }

    private var mainGradient: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.00),
                        .init(
                            color: AirLaneSettingsInk.shade(light: 0.08, dark: 0.018),
                            location: 0.18
                        ),
                        .init(color: .clear, location: 0.46),
                        .init(
                            color: AirLaneSettingsInk.shade(light: 0.04, dark: 0.012),
                            location: 0.66
                        ),
                        .init(color: .clear, location: 1.00),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
    }

    private var seamGradient: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [
                        .clear,
                        AirLaneSettingsInk.shade(light: 0.05, dark: 0.030),
                        AirLaneSettingsInk.shade(light: 0.025, dark: 0.014),
                        .clear,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
    }
}

/// 1% 浓度装饰渐变：两模式下视觉贡献均趋近于零（白压浅底与白压深底
/// 同为不可见档），不参与外观分支，保持单一渐变定义。
private struct SettingsSidebarBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                .white.opacity(0.010),
                .clear,
                .black.opacity(0.010),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// 1% 浓度装饰渐变，视觉贡献趋近于零，不参与外观分支。
private struct SettingsSidebarEdgeFade: View {
    var body: some View {
        LinearGradient(
            colors: [
                .clear,
                .white.opacity(0.010),
                .clear,
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

private enum SettingsEdgeFadeDirection {
    case top
    case bottom
}

private struct SettingsEdgeFade: View {
    let direction: SettingsEdgeFadeDirection

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(
            stops: gradientStops,
            startPoint: .top,
            endPoint: .bottom
        )
        .accessibilityHidden(true)
    }

    private var gradientStops: [Gradient.Stop] {
        switch direction {
        case .top:
            return colorScheme == .dark
                ? [
                    .init(color: .black.opacity(0.18), location: 0.00),
                    .init(color: .black.opacity(0.08), location: 0.36),
                    .init(color: .black.opacity(0.025), location: 0.68),
                    .init(color: .clear, location: 1.00),
                ]
                : [
                    .init(color: .white.opacity(0.42), location: 0.00),
                    .init(color: .white.opacity(0.19), location: 0.36),
                    .init(color: .white.opacity(0.06), location: 0.68),
                    .init(color: .clear, location: 1.00),
                ]
        case .bottom:
            return colorScheme == .dark
                ? [
                    .init(color: .clear, location: 0.00),
                    .init(color: .black.opacity(0.02), location: 0.30),
                    .init(color: .black.opacity(0.07), location: 0.66),
                    .init(color: .black.opacity(0.16), location: 1.00),
                ]
                : [
                    .init(color: .clear, location: 0.00),
                    .init(color: .white.opacity(0.05), location: 0.30),
                    .init(color: .white.opacity(0.16), location: 0.66),
                    .init(color: .white.opacity(0.38), location: 1.00),
                ]
        }
    }
}

private extension View {
    func settingsPageEntrance(trigger: String, order: Int) -> some View {
        SettingsPageEntranceHost(order: order, content: self)
            .id("settings-page-entrance|\(trigger)|\(order)")
    }

    func settingsCardSurfaceEntrance(trigger: String, order: Int) -> some View {
        SettingsCardSurfaceEntranceHost(order: order, content: self)
            .id("settings-card-surface|\(trigger)|\(order)")
    }

    func settingsTransferRowEntrance(
        trigger: String,
        index: Int,
        style: SettingsTransferRowEntranceStyle
    ) -> some View {
        SettingsTransferRowEntranceHost(index: index, style: style, content: self)
            .id("settings-transfer-row|\(trigger)")
    }
}

// MARK: - macOS 13 部署目标兼容封装
// 以下封装统一处理 macOS 14/15+ SwiftUI API 的版本分叉：高版本分支与既有实现
// 完全一致；macOS 13 分支为降级形态，差异与行为等价性见各封装注释。

private extension View {
    /// `onChange(of:_:)` 双参形态（macOS 14+）的 13 兼容封装。
    /// 本文件 6 处调用均未使用 `initial:` 参数（无首帧触发语义），13 单参分支
    /// 同样只在值变化时触发，行为等价；调用点均不读取旧值，13 分支旧值传 nil
    /// （调用点保持 `_,` 占位形态，闭包体原样不动）。
    @ViewBuilder
    func settingsOnChange<Value: Equatable>(
        of value: Value,
        _ action: @escaping (_ oldValue: Value?, _ newValue: Value) -> Void
    ) -> some View {
        if #available(macOS 14, *) {
            onChange(of: value) { oldValue, newValue in
                action(oldValue, newValue)
            }
        } else {
            // macOS 13：单参形态无旧值可用，传 nil（调用点均不读旧值，行为等价）。
            onChange(of: value) { newValue in
                action(nil, newValue)
            }
        }
    }

    /// `focusEffectDisabled()`（macOS 14+）的 13 兼容封装：13 上无此 API，
    /// 退化为系统默认焦点环（传输行预览按钮聚焦时显示默认焦点装饰，
    /// 可用性优先于视觉形态）。
    @ViewBuilder
    func settingsFocusEffectDisabledCompat() -> some View {
        if #available(macOS 14, *) {
            self.focusEffectDisabled()
        } else {
            // macOS 13：无 focusEffectDisabled，焦点环按系统默认形态显示。
            self
        }
    }

    /// `onKeyPress(.space)`（macOS 14+）的 13 兼容封装：13 上无此 API，
    /// 传输行空格预览快捷键降级不可用（点击预览按钮/悬浮等其他入口保留）。
    @ViewBuilder
    func settingsSpacePreviewKeyCompat(_ action: @escaping () -> Void) -> some View {
        if #available(macOS 14, *) {
            self.onKeyPress(.space) {
                action()
                return .handled
            }
        } else {
            // macOS 13：无 onKeyPress，空格预览快捷键不可用（降级预期）。
            self
        }
    }

    /// `onScrollVisibilityChange(threshold:)`（macOS 15+）的 13/14 兼容封装：
    /// 15+ 保持「滚入视口 6% 可见」触发入场动画；13/14 无此 API，退化为
    /// onAppear 即刻触发 true（传输行位于 LazyVStack 内，appear 时机与滚入
    /// 视口接近，入场动画降级可用）。
    @ViewBuilder
    func settingsViewportEntranceCompat(
        _ onVisibilityChange: @escaping (_ isVisible: Bool) -> Void
    ) -> some View {
        if #available(macOS 15, *) {
            self.onScrollVisibilityChange(threshold: 0.06) { isVisible in
                onVisibilityChange(isVisible)
            }
        } else {
            // macOS 13/14：无 onScrollVisibilityChange，onAppear 直接触发入场。
            self.onAppear {
                onVisibilityChange(true)
            }
        }
    }
}

private enum SettingsTransferRowEntranceStyle: Equatable {
    case page
    case incremental
}

private struct SettingsPageEntranceHost<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.airLaneEffectsEnabled) private var effectsEnabled

    let order: Int
    let content: Content

    @AirLaneState private var focusProgress: CGFloat = 0
    @AirLaneState private var motionProgress: CGFloat = 0

    private var delay: TimeInterval {
        let staggerIndex = min(
            max(order, 0),
            AirLaneSettingsMetrics.pageEntranceMaximumStaggerIndex
        )
        return TimeInterval(
            staggerIndex * AirLaneSettingsMetrics.pageEntranceStaggerMilliseconds
        ) / 1_000
    }

    var body: some View {
        // 静态直渲判式：系统减弱动态或特效关闭任一命中——blur 0、进度
        // 直通终值，与原 reduceMotion 分支同构（reduceMotion 优先级高于
        // 特效开关，系统层语义不受开关影响）。
        let isStaticPresentation = reduceMotion || !effectsEnabled
        let focus = isStaticPresentation ? 1 : min(max(focusProgress, 0), 1)
        let motion = isStaticPresentation ? 1 : motionProgress
        let reveal = min(
            1,
            focus / AirLaneSettingsMetrics.pageEntranceRevealFraction
        )

        content
            .opacity(smoothStep(reveal))
            .settingsEntranceBlur(
                enabled: !isStaticPresentation,
                radius: max(
                    0.001,
                    AirLaneSettingsMetrics.pageEntranceMaximumBlur * (1 - focus)
                )
            )
            .offset(y: AirLaneSettingsMetrics.pageEntranceOffset * (1 - motion))
            .task {
                // 入场动画调度判据（SettingsEntranceMotionGate 单源）：
                // reduceMotion 开或特效关即早退——不启动入场动画任务、
                // 不投递 settle 通知（特效关时仍发 settle 会触发无意义
                // 的 settled 滤镜扫描，早退从源头避免）。
                guard SettingsEntranceMotionGate.isEntranceAnimationEnabled(
                    reduceMotion: reduceMotion,
                    effectsEnabled: effectsEnabled
                ) else { return }

                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }

                withAnimation(
                    .timingCurve(
                        0.16,
                        1.0,
                        0.30,
                        1.0,
                        duration: AirLaneSettingsMetrics.pageEntranceDuration
                    )
                    .delay(delay)
                ) {
                    focusProgress = 1
                }

                withAnimation(
                    .spring(
                        duration: AirLaneSettingsMetrics.pageEntranceDuration,
                        bounce: AirLaneSettingsMetrics.pageEntranceBounce
                    )
                    .delay(delay)
                ) {
                    motionProgress = 1
                }

                let settleMilliseconds = Int(
                    ((delay + AirLaneSettingsMetrics.pageEntranceDuration + 0.08) * 1_000)
                        .rounded(.up)
                )
                try? await Task.sleep(for: .milliseconds(settleMilliseconds))
                guard !Task.isCancelled else { return }
                NotificationCenter.default.post(
                    name: .airLaneSettingsEntranceDidSettle,
                    object: nil
                )
            }
    }

    private func smoothStep(_ value: CGFloat) -> CGFloat {
        value * value * (3 - (2 * value))
    }
}

private struct SettingsCardSurfaceEntranceHost<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let order: Int
    let content: Content

    @AirLaneState private var revealProgress: CGFloat = 0
    @AirLaneState private var motionProgress: CGFloat = 0

    private var delay: TimeInterval {
        let staggerIndex = min(
            max(order, 0),
            AirLaneSettingsMetrics.pageEntranceMaximumStaggerIndex
        )
        return TimeInterval(
            staggerIndex * AirLaneSettingsMetrics.pageEntranceStaggerMilliseconds
        ) / 1_000
    }

    var body: some View {
        let reveal = reduceMotion ? 1 : min(max(revealProgress, 0), 1)
        let motion = reduceMotion ? 1 : motionProgress

        content
            .opacity(smoothStep(min(1, reveal / 0.58)))
            .offset(y: AirLaneSettingsMetrics.pageEntranceSurfaceOffset * (1 - motion))
            .task {
                guard !reduceMotion else { return }

                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }

                withAnimation(
                    .timingCurve(
                        0.16,
                        1.0,
                        0.30,
                        1.0,
                        duration: AirLaneSettingsMetrics.pageEntranceSurfaceDuration
                    )
                    .delay(delay)
                ) {
                    revealProgress = 1
                }

                withAnimation(
                    .spring(
                        duration: AirLaneSettingsMetrics.pageEntranceSurfaceDuration,
                        bounce: AirLaneSettingsMetrics.pageEntranceSurfaceBounce
                    )
                    .delay(delay)
                ) {
                    motionProgress = 1
                }
            }
    }

    private func smoothStep(_ value: CGFloat) -> CGFloat {
        value * value * (3 - (2 * value))
    }
}

private struct SettingsTransferRowEntranceHost<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.airLaneEffectsEnabled) private var effectsEnabled

    let index: Int
    let style: SettingsTransferRowEntranceStyle
    let content: Content

    @AirLaneState private var focusProgress: CGFloat = 0
    @AirLaneState private var motionProgress: CGFloat = 0
    @AirLaneState private var hasEnteredViewport = false

    private var delay: TimeInterval {
        let maximumStaggerIndex = style == .page
            ? AirLaneSettingsMetrics.pageEntranceMaximumStaggerIndex
            : AirLaneSettingsMetrics.transferRowEntranceMaximumStaggerIndex
        let staggerIndex = min(
            max(index, 0),
            maximumStaggerIndex
        )
        return TimeInterval(
            staggerIndex * (style == .page
                ? AirLaneSettingsMetrics.pageEntranceStaggerMilliseconds
                : AirLaneSettingsMetrics.transferRowEntranceStaggerMilliseconds)
        ) / 1_000
    }

    var body: some View {
        // 静态直渲判式：系统减弱动态或特效关闭任一命中——blur 0、进度
        // 直通终值（与 SettingsPageEntranceHost 同构）。
        let isStaticPresentation = reduceMotion || !effectsEnabled
        let focus = isStaticPresentation ? 1 : min(max(focusProgress, 0), 1)
        let motion = isStaticPresentation ? 1 : motionProgress
        let revealFraction = style == .page
            ? AirLaneSettingsMetrics.pageEntranceRevealFraction
            : 0.46
        let reveal = smoothStep(min(1, focus / revealFraction))
        let initialOpacity = style == .page
            ? 0
            : AirLaneSettingsMetrics.transferRowEntranceInitialOpacity
        let opacity = reduceMotion
            ? 1
            : initialOpacity + ((1 - initialOpacity) * reveal)
        let maximumBlur = style == .page
            ? AirLaneSettingsMetrics.pageEntranceMaximumBlur
            : AirLaneSettingsMetrics.transferRowEntranceMaximumBlur
        let entranceOffset = style == .page
            ? AirLaneSettingsMetrics.pageEntranceOffset
            : AirLaneSettingsMetrics.transferRowEntranceOffset
        let entranceDuration = style == .page
            ? AirLaneSettingsMetrics.pageEntranceDuration
            : AirLaneSettingsMetrics.transferRowEntranceDuration
        let entranceBounce = style == .page
            ? AirLaneSettingsMetrics.pageEntranceBounce
            : 0.04

        content
            .opacity(opacity)
            .settingsEntranceBlur(
                enabled: !isStaticPresentation,
                radius: max(
                    0.001,
                    maximumBlur * (1 - focus)
                )
            )
            .offset(y: entranceOffset * (1 - motion))
            .settingsViewportEntranceCompat { isVisible in
                guard style == .incremental,
                      isVisible,
                      !hasEnteredViewport else { return }
                hasEnteredViewport = true
            }
            .task(id: style) {
                guard style == .page, !hasEnteredViewport else { return }

                // Initial page rows share the page's creation frame. Waiting for
                // individual scroll-visibility callbacks here would add a second,
                // layout-dependent stagger on top of the standard page stagger.
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    hasEnteredViewport = true
                }
            }
            .task(id: hasEnteredViewport) {
                // 入场动画调度判据（SettingsEntranceMotionGate 单源，与
                // 页入场宿主同构）：reduceMotion 开或特效关即早退，不投
                // 递 settle 通知。
                guard hasEnteredViewport,
                      SettingsEntranceMotionGate.isEntranceAnimationEnabled(
                          reduceMotion: reduceMotion,
                          effectsEnabled: effectsEnabled
                      ) else { return }

                // Keep the initial state on screen for one frame before animating.
                try? await Task.sleep(for: .milliseconds(style == .page ? 16 : 24))
                guard !Task.isCancelled else { return }

                withAnimation(
                    .timingCurve(
                        0.16,
                        1.0,
                        0.30,
                        1.0,
                        duration: entranceDuration
                    )
                    .delay(delay)
                ) {
                    focusProgress = 1
                }

                withAnimation(
                    .spring(
                        duration: entranceDuration,
                        bounce: entranceBounce
                    )
                    .delay(delay)
                ) {
                    motionProgress = 1
                }


                let settleMilliseconds = Int(
                    ((delay + entranceDuration + 0.08) * 1_000)
                        .rounded(.up)
                )
                try? await Task.sleep(for: .milliseconds(settleMilliseconds))
                guard !Task.isCancelled else { return }
                NotificationCenter.default.post(
                    name: .airLaneSettingsEntranceDidSettle,
                    object: nil
                )
            }
    }

    private func smoothStep(_ value: CGFloat) -> CGFloat {
        value * value * (3 - (2 * value))
    }
}

private struct SettingsEntranceGate<Content: View>: View {
    let trigger: String
    let spacing: CGFloat
    let activationDelay: TimeInterval
    let content: (Bool) -> Content

    @AirLaneState private var isPresented = false
    @AirLaneState private var usesInitialPageEntrance = true

    init(
        trigger: String,
        spacing: CGFloat,
        activationDelay: TimeInterval = 0,
        @ViewBuilder content: @escaping (Bool) -> Content
    ) {
        self.trigger = trigger
        self.spacing = spacing
        self.activationDelay = activationDelay
        self.content = content
    }

    var body: some View {
        LazyVStack(spacing: spacing) {
            if isPresented {
                content(usesInitialPageEntrance)
            }
        }
        .task(id: trigger) {
            var resetTransaction = Transaction(animation: nil)
            resetTransaction.disablesAnimations = true
            withTransaction(resetTransaction) {
                isPresented = false
                usesInitialPageEntrance = true
            }

            let activationDelayMilliseconds = max(
                0,
                Int((activationDelay * 1_000).rounded())
            )
            try? await Task.sleep(
                for: .milliseconds(16 + activationDelayMilliseconds)
            )
            guard !Task.isCancelled else { return }

            withAnimation(
                .linear(duration: AirLaneSettingsMetrics.pageTransitionTriggerDuration)
            ) {
                isPresented = true
            }

            try? await Task.sleep(
                for: .seconds(AirLaneSettingsMetrics.transferInitialPageEntrancePhaseDuration)
            )
            guard !Task.isCancelled else { return }

            var settleTransaction = Transaction(animation: nil)
            settleTransaction.disablesAnimations = true
            withTransaction(settleTransaction) {
                usesInitialPageEntrance = false
            }
        }
    }
}

private struct SettingsSidebarButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.primary)
            .symbolRenderingMode(.hierarchical)
            .background {
                shape
                    .fill(background(for: configuration.isPressed))
            }
            .clipShape(shape)
            .contentShape(shape)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.16), value: isSelected)
    }

    private func background(for isPressed: Bool) -> some ShapeStyle {
        if isPressed {
            return AnyShapeStyle(AirLaneSettingsInk.shade(light: 0.055, dark: 0.055))
        }
        if isSelected {
            return AnyShapeStyle(AirLaneSettingsInk.shade(light: 0.065, dark: 0.065))
        }
        return AnyShapeStyle(.clear)
    }
}

private struct SettingsAnimatedCard<Content: View, HeaderAccessory: View>: View {
    let title: String?
    let trigger: String
    let order: Int
    let usesCardBackground: Bool
    let headerAccessory: HeaderAccessory
    let content: Content

    init(
        title: String?,
        trigger: String,
        order: Int,
        usesCardBackground: Bool,
        @ViewBuilder headerAccessory: () -> HeaderAccessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.trigger = trigger
        self.order = order
        self.usesCardBackground = usesCardBackground
        self.headerAccessory = headerAccessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: title == nil ? 0 : 8) {
            if let title {
                HStack(alignment: .center, spacing: 14) {
                    AirLaneText(title.uppercased())
                        .font(.caption)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                        .fixedSize()
                        .settingsPageEntrance(
                            trigger: "\(trigger)|card-title=\(title)",
                            order: order
                        )

                    headerAccessory
                        .settingsPageEntrance(
                            trigger: "\(trigger)|card-accessory=\(title)",
                            order: order + 1
                        )

                    Spacer(minLength: 0)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .background {
                if usesCardBackground {
                    SettingsAnimatedCardSurface()
                        .settingsCardSurfaceEntrance(
                            trigger: "\(trigger)|card-surface=\(title ?? "plain")",
                            order: order + 2
                        )
                }
            }
        }
    }
}

private struct SettingsAnimatedCardSurface: View {
    var body: some View {
        RoundedRectangle(
            cornerRadius: AirLaneSettingsMetrics.cardCornerRadius,
            style: .continuous
        )
        .fill(
            LinearGradient(
                colors: [
                    AirLaneSettingsInk.shade(light: 0.030, dark: 0.030),
                    .black.opacity(0.035),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: AirLaneSettingsMetrics.cardCornerRadius,
                style: .continuous
            )
            .strokeBorder(
                AirLaneSettingsInk.shade(light: 0.10, dark: 0.09),
                lineWidth: 1
            )
        }
    }
}

private struct SettingsDiscoveryHeaderActions: View {
    let isRefreshing: Bool
    let refreshAction: () -> Void
    let addByIPAction: () -> Void
    let broadcastAction: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(
                AirLaneLocalization.localized(isRefreshing ? "Refreshing…" : "Refresh Devices"),
                action: refreshAction
            )
                .buttonStyle(.borderedProminent)
                .disabled(isRefreshing)

            Button(AirLaneLocalization.localized("Add by IP"), action: addByIPAction)
                .buttonStyle(.bordered)

            Button(AirLaneLocalization.localized("Use Broadcast"), action: broadcastAction)
                .buttonStyle(.bordered)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct SettingsHealthStatusRow: View {
    let snapshot: AirLaneSettingsSnapshot
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsGlowIcon(
                symbolName: snapshot.healthTone.connectionSymbolName,
                tint: snapshot.healthTone.tintColor,
                size: 40,
                cornerRadius: 13
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    AirLaneText(snapshot.healthTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    SettingsBadge(title: snapshot.protocolLabel, tone: .neutral)
                }

                AirLaneText(snapshot.healthDetail)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)

                AirLaneText(snapshot.preflightSummary)
                    .font(.caption2)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            Spacer(minLength: 12)

            Button(AirLaneLocalization.localized("Run Diagnostics"), action: action)
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private struct SettingsConnectionOverviewRow: View {
    let snapshot: AirLaneSettingsSnapshot
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 18) {
                statusBlock
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)

                targetBlock
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)

                Button(
                    AirLaneLocalization.localized(
                        snapshot.isDiagnosticsRunning ? "Running diagnostics…" : "Run Diagnostics"
                    ),
                    action: action
                )
                    .buttonStyle(.bordered)
                    .fixedSize()
            }

            HStack(spacing: 8) {
                SettingsMetricChip(title: "Visible", value: "\(snapshot.discoveredDeviceCount)")
                SettingsMetricChip(title: "Remembered", value: "\(snapshot.rememberedDeviceCount)")
                SettingsMetricChip(title: "Transport", value: snapshot.protocolLabel)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var statusBlock: some View {
        HStack(spacing: 12) {
            SettingsGlowIcon(
                symbolName: snapshot.healthTone.connectionSymbolName,
                tint: snapshot.healthTone.tintColor,
                size: 40,
                cornerRadius: 13
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    AirLaneText(snapshot.healthTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    SettingsBadge(title: snapshot.protocolLabel, tone: .neutral)
                }

                AirLaneText(snapshot.healthDetail)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .lineLimit(1)

                AirLaneText(snapshot.preflightSummary)
                    .font(.caption2)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var targetBlock: some View {
        HStack(spacing: 12) {
            SettingsGlowIcon(
                symbolName: snapshot.selectedTargetIsBroadcast ? "square.grid.2x2.fill" : "dot.radiowaves.left.and.right",
                tint: Color(nsColor: .systemBlue),
                size: 40,
                cornerRadius: 13
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    AirLaneText(snapshot.selectedTargetTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    if snapshot.selectedTargetIsBroadcast {
                        SettingsBadge(title: "Broadcast", tone: .neutral)
                    }
                }

                AirLaneText(snapshot.selectedTargetSubtitle)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(1)
            }
        }
    }
}

private struct SettingsGlowIcon: View {
    @Environment(\.airLaneEffectsEnabled) private var effectsEnabled

    let symbolName: String
    let tint: Color
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            tint.opacity(0.15),
                            tint.opacity(0.085),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // 图标底光/光晕的装饰 blur 条件挂载（特效开关作用面）：关闭
            // 时 `.blur` 修饰符整不上树，glow 视觉退化为清晰渐变底。
            if effectsEnabled {
                glowUnderlay
                    .blur(radius: 2.5)
            } else {
                glowUnderlay
            }

            if effectsEnabled {
                underlayIcon
                    .blur(radius: 1.2)
            } else {
                underlayIcon
            }

            Image(systemName: symbolName)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(
                    LinearGradient(
                        colors: [
                            tint.opacity(0.98),
                            tint.opacity(0.72),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .symbolRenderingMode(.monochrome)

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            AirLaneSettingsInk.shade(light: 0.10, dark: 0.035),
                            AirLaneSettingsInk.shade(light: 0.04, dark: 0.012),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.6
                )
        }
        .frame(width: size, height: size)
        .clipped()
        .drawingGroup(opaque: false, colorMode: .nonLinear)
    }

    private var glowUnderlay: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        tint.opacity(0.20),
                        tint.opacity(0.08),
                        .clear,
                    ],
                    center: .center,
                    startRadius: 1,
                    endRadius: size * 0.38
                )
            )
            .frame(width: size * 0.78, height: size * 0.78)
    }

    private var underlayIcon: some View {
        Image(systemName: symbolName)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(tint.opacity(0.42))
            .symbolRenderingMode(.monochrome)
    }
}

private struct SettingsCurrentTargetRow: View {
    let snapshot: AirLaneSettingsSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SettingsGlowIcon(
                    symbolName: snapshot.selectedTargetIsBroadcast ? "square.grid.2x2.fill" : "dot.radiowaves.left.and.right",
                    tint: Color(nsColor: .systemBlue),
                    size: 40,
                    cornerRadius: 13
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        AirLaneText(snapshot.selectedTargetTitle)
                            .font(.system(size: 14, weight: .semibold))

                        if snapshot.selectedTargetIsBroadcast {
                            SettingsBadge(title: "Broadcast", tone: .neutral)
                        }
                    }

                    AirLaneText(snapshot.selectedTargetSubtitle)
                        .font(.caption)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)
            }

            HStack(spacing: 8) {
                SettingsMetricChip(title: "Visible", value: "\(snapshot.nearbyDevices.count)")
                SettingsMetricChip(title: "Remembered", value: "\(snapshot.rememberedDeviceCount)")
                SettingsMetricChip(title: "Transport", value: snapshot.protocolLabel)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private struct SettingsDevicesSummaryRow: View {
    let snapshot: AirLaneSettingsSnapshot

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if snapshot.isDiscoveryRefreshing {
                ProgressView()
                    .controlSize(.small)
                AirLaneText(snapshot.discoveryRefreshSummary)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                AirLaneText(summaryText)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            SettingsMetaChip(title: "Same LAN")
            SettingsMetaChip(title: "\(snapshot.discoveredDeviceCount) live")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.24))
                .frame(height: 1)
        }
    }

    private var summaryText: String {
        let count = snapshot.discoveredDeviceCount
        if count == 0 {
            return "Waiting for other AirLane devices on this LAN."
        }
        if count == 1 {
            return "Showing 1 visible device on the current LAN."
        }
        return "Showing \(count) visible devices on the current LAN."
    }
}

/// 设备名称输入行（Identity 节）：本机自别名——对端在发现宣告与传输
/// 请求中看到的设备名。提交（回车或勾选按钮）即写配置并注入运行服
/// 务；清空即回退电脑名。
private struct SettingsDeviceNameRow: View {
    let value: String
    let commitAction: (String) -> Void

    @AirLaneState private var draft: String?
    @FocusState private var isFieldFocused: Bool

    private var effectiveDraft: Binding<String> {
        Binding(
            get: { draft ?? value },
            set: { draft = $0 }
        )
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlowIcon(
                symbolName: "macbook",
                tint: Color(nsColor: .systemBlue),
                size: 34,
                cornerRadius: 11
            )

            VStack(alignment: .leading, spacing: 3) {
                AirLaneText("Device Name")
                    .font(.system(size: 13, weight: .semibold))
                AirLaneText("The name other devices see when discovering this Mac.")
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            TextField(
                AirLaneLocalization.localized("Device Name"),
                text: effectiveDraft
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .frame(width: 180)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AirLaneSettingsInk.shade(light: 0.07, dark: 0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(AirLaneSettingsInk.shade(light: 0.14, dark: 0.22))
            )
            .focused($isFieldFocused)
            .onSubmit(commit)

            Button(action: commit) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(Color(nsColor: .systemBlue))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(AirLaneLocalization.localized("Save device name"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.22))
                .frame(height: 1)
        }
    }

    private func commit() {
        guard let pendingDraft = draft else { return }
        commitAction(pendingDraft)
        draft = nil
        isFieldFocused = false
    }
}

/// 组键迁移一次性摘要行（devicesLAN 区顶部）：列出迁移中无匹配设备
/// 而丢弃的收藏/多选/历史键；「知道了」清除摘要（重复启动不再呈现）。
private struct SettingsMigrationNoticeRow: View {
    let notice: [String]
    let dismissAction: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsGlowIcon(
                symbolName: "arrow.triangle.2.circlepath",
                tint: Color(nsColor: .systemOrange),
                size: 34,
                cornerRadius: 11
            )

            VStack(alignment: .leading, spacing: 3) {
                AirLaneText("Device settings migrated")
                    .font(.system(size: 13, weight: .semibold))
                AirLaneText(
                    "\(AirLaneLocalization.localized("Device keys with no matching device were discarded:")) \(notice.joined(separator: "; "))"
                )
                .font(.caption)
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(action: dismissAction) {
                AirLaneText("OK")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemBlue))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(AirLaneSettingsInk.shade(light: 0.08, dark: 0.16))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(AirLaneLocalization.localized("Dismiss"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AirLaneSettingsInk.shade(light: 0.05, dark: 0.06))
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.22))
                .frame(height: 1)
        }
    }
}

private struct SettingsDeviceRow: View {
    let device: AirLaneSettingsDeviceSummary
    let isCompatibilityModeEnabled: Bool
    let selectAction: () -> Void
    let renameAction: (String) -> Void

    @AirLaneState private var isRenaming = false
    @AirLaneState private var renameDraft = ""
    @FocusState private var isRenameFieldFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: selectAction) {
                HStack(alignment: .top, spacing: 12) {
                    SettingsGlowIcon(
                        symbolName: iconName,
                        tint: device.isOnline ? Color(nsColor: .systemBlue) : Color(nsColor: .systemGray),
                        size: 40,
                        cornerRadius: 13
                    )

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            if isRenaming {
                                TextField(
                                    AirLaneLocalization.localized("Local alias"),
                                    text: $renameDraft
                                )
                                .textFieldStyle(.plain)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 150)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(AirLaneSettingsInk.shade(light: 0.07, dark: 0.14))
                                )
                                .focused($isRenameFieldFocused)
                                .onSubmit(commitRename)

                                Button(action: commitRename) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 14, weight: .regular))
                                        .foregroundStyle(Color(nsColor: .systemBlue))
                                        .frame(width: 18, height: 18)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(AirLaneLocalization.localized("Save local alias"))

                                Button(action: cancelRename) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14, weight: .regular))
                                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                                        .frame(width: 18, height: 18)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(AirLaneLocalization.localized("Cancel"))
                            } else {
                                AirLaneText(device.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                if device.isSelected {
                                    SettingsBadge(title: "Selected", tone: .accent)
                                }
                                if device.isManual {
                                    SettingsBadge(title: "Manual", tone: .neutral)
                                }
                                if device.localAlias != nil {
                                    SettingsBadge(title: "Renamed", tone: .neutral)
                                }
                            }
                        }

                        AirLaneText("\(device.deviceType) • \(device.model)")
                            .font(.caption)
                            .foregroundStyle(AirLaneSettingsTextTone.secondary)
                            .lineLimit(1)

                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { metadataChips }
                            VStack(alignment: .leading, spacing: 6) { metadataChips }
                        }
                    }

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .trailing, spacing: 7) {
                SettingsBadge(title: device.isOnline ? "Live" : "Offline", tone: .neutral)

                if device.isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color(nsColor: .systemBlue))
                        .frame(width: 18, height: 18)
                        .accessibilityLabel(AirLaneLocalization.localized("Selected target"))
                }

                if !isRenaming {
                    Button(action: beginRename) {
                        Image(systemName: "pencil.circle.fill")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(AirLaneSettingsTextTone.secondary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(AirLaneLocalization.localized("Rename device"))
                }

                AirLaneText("ID \(device.fingerprintSuffix)")
                    .font(.caption2)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }
            .frame(width: 92, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    device.isSelected
                        ? AirLaneSettingsInk.shade(light: 0.05, dark: 0.06)
                        : .clear
                )
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.22))
                .frame(height: 1)
        }
    }

    private var iconName: String {
        switch device.deviceTypeRaw {
        case "mobile":
            return "iphone"
        case "desktop":
            return "desktopcomputer"
        case "tablet":
            return "ipad.landscape"
        case "server", "headless":
            return "externaldrive.fill"
        case "web":
            return "globe"
        default:
            return "display"
        }
    }

    /// 本地别名编辑：草稿预填当前别名（未设别名时为空——placeholder 提
    /// 示对端名）；空串提交即清除别名回退对端名。
    private func beginRename() {
        renameDraft = device.localAlias ?? ""
        isRenaming = true
        isRenameFieldFocused = true
    }

    private func commitRename() {
        renameAction(renameDraft)
        isRenaming = false
        isRenameFieldFocused = false
    }

    private func cancelRename() {
        isRenaming = false
        isRenameFieldFocused = false
    }

    @ViewBuilder
    private var metadataChips: some View {
        SettingsMetaChip(title: "\(device.ipAddress):\(device.port)")
        SettingsMetaChip(title: peerProtocolTitle)

        if !device.versionLabel.isEmpty {
            SettingsMetaChip(title: "v\(device.versionLabel)")
        }
    }

    private var peerProtocolTitle: String {
        isCompatibilityModeEnabled ? "Compatibility Mode" : "HTTPS Mode"
    }
}

private struct SettingsManualPeerRow: View {
    let peer: AirLaneManualPeerSummary
    let removeAction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlowIcon(
                symbolName: "point.3.connected.trianglepath.dotted",
                tint: Color(nsColor: .systemTeal),
                size: 34,
                cornerRadius: 11
            )

            VStack(alignment: .leading, spacing: 3) {
                AirLaneText(peer.alias)
                    .font(.system(size: 13, weight: .semibold))
                AirLaneText(peer.endpoint)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            Spacer(minLength: 8)

            if let fingerprint = peer.fingerprintSuffix {
                SettingsMetaChip(title: "ID \(fingerprint)")
            } else {
                SettingsBadge(title: "HTTP", tone: .neutral)
            }

            Button(role: .destructive, action: removeAction) {
                Image(systemName: "trash")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(AirLaneLocalization.localized("Remove manual device"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.24)).frame(height: 1)
        }
    }
}

private struct SettingsTrustedPeerRow: View {
    let peer: AirLaneTrustedPeerSummary
    let revokeAction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlowIcon(
                symbolName: "checkmark.shield.fill",
                tint: Color(nsColor: .systemBlue),
                size: 34,
                cornerRadius: 11
            )

            VStack(alignment: .leading, spacing: 3) {
                AirLaneText(peer.title)
                    .font(.system(size: 13, weight: .semibold))
                AirLaneText("ID \(peer.fingerprintSuffix)")
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            Spacer(minLength: 8)

            SettingsBadge(title: peer.isOnline ? "Online" : "Offline", tone: .neutral)

            Button(AirLaneLocalization.localized("Revoke"), role: .destructive, action: revokeAction)
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.24)).frame(height: 1)
        }
    }
}

/// 分区小节标题行（列表分组的轻量标题）：常用于一页内的第二个数据分
/// 区（如 Trusted Devices 页的 Remembered PINs）。
private struct SettingsSectionTitleRow: View {
    let title: String

    var body: some View {
        AirLaneText(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AirLaneSettingsTextTone.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }
}

/// 已记住 PIN 的对端设备行（Remembered PINs 分区）：PIN 值永不显示
/// ——行内只呈现设备别名、指纹短缀与状态；孤儿条目（指纹不在当前
/// peers）dim+offline peer 标注（不做自动清理，用户自行 Clear）。
private struct SettingsRememberedPinRow: View {
    let entry: AirLaneRememberedPinSummary
    let clearAction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlowIcon(
                symbolName: "key.horizontal",
                tint: Color(nsColor: .systemOrange),
                size: 34,
                cornerRadius: 11
            )

            VStack(alignment: .leading, spacing: 3) {
                AirLaneText(entry.title)
                    .font(.system(size: 13, weight: .semibold))
                AirLaneText("ID \(entry.fingerprintSuffix)")
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            Spacer(minLength: 8)

            if entry.isOfflinePeer {
                SettingsBadge(title: "offline peer", tone: .neutral)
            }

            Button(AirLaneLocalization.localized("Clear"), role: .destructive, action: clearAction)
                .buttonStyle(.bordered)
                .help(AirLaneLocalization.localized("Clear remembered PIN"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .opacity(entry.isOfflinePeer ? 0.55 : 1)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.24)).frame(height: 1)
        }
    }
}

private struct SettingsTransferModeBar: View {
    @Binding var filter: AirLaneTransferHistoryFilter
    let historyCount: Int
    let clearAction: () -> Void

    var body: some View {
        ZStack {
            SettingsTransferTabs(filter: $filter)
            .frame(width: 240)

            HStack {
                Spacer()
                Button(role: .destructive, action: clearAction) {
                    Image(systemName: "trash")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(historyCount == 0)
                .help(AirLaneLocalization.localized("Clear \(filter == .outgoing ? "sent" : "received") history"))
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SettingsTransferTabs: View {
    @Binding var filter: AirLaneTransferHistoryFilter

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AirLaneTransferHistoryFilter.allCases) { item in
                SettingsTransferTabButton(
                    item: item,
                    isSelected: filter == item,
                    action: { filter = item }
                )
                .frame(maxWidth: .infinity)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AirLaneSettingsInk.shade(light: 0.12, dark: 0.085))
                .frame(height: 1)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.18), value: filter)
    }
}

private struct SettingsTransferTabButton: View {
    let item: AirLaneTransferHistoryFilter
    let isSelected: Bool
    let action: () -> Void

    @AirLaneState private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: item.symbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(
                            isSelected
                                ? Color(nsColor: .systemBlue)
                                : Color.secondary
                        )

                    AirLaneText(item.rawValue)
                        .font(
                            .system(
                                size: 13,
                                weight: isSelected ? .semibold : .medium
                            )
                        )
                        .foregroundStyle(
                            isSelected
                                ? Color.primary
                                : AirLaneSettingsTextTone.secondary
                        )
                }
                .opacity(isSelected || isHovered ? 1 : 0.78)

                Rectangle()
                    .fill(
                        isSelected
                            ? Color(nsColor: .systemBlue)
                            : Color.clear
                    )
                    .frame(height: 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(AirLaneLocalization.localized(item.rawValue))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SettingsTransferEmptyState: View {
    let direction: AirLaneTransferHistoryFilter

    var body: some View {
        VStack(spacing: 9) {
            SettingsGlowIcon(
                symbolName: direction == .outgoing ? "paperplane" : "tray.and.arrow.down",
                tint: Color(nsColor: direction == .outgoing ? .systemBlue : .systemGreen),
                size: 42,
                cornerRadius: 12
            )

            AirLaneText(direction == .outgoing ? "No sent files yet" : "No received files yet")
                .font(.system(size: 13, weight: .semibold))

            AirLaneText(
                direction == .outgoing
                    ? "Shared files and clipboard sends will appear here."
                    : "Incoming transfers will appear here."
            )
                .font(.caption)
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
    }
}

/// transfersActivity 检索面板（区顶搜索行+过滤条）：搜索行对齐 Windows
/// HistorySearchBox 形态——文本框+Aa/ab/.* 三紧凑开关；过滤条承载时间
/// 范围与排序，自定义范围展开双日期。过滤即时生效（无草稿/应用两段），
/// 与设置窗其余控件的一致交互口径。
private struct SettingsTransferSearchPanel: View {
    @Binding var filter: HistoryFilter
    let matchCount: Int
    let totalCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SettingsTransferSearchField(searchText: $filter.searchText)

                SettingsTransferSearchOption(label: "Aa", help: "Match Case", isOn: $filter.matchCase)
                SettingsTransferSearchOption(label: "ab", help: "Whole Word", isOn: $filter.wholeWord)
                SettingsTransferSearchOption(label: ".*", help: "Regular Expression", isOn: $filter.useRegex)

                Spacer(minLength: 0)
            }

            if !filter.isSearchValid {
                SettingsTransferSearchNotice(text: "Invalid search pattern")
            }

            HStack(spacing: 8) {
                Picker(AirLaneLocalization.localized("Time Range"), selection: timeRangeSelection) {
                    ForEach(HistoryTimeRange.allCases, id: \.self) { range in
                        AirLaneText(range.title).tag(range)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 148)
                .labelsHidden()

                Picker(AirLaneLocalization.localized("Sort Order"), selection: sortOrderSelection) {
                    ForEach(HistorySortOrder.allCases, id: \.self) { order in
                        AirLaneText(order.title).tag(order)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 158)
                .labelsHidden()

                Spacer(minLength: 8)

                if filter.isActive && filter.isValid {
                    AirLaneText(matchCountLabel)
                        .font(.caption)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                }

                if filter.isActive {
                    Button {
                        filter = HistoryFilter()
                    } label: {
                        AirLaneText("Reset")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.link)
                    .help(AirLaneLocalization.localized("Reset filters and sort"))
                }
            }

            if filter.timeRange == .custom {
                HStack(spacing: 8) {
                    DatePicker(
                        AirLaneLocalization.localized("From Date"),
                        selection: customFromSelection,
                        displayedComponents: .date
                    )

                    DatePicker(
                        AirLaneLocalization.localized("To Date"),
                        selection: customToSelection,
                        displayedComponents: .date
                    )

                    Spacer(minLength: 8)

                    if !filter.isDateRangeValid {
                        SettingsTransferSearchNotice(text: "Invalid date range")
                    }
                }
            }
        }
        .padding(.horizontal, AirLaneSettingsMetrics.cardContentInset)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.28))
                .frame(height: 1)
                .allowsHitTesting(false)
        }
    }

    private var matchCountLabel: String {
        AirLaneLocalization.currentLanguage == .simplifiedChinese
            ? "显示 \(matchCount)/\(totalCount) 条"
            : "\(matchCount) of \(totalCount) shown"
    }

    /// 切入自定义范围时日期为空则落到「最近一周」默认段——DatePicker
    /// 的选择值非空，空态由该默认段承担。
    private var timeRangeSelection: Binding<HistoryTimeRange> {
        Binding(
            get: { filter.timeRange },
            set: { range in
                if range == .custom, filter.customFrom == nil, filter.customTo == nil {
                    let calendar = Calendar.current
                    let today = calendar.startOfDay(for: Date())
                    filter.customFrom = calendar.date(byAdding: .day, value: -6, to: today)
                    filter.customTo = today
                }
                filter.timeRange = range
            }
        )
    }

    private var sortOrderSelection: Binding<HistorySortOrder> {
        Binding(
            get: { filter.sortOrder },
            set: { filter.sortOrder = $0 }
        )
    }

    private var customFromSelection: Binding<Date> {
        Binding(
            get: { filter.customFrom ?? Date() },
            set: { filter.customFrom = $0 }
        )
    }

    private var customToSelection: Binding<Date> {
        Binding(
            get: { filter.customTo ?? Date() },
            set: { filter.customTo = $0 }
        )
    }
}

private struct SettingsTransferSearchField: View {
    @Binding var searchText: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AirLaneSettingsTextTone.secondary)

            TextField(
                AirLaneLocalization.localized("Search transfers"),
                text: $searchText
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(AirLaneLocalization.localized("Clear search"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(AirLaneSettingsInk.shade(light: 0.07, dark: 0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(AirLaneSettingsInk.shade(light: 0.14, dark: 0.22))
        )
    }
}

/// 检索三开关的紧凑切换（对齐 Win HistorySearchBox 的 Aa/ab/.* Toggle
/// 形态）：选中呈系统蓝填充，帮助文案承载语义。
private struct SettingsTransferSearchOption: View {
    let label: String
    let help: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Text(verbatim: label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(isOn ? Color.white : AirLaneSettingsTextTone.secondary)
                .frame(width: 30, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isOn
                                ? Color(nsColor: .systemBlue)
                                : AirLaneSettingsInk.shade(light: 0.07, dark: 0.14)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(AirLaneLocalization.localized(help))
        .accessibilityLabel(AirLaneLocalization.localized(help))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SettingsTransferSearchNotice: View {
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
            AirLaneText(text)
                .font(.caption)
        }
        .foregroundStyle(Color(nsColor: .systemRed))
    }
}

private struct SettingsTransferSearchEmptyState: View {
    var body: some View {
        VStack(spacing: 9) {
            SettingsGlowIcon(
                symbolName: "magnifyingglass",
                tint: Color(nsColor: .systemBlue),
                size: 42,
                cornerRadius: 12
            )

            AirLaneText("No matching transfers")
                .font(.system(size: 13, weight: .semibold))

            AirLaneText("Adjust the search text or filters to see more transfers.")
                .font(.caption)
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
    }
}

extension HistoryTimeRange {
    /// 过滤条下拉文案（中文措辞对齐 Windows 筛选面板）。
    var title: String {
        switch self {
        case .all: "Any Time"
        case .today: "Today"
        case .lastSevenDays: "Last 7 Days"
        case .lastThirtyDays: "Last 30 Days"
        case .custom: "Custom Range"
        }
    }
}

extension HistorySortOrder {
    /// 排序下拉文案（中文措辞对齐 Windows 筛选面板）。
    var title: String {
        switch self {
        case .newest: "Newest First"
        case .oldest: "Oldest First"
        case .nameAscending: "Name A-Z"
        case .nameDescending: "Name Z-A"
        case .sizeAscending: "Smallest First"
        case .sizeDescending: "Largest First"
        }
    }
}

private struct SettingsTransferActionRow: View {
    let title: String
    let detail: String
    let symbolName: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SettingsGlowIcon(
                    symbolName: symbolName,
                    tint: Color(nsColor: .systemBlue),
                    size: 34,
                    cornerRadius: 9
                )

                VStack(alignment: .leading, spacing: 2) {
                    AirLaneText(title)
                        .font(.system(size: 13, weight: .medium))
                    AirLaneText(detail)
                        .font(.caption)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.55)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.24)).frame(height: 1)
        }
    }
}

private struct SettingsTransferInfoRow: View {
    let title: String
    let detail: String
    let symbolName: String

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlowIcon(
                symbolName: symbolName,
                tint: Color(nsColor: .systemGreen),
                size: 34,
                cornerRadius: 9
            )

            VStack(alignment: .leading, spacing: 2) {
                AirLaneText(title)
                    .font(.system(size: 13, weight: .medium))
                AirLaneText(detail)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct SettingsTransferRow: View {
    let transfer: AirLaneTransferSummary
    let isSelected: Bool
    let quickLookAnchor: AirLaneQuickLookAnchor
    let selectAction: () -> Void
    let previewAction: () -> Void
    let cancelAction: () -> Void
    let retryAction: () -> Void
    let revealAction: () -> Void
    let shareAction: () -> Void
    let deleteAction: () -> Void

    @FocusState private var isPreviewFocused: Bool
    @AirLaneState private var isPreviewHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                isPreviewFocused = true
                if isSelected {
                    previewAction()
                } else {
                    selectAction()
                }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    SettingsTransferPreview(fileKind: transfer.fileKind)
                        .background {
                            SettingsQuickLookAnchorReader(anchor: quickLookAnchor)
                        }
                    transferDetails
                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .contentShape(
                    RoundedRectangle(
                        cornerRadius: AirLaneSettingsMetrics.cardCornerRadius,
                        style: .continuous
                    )
                )
            }
            .buttonStyle(.plain)
            .focusable()
            .settingsFocusEffectDisabledCompat()
            .focused($isPreviewFocused)
            .settingsSpacePreviewKeyCompat {
                if isSelected {
                    previewAction()
                } else {
                    selectAction()
                }
            }
            .onAppear {
                if isSelected { isPreviewFocused = true }
            }
            .settingsOnChange(of: isSelected) { _, selected in
                if selected { isPreviewFocused = true }
            }
            .onHover { isPreviewHovered = $0 }
            .help(
                AirLaneLocalization.localized(
                    isSelected ? "Open with Quick Look" : "Select transfer"
                )
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                if isSelected {
                    if transfer.canCancel {
                        SettingsIconCommand(symbol: "xmark", help: "Cancel transfer", role: .destructive, action: cancelAction)
                    } else {
                        if transfer.canRetry {
                            SettingsIconCommand(symbol: "arrow.clockwise", help: "Retry transfer", action: retryAction)
                        }
                        if transfer.hasAvailableFiles {
                            SettingsIconCommand(symbol: "folder", help: "Show in Finder", action: revealAction)
                            SettingsIconCommand(symbol: "square.and.arrow.up", help: "Share", action: shareAction)
                        }
                        SettingsIconCommand(symbol: "trash", help: "Delete history item", role: .destructive, action: deleteAction)
                    }
                }
            }
            .frame(width: 118, alignment: .trailing)
            .padding(.trailing, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(
                cornerRadius: AirLaneSettingsMetrics.cardCornerRadius,
                style: .continuous
            )
            .fill(
                isSelected
                    ? Color(nsColor: .controlAccentColor).opacity(0.09)
                    : (isPreviewHovered
                        ? AirLaneSettingsInk.shade(light: 0.04, dark: 0.045)
                        : .clear)
            )
        }
        .overlay {
            RoundedRectangle(
                cornerRadius: AirLaneSettingsMetrics.cardCornerRadius,
                style: .continuous
            )
            .strokeBorder(
                isSelected ? Color(nsColor: .controlAccentColor).opacity(0.42) : .clear,
                lineWidth: 1
            )
        }
    }

    private var transferDetails: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                AirLaneText(transfer.fileTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                SettingsTransferStatusChip(status: transfer.status)
            }

            AirLaneText(
                "\(AirLaneLocalization.localized(transfer.direction == "incoming" ? "From" : "To")) "
                    + "\(transfer.peerTitle) · \(transfer.timeLabel)"
            )
                .font(.caption)
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .lineLimit(1)

            if transfer.canCancel, transfer.status == "queued" {
                // 排队项：无字节进度可显（出站队列席位
                // 未启动），状态行显 `Queued` 文案；取消按钮对 queued 项透传
                // cancelTransfer——分档为本地取消（不发远端）。
                AirLaneText("Queued")
                    .font(.caption2)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .frame(height: 25, alignment: .top)
            } else if transfer.canCancel {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: transfer.progress)
                        .progressViewStyle(.linear)
                    AirLaneText(transfer.byteProgress)
                        .font(.caption2)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                }
                .frame(height: 25, alignment: .top)
            } else if let failureCode = transfer.failureCode, !failureCode.isEmpty {
                // 历史行失败文案单源取自失败码归类（与失败通知同源）：
                // 策略拒绝两码呈现引导文案，未知码回落通用短语。
                AirLaneText(AirLaneLocalization.localized(
                    FailureReasonPresentation.messageKey(code: failureCode, message: transfer.failureMessage)
                ))
                    .font(.caption2)
                    .foregroundStyle(Color(nsColor: .systemOrange))
                    .lineLimit(2)
            } else if let failure = transfer.failureMessage, !failure.isEmpty {
                AirLaneText(failure)
                    .font(.caption2)
                    .foregroundStyle(Color(nsColor: .systemOrange))
                    .lineLimit(2)
            } else if let preview = transfer.previewText, !preview.isEmpty {
                AirLaneText(preview)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            } else {
                AirLaneText(transfer.byteProgress)
                    .font(.caption2)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }
        }
    }
}

private struct SettingsQuickLookAnchorReader: NSViewRepresentable {
    let anchor: AirLaneQuickLookAnchor

    func makeCoordinator() -> AirLaneQuickLookAnchor {
        anchor
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: AirLaneQuickLookAnchor) {
        coordinator.detach(from: nsView)
    }
}

private struct SettingsTransferPreview: View {
    let fileKind: AirLaneTransferFileKind

    var body: some View {
        SettingsGlowIcon(
            symbolName: fileKind.symbolName,
            tint: Color(nsColor: .systemBlue),
            size: 38,
            cornerRadius: 8
        )
        .frame(width: 38, height: 38)
        .accessibilityLabel(AirLaneLocalization.localized(fileKind.accessibilityLabel))
    }
}

private extension AirLaneTransferFileKind {
    var symbolName: String {
        switch self {
        case .multiple: return "folder.fill"
        case .androidPackage: return "shippingbox.fill"
        case .image: return "photo.fill"
        case .video: return "film.fill"
        case .audio: return "music.note"
        case .pdf: return "doc.richtext.fill"
        case .archive: return "doc.zipper"
        case .presentation: return "rectangle.3.group.fill"
        case .spreadsheet: return "tablecells.fill"
        case .wordProcessing: return "doc.text.fill"
        case .html: return "chevron.left.forwardslash.chevron.right"
        case .markdown: return "text.justify.leading"
        case .structuredData: return "curlybraces.square.fill"
        case .code: return "terminal.fill"
        case .text: return "doc.plaintext.fill"
        case .document: return "book.closed.fill"
        case .generic: return "doc.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .multiple: return "Multiple files"
        case .androidPackage: return "Android package"
        case .image: return "Image file"
        case .video: return "Video file"
        case .audio: return "Audio file"
        case .pdf: return "PDF document"
        case .archive: return "Archive file"
        case .presentation: return "Presentation"
        case .spreadsheet: return "Spreadsheet"
        case .wordProcessing: return "Word processing document"
        case .html: return "HTML document"
        case .markdown: return "Markdown document"
        case .structuredData: return "Structured data file"
        case .code: return "Source code file"
        case .text: return "Text file"
        case .document: return "Document"
        case .generic: return "File"
        }
    }
}

private struct SettingsTransferStatusChip: View {
    let status: String

    var body: some View {
        AirLaneText(label)
            .font(.caption2)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.12)))
    }

    private var label: String {
        switch status {
        case "queued": return "Queued"
        case "awaitingAcceptance": return "Waiting"
        case "preparing": return "Preparing"
        case "transferring": return "Transferring"
        case "completed": return "Completed"
        case "failed": return "Failed"
        case "cancelled": return "Cancelled"
        case "declined": return "Declined"
        default: return status.capitalized
        }
    }

    private var tint: Color {
        switch status {
        case "completed": return Color(nsColor: .systemGreen)
        case "failed", "declined": return Color(nsColor: .systemOrange)
        case "cancelled": return Color(nsColor: .secondaryLabelColor)
        default: return Color(nsColor: .systemBlue)
        }
    }
}

private struct SettingsIconCommand: View {
    let symbol: String
    let help: String
    var role: ButtonRole? = nil
    let action: () -> Void
    @AirLaneState private var isHovered = false

    var body: some View {
        Button(role: role, action: action) {
            Image(systemName: symbol)
                .frame(width: 26, height: 26)
                .contentShape(
                    RoundedRectangle(
                        cornerRadius: AirLaneSettingsMetrics.actionCornerRadius,
                        style: .continuous
                    )
                )
        }
        .buttonStyle(.plain)
        .foregroundStyle(
            role == .destructive
                ? Color(nsColor: .systemRed)
                : AirLaneSettingsTextTone.secondary
        )
        .background {
            RoundedRectangle(
                cornerRadius: AirLaneSettingsMetrics.actionCornerRadius,
                style: .continuous
            )
            .fill(
                isHovered
                    ? (role == .destructive
                        ? Color(nsColor: .systemRed).opacity(0.12)
                        : AirLaneSettingsInk.shade(light: 0.06, dark: 0.07))
                    : .clear
            )
        }
        .onHover { isHovered = $0 }
        .help(AirLaneLocalization.localized(help))
        .accessibilityLabel(AirLaneLocalization.localized(help))
    }
}

private struct SettingsDiagnosticRow: View {
    let diagnostic: AirLaneDiagnosticSummary
    var action: (title: String, run: () -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            SettingsGlowIcon(
                symbolName: diagnostic.symbolName,
                tint: diagnostic.tone.tintColor,
                size: 34,
                cornerRadius: 11
            )
            VStack(alignment: .leading, spacing: 3) {
                AirLaneText(diagnostic.title)
                    .font(.system(size: 13, weight: .medium))
                if let detail = diagnostic.detail, !detail.isEmpty {
                    AirLaneText(detail)
                        .font(.caption2)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                        .lineLimit(2)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 10)
            AirLaneText(diagnostic.value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(diagnostic.tone.tintColor)
                .multilineTextAlignment(.trailing)
            if let action {
                Button(action.title, action: action.run)
                    .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.24)).frame(height: 1)
        }
    }
}

private struct SettingsLogTailView: View {
    let lines: [String]

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if lines.isEmpty {
            SettingsEmptyStateRow(title: "No log entries", message: "Run diagnostics to refresh the log view.")
        } else {
            ScrollView(.vertical) {
                AirLaneText(lines.joined(separator: "\n"))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(minHeight: 150, maxHeight: 230)
            .background(
                // 内嵌凹槽底：浅色淡灰槽、深色深槽，同色相按模式定档。
                .black.opacity(colorScheme == .dark ? 0.12 : 0.05)
            )
        }
    }
}

private struct SettingsLanguageRow: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                AirLaneText("Language")
                    .font(.system(size: 13, weight: .medium))
                AirLaneText("Choose the language used throughout AirLane.")
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            Spacer(minLength: 16)

            Picker(
                AirLaneLocalization.localized("Language"),
                selection: $selection
            ) {
                ForEach(AirLaneLanguage.allCases) { language in
                    Text(verbatim: language.displayName)
                        .tag(language.rawValue)
                }
            }
            .labelsHidden()
            .frame(width: 132)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

/// 外观行（与 SettingsLanguageRow 同构）：三档选择即时写入偏好并经
/// store.actions.setAppearance 生效——语言自选与外观自选在同一区同形。
private struct SettingsAppearanceRow: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                AirLaneText("Appearance")
                    .font(.system(size: 13, weight: .medium))
                AirLaneText("Choose light or dark for the whole app, or follow the system.")
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            Spacer(minLength: 16)

            Picker(
                AirLaneLocalization.localized("Appearance"),
                selection: $selection
            ) {
                ForEach(AirLaneAppearanceMode.allCases) { mode in
                    AirLaneText(mode.displayName)
                        .tag(mode.rawValue)
                }
            }
            .labelsHidden()
            .frame(width: 132)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

private struct SettingsReceivePolicyRow: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 12) {
            AirLaneText("Receive requests")
            Spacer(minLength: 12)
            SettingsReceivePolicyControl(
                labels: ["Full Access", "Ask", "Trusted Only", "Off"],
                selectedIndex: Binding(
                    get: { receivePolicyOptions.firstIndex(of: selection) ?? 0 },
                    set: { index in
                        guard receivePolicyOptions.indices.contains(index) else { return }
                        selection = receivePolicyOptions[index]
                    }
                )
            )
            .frame(width: 312)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.28)).frame(height: 1)
        }
    }

    private let receivePolicyOptions = ["full_access", "ask", "trusted_only", "off"]
}

private struct SettingsReceivePolicyControl: View {
    let labels: [String]
    @Binding var selectedIndex: Int

    @AirLaneState private var hoveredIndex: Int?

    var body: some View {
        HStack(spacing: 3) {
            ForEach(labels.indices, id: \.self) { index in
                let isSelected = selectedIndex == index
                let isHovered = hoveredIndex == index

                Button {
                    selectedIndex = index
                } label: {
                    AirLaneText(labels[index])
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? AirLaneSettingsInk.shade(light: 0.85, dark: 0.88)
                                : AirLaneSettingsInk.shade(
                                    light: isHovered ? 0.62 : 0.52,
                                    dark: isHovered ? 0.72 : 0.62
                                )
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(segmentFill(isSelected: isSelected, isHovered: isHovered))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            isSelected
                                ? Color(nsColor: .systemBlue).opacity(0.28)
                                : .clear,
                            lineWidth: 0.6
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .onHover { isInside in
                    hoveredIndex = isInside ? index : (hoveredIndex == index ? nil : hoveredIndex)
                }
                .accessibilityLabel(AirLaneLocalization.localized(labels[index]))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(2)
        .frame(height: 24)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            AirLaneSettingsInk.shade(light: 0.055, dark: 0.024),
                            .black.opacity(0.020),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    AirLaneSettingsInk.shade(light: 0.12, dark: 0.085),
                    lineWidth: 0.6
                )
        }
        .animation(.easeOut(duration: 0.16), value: selectedIndex)
        .animation(.easeOut(duration: 0.10), value: hoveredIndex)
    }

    private func segmentFill(isSelected: Bool, isHovered: Bool) -> AnyShapeStyle {
        if isSelected {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color(nsColor: .controlAccentColor).opacity(0.22),
                        Color(nsColor: .systemBlue).opacity(0.14),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }

        return AnyShapeStyle(
            isHovered ? AirLaneSettingsInk.shade(light: 0.04, dark: 0.045) : Color.clear
        )
    }
}

// MARK: - Web Share rows

/// Web share link mode row: one segment control over off / share / receive.
/// Choosing a share mode launches the file picker or the receive page;
/// choosing off stops the link.
private struct SettingsWebShareModeRow: View {
    let summary: AirLaneWebShareSummary
    let startShareAction: () -> Void
    let startReceiveAction: () -> Void
    let stopAction: () -> Void

    private var modeOptions: [String] { ["off", "send", "receive"] }
    private var modeLabels: [String] { ["Off", "Share Files", "Receive"] }

    private var currentIndex: Int {
        summary.active ? (modeOptions.firstIndex(of: summary.mode) ?? 0) : 0
    }

    var body: some View {
        HStack(spacing: 12) {
            AirLaneText("Web share")
            Spacer(minLength: 12)
            SettingsReceivePolicyControl(
                labels: modeLabels,
                selectedIndex: Binding(
                    get: { currentIndex },
                    set: { index in select(modeOptions.indices.contains(index) ? modeOptions[index] : "off") }
                )
            )
            .frame(width: 312)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.28)).frame(height: 1)
        }
    }

    private func select(_ mode: String) {
        guard mode != (summary.active ? summary.mode : "off") else { return }
        switch mode {
        case "send": startShareAction()
        case "receive": startReceiveAction()
        default: stopAction()
        }
    }
}

/// Inline warning row for a web share startup failure (for example a port
/// already in use).
private struct SettingsWebShareNoticeRow: View {
    let message: String
    let symbolName: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbolName)
                .foregroundStyle(Color(nsColor: .systemOrange))
                .frame(width: 18, height: 18)
            AirLaneText(message)
                .font(.caption)
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .lineLimit(2)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// Web 分享口令启用即常显的存量迁移提醒（决策 27）：分享链接携带
/// `/t/<token>` 访问令牌，口令化之前的旧明文链接不再直接可用（访客
/// 需输口令或用新链接）。
private struct SettingsWebSharePinNoticeRow: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "link")
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .frame(width: 18, height: 18)
            AirLaneText(
                AirLaneLocalization.localized(
                    "Share links carry an access token: visitors open them without typing the PIN. Plain links from before no longer work."
                )
            )
            .font(.caption)
            .foregroundStyle(AirLaneSettingsTextTone.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// One share link row with a copy button, copied feedback, and a QR panel
/// trigger.
private struct SettingsWebShareLinkRow: View {
    let url: String
    let copyAction: () -> Void
    let showQrAction: () -> Void

    @AirLaneState private var copied = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "link")
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .frame(width: 18, height: 18)

            AirLaneText(url)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(url)

            Spacer(minLength: 8)

            Button {
                showQrAction()
            } label: {
                Image(systemName: "qrcode")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(nsColor: .controlAccentColor))
            .accessibilityLabel(AirLaneLocalization.localized("Show QR code"))

            Button {
                copyAction()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    copied = false
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                    AirLaneText(copied ? "Copied" : "Copy")
                        .font(.system(size: 11, weight: .semibold))
                }
                .frame(minWidth: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(
                copied ? Color(nsColor: .systemGreen) : Color(nsColor: .controlAccentColor)
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(AirLaneSettingsInk.shade(light: 0.045, dark: 0.05))
            }
            .accessibilityLabel(AirLaneLocalization.localized(copied ? "Copied" : "Copy link"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.24)).frame(height: 1)
        }
    }
}

/// QR panel for one share link: the scannable code plus the URL text.
/// Rendering happens once on appearance at the fixed square size; there is
/// no zoom control because the code is already rendered at camera-friendly
/// module scale.
private struct SettingsWebShareQrPanel: View {
    let url: String

    @Environment(\.dismiss) private var dismiss
    @AirLaneState private var qrImage: NSImage?

    private let qrSide: CGFloat = CGFloat(WebShareQrCodeRenderer.defaultSideLength)

    var body: some View {
        VStack(spacing: 16) {
            AirLaneText("Scan to open")
                .font(.system(size: 13, weight: .semibold))

            Group {
                if let qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: qrSide, height: qrSide)
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(width: qrSide, height: qrSide)
                }
            }
            // QR 码承载区固定纯白底：扫码对比度要求，两外观模式一致，
            // 不随 colorScheme 分支。
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
            }

            AirLaneText(url)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            Button {
                dismiss()
            } label: {
                AirLaneText("Close")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(minWidth: 88)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(nsColor: .controlAccentColor))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AirLaneSettingsInk.shade(light: 0.05, dark: 0.06))
            }
            .accessibilityLabel(AirLaneLocalization.localized("Close"))
        }
        .padding(24)
        .frame(width: 360)
        .onAppear {
            if qrImage == nil {
                qrImage = WebShareQrCodeRenderer.render(text: url)
            }
        }
    }
}

/// 诊断结果 sheet 面板：七项健康检查深色卡片逐行（复用 SettingsDiagnosticRow，
/// 只读——行动作不接入，系统设置跳转留在设置页诊断行）+「上次诊断」时
/// 间行 + 关闭按钮；运行中态行保留（面板呈现期间另一路诊断在跑时的可
/// 见反馈）。呈现/关闭状态经快照与 dismissDiagnosticsResult action 透传，
/// 双入口（状态页总览胶囊+设置诊断工具区行）共用同一呈现链。
private struct SettingsDiagnosticsResultPanel: View {
    let diagnostics: [AirLaneDiagnosticSummary]
    let diagnosticsUpdatedAt: Date?
    let isDiagnosticsRunning: Bool
    let dismissAction: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                AirLaneText("Diagnostics")
                    .font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 12)
                AirLaneText("Last diagnostics")
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                AirLaneText(
                    diagnosticsUpdatedAt.map { AirLaneRelativeTimeFormatter.label(since: $0) }
                        ?? "Not yet run"
                )
                .font(.caption)
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            if isDiagnosticsRunning {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .systemBlue))
                    AirLaneText("Running diagnostics…")
                        .font(.caption)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                }
            }

            VStack(spacing: 0) {
                ForEach(diagnostics) { diagnostic in
                    SettingsDiagnosticRow(diagnostic: diagnostic)
                }
            }
            .background(
                // 内嵌凹槽底：浅色淡灰槽、深色深槽。
                .black.opacity(colorScheme == .dark ? 0.16 : 0.06)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                Spacer()
                Button(action: dismissAction) {
                    AirLaneText("Close")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(minWidth: 88)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .foregroundStyle(Color(nsColor: .controlAccentColor))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AirLaneSettingsInk.shade(light: 0.05, dark: 0.06))
                }
                .accessibilityLabel(AirLaneLocalization.localized("Close"))
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

/// A browser request card: device description and IP with accept/decline
/// buttons while pending, an accepted note afterwards.
private struct SettingsWebShareRequestRow: View {
    let request: AirLaneWebShareRequestSummary
    let acceptAction: () -> Void
    let declineAction: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                AirLaneText(request.deviceInfo)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(
                        request.pending
                            ? Color(nsColor: .systemOrange)
                            : Color.primary
                    )
                AirLaneText(request.ip)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }

            Spacer(minLength: 8)

            if request.pending {
                HStack(spacing: 6) {
                    Button(action: declineAction) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 26, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .accessibilityLabel(AirLaneLocalization.localized("Decline"))

                    Button(action: acceptAction) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 26, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(nsColor: .systemGreen))
                    .accessibilityLabel(AirLaneLocalization.localized("Accept"))
                }
            } else {
                AirLaneText("Accepted")
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.24)).frame(height: 1)
        }
    }
}

private struct SettingsDestinationRow: View {
    let title: String
    let path: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                AirLaneText(title)
                AirLaneText(path)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            Button(action: action) {
                Image(systemName: "folder")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.bordered)
            .help(AirLaneLocalization.localized("Choose folder"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.28)).frame(height: 1)
        }
    }
}

private struct SettingsHistoryLimitRow: View {
    let value: Int
    let action: (Int) -> Void

    var body: some View {
        HStack(spacing: 12) {
            AirLaneText("Items per direction")
            Spacer(minLength: 12)
            Picker(AirLaneLocalization.localized("Items per direction"), selection: Binding(
                get: { value },
                set: { newValue in action(newValue) }
            )) {
                ForEach([10, 30, 100, 300], id: \.self) { limit in
                    AirLaneText("\(limit)").tag(limit)
                }
            }
            .labelsHidden()
            .frame(width: 110)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// PIN 行内联状态行（不可点）：秘密在库的常态提示与存储不可读的警
/// 示共用此形态——强制可见底线通道，不经通知门控；文字只描述状态，
/// 永不携带秘密值。
private struct SettingsPinStatusRow: View {
    let text: String
    let symbolName: String
    let isWarning: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbolName)
                .frame(width: 18, height: 18)
            AirLaneText(text)
                .font(.caption)
                .lineLimit(2)
            Spacer()
        }
        .foregroundStyle(
            isWarning
                ? Color(nsColor: .systemRed)
                : AirLaneSettingsTextTone.secondary
        )
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

/// 截图同步排除模式编辑列表（增删行）：行=模式文本+删除按钮，底部
/// =输入框+添加按钮。提交走整表回写（写入侧归一化去空幂等）；空列
/// 表＝全发（向后兼容语义），空态行如实提示。
private struct SettingsScreenshotExclusionRow: View {
    let patterns: [String]
    let commitAction: ([String]) -> Void

    @AirLaneState private var draft = ""

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsGlowIcon(
                symbolName: "line.3.horizontal.decrease.circle",
                tint: Color(nsColor: .systemIndigo),
                size: 34,
                cornerRadius: 11
            )

            VStack(alignment: .leading, spacing: 6) {
                AirLaneText("Screenshot Exclusions")
                    .font(.system(size: 13, weight: .semibold))
                AirLaneText("Filename patterns (glob: * and ?) that skip automatic sending. Patterns match the whole filename.")
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)

                if patterns.isEmpty {
                    AirLaneText("No patterns — every screenshot is sent.")
                        .font(.caption)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(patterns.indices, id: \.self) { index in
                            HStack(spacing: 8) {
                                AirLaneText(patterns[index])
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Button(role: .destructive) {
                                    var updated = patterns
                                    updated.remove(at: index)
                                    commitAction(updated)
                                } label: {
                                    Image(systemName: "trash")
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.plain)
                                .help(AirLaneLocalization.localized("Remove exclusion pattern"))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(AirLaneSettingsInk.shade(light: 0.06, dark: 0.10))
                            )
                        }
                    }
                }

                HStack(spacing: 6) {
                    TextField(
                        AirLaneLocalization.localized("Add pattern, e.g. Screenshot*"),
                        text: $draft
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(AirLaneSettingsInk.shade(light: 0.07, dark: 0.14))
                    )
                    .onSubmit(commitDraft)

                    Button(action: commitDraft) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(Color(nsColor: .systemBlue))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(AirLaneLocalization.localized("Add exclusion pattern"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.24))
                .frame(height: 1)
        }
    }

    private func commitDraft() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        commitAction(patterns + [trimmed])
        draft = ""
    }
}

private struct SettingsInlineCommandRow: View {
    let title: String
    let symbolName: String
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbolName)
                    .frame(width: 18, height: 18)
                AirLaneText(title)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(role == .destructive ? Color(nsColor: .systemRed) : .primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct SettingsActivityRow: View {
    let activity: AirLaneActivitySummary

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SettingsGlowIcon(
                symbolName: activity.symbolName,
                tint: activity.tone.tintColor,
                size: 28,
                cornerRadius: 9
            )

            VStack(alignment: .leading, spacing: 3) {
                AirLaneText(activity.title)
                    .font(.system(size: 12, weight: .semibold))

                AirLaneText(activity.detail)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            AirLaneText(activity.timeLabel)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.24))
                .frame(height: 1)
        }
    }
}

private struct SettingsActivityList: View {
    let activities: [AirLaneActivitySummary]
    let maximumVisibleRows: Int

    var body: some View {
        if activities.count > maximumVisibleRows {
            ScrollView(.vertical, showsIndicators: true) {
                activityRows
            }
            .frame(height: CGFloat(maximumVisibleRows) * 64)
        } else {
            activityRows
        }
    }

    private var activityRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(activities) { activity in
                SettingsActivityRow(activity: activity)
            }
        }
    }
}

private extension AirLaneConsoleHealthTone {
    var tintColor: Color {
        switch self {
        case .good:
            return Color(nsColor: .systemGreen)
        case .warning:
            return Color(nsColor: .systemOrange)
        case .neutral:
            return Color(nsColor: .systemBlue)
        }
    }

    var statusSymbolName: String {
        switch self {
        case .good:
            return "checkmark.seal.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .neutral:
            return "wave.3.right"
        }
    }

    var connectionSymbolName: String {
        switch self {
        case .good:
            return "checkmark.seal"
        case .warning:
            return "exclamationmark.triangle"
        case .neutral:
            return "wave.3.right"
        }
    }
}

private struct SettingsMetricChip: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            AirLaneText(title)
                .font(.caption2)
                .foregroundStyle(AirLaneSettingsTextTone.secondary)

            AirLaneText(value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AirLaneSettingsInk.shade(light: 0.035, dark: 0.04))
        )
    }
}

private struct SettingsBadge: View {
    enum Tone {
        case accent
        case neutral
    }

    let title: String
    let tone: Tone

    var body: some View {
        AirLaneText(title)
            .font(.caption2)
            .foregroundStyle(tone == .neutral ? .secondary : Color(nsColor: .systemBlue))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        tone == .neutral
                            ? AirLaneSettingsInk.shade(light: 0.04, dark: 0.05)
                            : Color(nsColor: .systemBlue).opacity(0.12)
                    )
            )
    }
}

private struct SettingsMetaChip: View {
    let title: String

    var body: some View {
        AirLaneText(title)
            .font(.caption2)
            .foregroundStyle(AirLaneSettingsTextTone.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(AirLaneSettingsInk.shade(light: 0.035, dark: 0.04))
            )
    }
}

private struct SettingsEmptyStateRow: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AirLaneText(title)
                .fontWeight(.medium)
            AirLaneText(message)
                .font(.caption)
                .foregroundStyle(AirLaneSettingsTextTone.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private struct SettingsToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                AirLaneText(title)
                AirLaneText(detail)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Toggle("", isOn: $isOn)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.28))
                .frame(height: 1)
        }
    }
}

/// 通知四分类子行：挂在母行下方的缩进开关行。母闸关闭时行置灰且开
/// 关不可交互（取值保留——重新开启母闸即恢复各自生效），开启后按分
/// 类独立切换。
private struct SettingsNotificationCategoryRow: View {
    let title: String
    let detail: String
    let isMasterEnabled: Bool
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                AirLaneText(title)
                    .font(.system(size: 13, weight: .medium))
                AirLaneText(detail)
                    .font(.caption)
                    .foregroundStyle(AirLaneSettingsTextTone.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Toggle("", isOn: $isOn)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.leading, 18)
        .padding(.vertical, 8)
        .opacity(isMasterEnabled ? 1 : 0.55)
        .disabled(!isMasterEnabled)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.28))
                .frame(height: 1)
        }
    }
}

private struct SettingsValueRow: View {
    let title: String
    let value: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AirLaneText(title)
                .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 2) {
                AirLaneText(value)
                    .multilineTextAlignment(.trailing)

                if let detail, !detail.isEmpty {
                    AirLaneText(detail)
                        .font(.caption)
                        .foregroundStyle(AirLaneSettingsTextTone.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.28))
                .frame(height: 1)
        }
    }
}


// MARK: - 特效开关环境注入

/// effectsEnabled 注入设置树的自定义环境键（accessibilityReduceMotion
/// 同构形态）：AirLaneSettingsView 根部单点注入门面 effectiveValue，根
/// 注入点单一，environment 值变化驱动全树重估。默认 true（无注入语境
/// 保持动效）。
private struct AirLaneEffectsEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

private extension EnvironmentValues {
    var airLaneEffectsEnabled: Bool {
        get { self[AirLaneEffectsEnabledKey.self] }
        set { self[AirLaneEffectsEnabledKey.self] = newValue }
    }
}

/// 界面模糊特效开关行：SettingsToggleRow 同构承载开关本体，生效来源
/// 与架构一并可见（detail 三形文案）；用户值存在时附「恢复智能默认」
/// 次级入口——点击清值回落架构默认，行回到智能默认态文案。
private struct SettingsVisualEffectsRow: View {
    let snapshot: AirLaneSettingsSnapshot
    let isOn: Binding<Bool>
    let resetToSmartDefault: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SettingsToggleRow(
                title: "Interface Effects",
                detail: effectiveStateDetail,
                isOn: isOn
            )

            if snapshot.effectsSource == .userValue {
                SettingsInlineCommandRow(
                    title: "Reset to Smart Default",
                    symbolName: "arrow.counterclockwise",
                    action: resetToSmartDefault
                )
            }
        }
    }

    /// 生效态文案三形：生效值 + 生效来源（智能默认按架构定档 / 用户覆盖）。
    private var effectiveStateDetail: String {
        switch (snapshot.effectsEnabled, snapshot.effectsSource) {
        case (true, .smartDefault):
            return "On (smart default · Apple Silicon)"
        case (false, .smartDefault):
            return "Off (smart default · Intel)"
        case (true, .userValue):
            return "On (user setting)"
        case (false, .userValue):
            return "Off (user setting)"
        }
    }
}

/// 静默启动开关行：SettingsToggleRow 同构承载开关本体（默认开＝启动
/// 纯菜单栏形态；关＝启动序列尾部直显设置窗）。
private struct SettingsSilentLaunchRow: View {
    let isOn: Binding<Bool>

    var body: some View {
        SettingsToggleRow(
            title: "Silent Launch",
            detail: "Start with the menu bar only; turn off to show the window on launch.",
            isOn: isOn
        )
    }
}

private extension View {
    /// 入场 blur 条件挂载（D 案）：静态直通态（系统减弱动态或特效关）
    /// 整个 `.blur` 修饰符不上树——零 CAFilter 挂树，特效关态全树零滤
    /// 镜（深色单栅乘数大削）；动画态照常挂。radius 0 是否仍挂 CAFilter
    /// 属运行时未确认项，条件分支不押注（装饰 blur 条件化先例同口径）。
    @ViewBuilder
    func settingsEntranceBlur(enabled: Bool, radius: CGFloat) -> some View {
        if enabled {
            self.blur(radius: radius)
        } else {
            self
        }
    }
}
