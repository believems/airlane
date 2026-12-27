import AirLaneConsoleSupport
import Cocoa

/// 设备行（卡内单行，296×30）：设备类型图标 → 名称（弹性宽度、尾部截
/// 断）→ 当前目标对勾 → 「型号 · 在线/离线」副题 → 关闭按钮固定占位 →
/// 星标。鼠标命中沿用 `DeviceRowHitTesting` 纯函数三路派发；关闭按钮只在
/// 行高亮时绘制，未渲染时该区域落穿为行主体。星标与关闭不随离线淡化——
/// 离线恰是最需要忘记设备的时候。
@MainActor
class DeviceMenuItemView: NSView {
    enum ConnectionState {
        case idle
        case connecting
        case connected
        case offline
    }

    /// 行输入：呈现一行的全部数据。状态由 `state` 存储属性单独承载，
    /// `didSet` 驱动重绘，菜单打开期间的原位刷新直接写该属性。
    struct RowInputs {
        let actionKey: String
        let groupKey: String
        let forgetKey: String
        let title: String
        let subtitle: String
        /// "mobile" / "desktop" / "tablet"，其余一律归 iphone。
        let deviceType: String
        let isFavorite: Bool
        let canForget: Bool
        var cardLayout: StatusMenuCardLayout
    }

    private static let horizontalMargin: CGFloat = 13
    private static let iconSize: CGFloat = 16
    private static let titleFontSize: CGFloat = 13
    private static let subtitleFontSize: CGFloat = 11
    private static let iconTextSpacing: CGFloat = 8
    private static let slotSpacing: CGFloat = 6

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let checkmarkView = NSImageView()
    private let forgetButton = NSImageView()
    private let favoriteButton = NSImageView()

    /// 行输入对刷新入口开放（原位重算连接态需读 groupKey 与 actionKey）；
    /// 差分就地更新经 configure 重写行数据（名称重度量、卡布局帧高重算）。
    private(set) var row: RowInputs
    private var isFavorite: Bool
    /// 行内容最近一次呈现时的语言代次：行数据等价短路键不含语言，代次
    /// 不匹配时副题状态词与星标/关闭按钮的朗读描述须重取本地化。
    private var currentLanguageTag: String

    var state: ConnectionState = .idle {
        didSet {
            updateContent()
        }
    }

    init(row: RowInputs, state: ConnectionState) {
        self.row = row
        self.isFavorite = row.isFavorite
        self.currentLanguageTag = AirLaneLocalization.languageTag
        // cardTop 行顶部额外带 3pt 卡内边距区，行内容区仍是 30。
        let hasCardTop = row.cardLayout.contains(.cardTop)
        super.init(frame: NSRect(
            x: 0,
            y: 0,
            width: MenuMetrics.menuWidth,
            height: MenuMetrics.deviceRowHeight
                + (hasCardTop ? MenuMetrics.cardPadding : 0)
        ))
        setupContent()
        self.state = state
        updateContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 差分重建的就地更新：行数据、连接态或语言代次变化时重写行内呈
    /// 现——名称变化触发三槽帧位重算（对勾/副题槽随名称宽度联动）、卡
    /// 布局变化重算帧高、连接态走 state 写入（didSet 驱动 updateContent，
    /// 态未变时显式重跑以覆盖行数据变化）、语言代次变化强制重刷副题状
    /// 态词与星标/关闭按钮的朗读描述（构造时固化、短路即 stale）；全部
    /// 等价时短路（名称度量与诊断对账有成本，等价刷新不重跑）。
    func configure(row inputs: RowInputs, state newState: ConnectionState) {
        let rowChanged = inputs.actionKey != row.actionKey
            || inputs.groupKey != row.groupKey
            || inputs.forgetKey != row.forgetKey
            || inputs.title != row.title
            || inputs.subtitle != row.subtitle
            || inputs.deviceType != row.deviceType
            || inputs.isFavorite != row.isFavorite
            || inputs.canForget != row.canForget
            || inputs.cardLayout.rawValue != row.cardLayout.rawValue
        let stateChanged = newState != state
        let languageChanged = AirLaneLocalization.languageTag != currentLanguageTag
        guard rowChanged || stateChanged || languageChanged else { return }

        row = inputs
        isFavorite = inputs.isFavorite
        currentLanguageTag = AirLaneLocalization.languageTag
        let hasCardTop = inputs.cardLayout.contains(.cardTop)
        frame.size.height = MenuMetrics.deviceRowHeight
            + (hasCardTop ? MenuMetrics.cardPadding : 0)
        if rowChanged {
            iconView.image = NSImage(
                systemSymbolName: Self.symbolName(forDeviceType: inputs.deviceType),
                accessibilityDescription: nil
            )?.withSymbolConfiguration(.init(pointSize: Self.iconSize, weight: .regular))
            relayoutTitleRow()
        }
        if rowChanged || languageChanged {
            updateFavoriteGlyph()
            updateForgetGlyph()
        }
        if stateChanged {
            state = newState
        } else {
            updateContent()
        }
        needsDisplay = true
    }

    /// 行内容区：cardTop 行的顶部 3pt 是卡内边距区，行内容从底部 30pt 起算。
    private var contentRect: NSRect {
        NSRect(
            x: 0,
            y: 0,
            width: bounds.width,
            height: MenuMetrics.deviceRowHeight
        )
    }

    private func setupContent() {
        let iconY = (MenuMetrics.deviceRowHeight - Self.iconSize) / 2

        iconView.image = NSImage(
            systemSymbolName: Self.symbolName(forDeviceType: row.deviceType),
            accessibilityDescription: nil
        )?.withSymbolConfiguration(.init(pointSize: Self.iconSize, weight: .regular))
        iconView.contentTintColor = .labelColor
        iconView.frame = NSRect(
            x: Self.horizontalMargin,
            y: iconY,
            width: Self.iconSize,
            height: Self.iconSize
        )
        addSubview(iconView)

        // 名称：弹性宽度（按内容收缩、超宽尾部截断）；对勾与副题槽位固定
        // 在其后，显隐只切图形，名称不因状态变化横向跳动。三槽帧位与名
        // 称度量由 relayoutTitleRow 统一重算（init 布局与差分就地更新
        // 共用，名称变化即重跑度量）。
        titleLabel.font = NSFont.systemFont(ofSize: Self.titleFontSize, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        checkmarkView.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        checkmarkView.contentTintColor = .controlAccentColor
        checkmarkView.isHidden = true
        addSubview(checkmarkView)

        // 副题「型号 · 在线/离线」：尾部截断，右缘止于关闭按钮占位之前。
        subtitleLabel.font = .systemFont(ofSize: Self.subtitleFontSize)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        addSubview(subtitleLabel)

        relayoutTitleRow()

        // 关闭按钮：固定占位（星标左侧 16pt），仅行高亮时绘制图形。
        updateForgetGlyph()
        forgetButton.contentTintColor = .secondaryLabelColor.withAlphaComponent(0.7)
        forgetButton.frame = DeviceRowHitTesting.forgetButtonRect
        forgetButton.isHidden = true
        addSubview(forgetButton)

        // 星标：常驻最右。
        updateFavoriteGlyph()
        favoriteButton.frame = DeviceRowHitTesting.favoriteButtonRect
        addSubview(favoriteButton)

        // 连接中转圈：替换行首图标位置的 16pt 小转圈。
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.frame = NSRect(
            x: Self.horizontalMargin,
            y: iconY,
            width: Self.iconSize,
            height: Self.iconSize
        )
        addSubview(spinner)
    }

    /// 名称行三槽帧位重算（init 布局与差分就地更新共用）：名称帧宽取
    /// 渲染口径度量的 ceil 夹逼 [1, 118]（DeviceRowTitleWidth 单一口
    /// 径）——NSTextFieldCell 绘制含 4pt 水平内边距，帧宽必须盖住
    /// cellSize 整宽，否则有效文本宽 = 帧宽 − 4 不足字面度量宽，短名
    /// 被 byTruncatingTail 截断；intrinsic 探针只走
    /// DeviceRowTitleDiagnostics 对账，不参与布局。对勾与副题槽位随
    /// 名称宽度联动。
    private func relayoutTitleRow() {
        let iconY = (MenuMetrics.deviceRowHeight - Self.iconSize) / 2
        let titleX = Self.horizontalMargin + Self.iconSize + Self.iconTextSpacing
        let titleFont = NSFont.systemFont(ofSize: Self.titleFontSize, weight: .medium)
        titleLabel.stringValue = row.title
        // 渲染口径度量：与实际绘制同口径（含内边距）。cell 不可用时按
        // 字面度量 + 实证内边距折算（DeviceRowTitleWidth.cellHorizontalPadding）。
        let measuredTitleWidth: CGFloat
        if let titleCell = titleLabel.cell {
            measuredTitleWidth = titleCell.cellSize(
                forBounds: NSRect(
                    x: 0,
                    y: 0,
                    width: CGFloat.greatestFiniteMagnitude,
                    height: CGFloat.greatestFiniteMagnitude
                )
            ).width
        } else {
            measuredTitleWidth = (row.title as NSString).size(
                withAttributes: [.font: titleFont]
            ).width + DeviceRowTitleWidth.cellHorizontalPadding
        }
        let titleWidth = DeviceRowTitleWidth.frameWidth(forMeasuredWidth: measuredTitleWidth)
        if let diagnosticsLine = DeviceRowTitleDiagnostics.logLine(
            title: row.title,
            measuredWidth: measuredTitleWidth,
            frameWidth: titleWidth,
            label: titleLabel
        ) {
            FileLogger.log(diagnosticsLine)
        }
        titleLabel.frame = NSRect(x: titleX, y: 7, width: titleWidth, height: 16)

        let checkmarkX = titleX + titleWidth + Self.slotSpacing
        checkmarkView.frame = NSRect(
            x: checkmarkX,
            y: iconY,
            width: Self.iconSize,
            height: Self.iconSize
        )
        let subtitleX = checkmarkX + Self.iconSize + Self.slotSpacing
        let subtitleTrailingEdge = DeviceRowHitTesting.forgetButtonRect.minX - Self.slotSpacing
        subtitleLabel.frame = NSRect(
            x: subtitleX,
            y: 8,
            width: max(subtitleTrailingEdge - subtitleX, 1),
            height: 14
        )
    }

    private func updateContent() {
        let connecting = state == .connecting
        iconView.isHidden = connecting
        if connecting {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
        checkmarkView.isHidden = state != .connected

        // 副题状态词与设备副题（伴生模块/设备型号）均走本地化管线。
        let statusWord = AirLaneLocalization.localized(state == .offline ? "Offline" : "Online")
        let subtitle = AirLaneLocalization.localized(row.subtitle)
        subtitleLabel.stringValue = subtitle.isEmpty
            ? statusWord
            : "\(subtitle) · \(statusWord)"
    }

    /// 行高亮判定：菜单跟踪高亮，或 VoiceOver 焦点落在本行（焦点即高亮，
    /// 关闭按钮随之可见可操作）。
    private var isRowHighlighted: Bool {
        enclosingMenuItem?.isHighlighted == true || isAccessibilityFocused()
    }

    override func draw(_ dirtyRect: NSRect) {
        drawCardSegment()

        // 组间细分隔线：左右各缩进 10，画在本行内容区上缘。
        if row.cardLayout.contains(.startsGroup) {
            let lineRect = NSRect(
                x: 10,
                y: contentRect.maxY - 1,
                width: bounds.width - 20,
                height: 1
            )
            NSColor.separatorColor.setFill()
            NSBezierPath(rect: lineRect).fill()
        }

        let isHighlighted = isRowHighlighted

        if isHighlighted {
            let highlightRect = contentRect.insetBy(
                dx: MenuMetrics.highlightInsetX,
                dy: MenuMetrics.highlightInsetY
            )
            let highlightPath = NSBezierPath(
                roundedRect: highlightRect,
                xRadius: MenuMetrics.highlightCornerRadius,
                yRadius: MenuMetrics.highlightCornerRadius
            )
            NSColor.selectedContentBackgroundColor.set()
            highlightPath.fill()
        }

        // 关闭按钮只在行高亮时出现；未渲染时命中判定把该区域落穿为行主体。
        forgetButton.isHidden = !(isHighlighted && row.canForget)

        // 离线行淡化名称/图标/副题（45%）；星标与关闭保持醒目可用。
        let contentAlpha: CGFloat = state == .offline ? 0.45 : 1
        if isHighlighted {
            titleLabel.textColor = .alternateSelectedControlTextColor
            subtitleLabel.textColor = .alternateSelectedControlTextColor.withAlphaComponent(0.8)
            iconView.contentTintColor = .alternateSelectedControlTextColor
            checkmarkView.contentTintColor = .alternateSelectedControlTextColor
            favoriteButton.contentTintColor = isFavorite
                ? .systemYellow
                : .alternateSelectedControlTextColor.withAlphaComponent(0.7)
            forgetButton.contentTintColor = .alternateSelectedControlTextColor.withAlphaComponent(0.7)
        } else {
            titleLabel.textColor = .labelColor.withAlphaComponent(contentAlpha)
            iconView.contentTintColor = .labelColor.withAlphaComponent(contentAlpha)
            subtitleLabel.textColor = .secondaryLabelColor.withAlphaComponent(contentAlpha)
            checkmarkView.contentTintColor = .controlAccentColor
            favoriteButton.contentTintColor = isFavorite
                ? .systemYellow
                : .secondaryLabelColor.withAlphaComponent(0.4)
            forgetButton.contentTintColor = .secondaryLabelColor.withAlphaComponent(0.7)
        }
    }

    /// 卡片段绘制：卡内每行画自己的一段卡背景（填充 + 左右描边）；cardTop
    /// 行另画上缘（含 3pt 内边距区）与顶部圆角，卡下缘恒由广播行画。设备行
    /// 与广播行之间不画细分隔线。
    private func drawCardSegment() {
        let cardRect = NSRect(
            x: MenuMetrics.highlightInsetX,
            y: 0,
            width: bounds.width - MenuMetrics.highlightInsetX * 2,
            height: bounds.height
        )
        let fillPath: NSBezierPath
        let strokePath: NSBezierPath
        if row.cardLayout.contains(.cardTop) {
            fillPath = Self.cardTopEdgePath(in: cardRect)
            strokePath = fillPath
        } else {
            fillPath = NSBezierPath(rect: cardRect)
            strokePath = Self.cardSideEdgesPath(in: cardRect)
        }
        NSColor.labelColor.withAlphaComponent(0.045).setFill()
        fillPath.fill()
        NSColor.labelColor.withAlphaComponent(0.065).setStroke()
        strokePath.lineWidth = 0.5
        strokePath.stroke()
    }

    /// 卡上缘路径：顶部两角按卡圆角画弧，底部两角直角（与下一行相接）。
    private static func cardTopEdgePath(in rect: NSRect) -> NSBezierPath {
        let radius = MenuMetrics.cardCornerRadius
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.minY))
        path.line(to: NSPoint(x: rect.minX, y: rect.maxY - radius))
        path.appendArc(
            withCenter: NSPoint(x: rect.minX + radius, y: rect.maxY - radius),
            radius: radius,
            startAngle: 180,
            endAngle: 90,
            clockwise: true
        )
        path.line(to: NSPoint(x: rect.maxX - radius, y: rect.maxY))
        path.appendArc(
            withCenter: NSPoint(x: rect.maxX - radius, y: rect.maxY - radius),
            radius: radius,
            startAngle: 90,
            endAngle: 0,
            clockwise: true
        )
        path.line(to: NSPoint(x: rect.maxX, y: rect.minY))
        path.close()
        return path
    }

    /// 中段卡路径：只描左右侧边，行与行的接缝处不产生横向描边。
    private static func cardSideEdgesPath(in rect: NSRect) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.minY))
        path.line(to: NSPoint(x: rect.minX, y: rect.maxY))
        path.move(to: NSPoint(x: rect.maxX, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
        return path
    }

    private static func symbolName(forDeviceType deviceType: String) -> String {
        switch deviceType {
        case "mobile": return "iphone"
        case "desktop": return "desktopcomputer"
        case "tablet": return "ipad"
        default: return "iphone"
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    // 点击派发：命中区域来自 DeviceRowHitTesting 纯函数。星标原位翻转、
    // 关闭移除行并关菜单、行主体点击＝切换该组勾选（离线行不可勾选）。
    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let target = DeviceRowHitTesting.target(
            at: point,
            canForget: row.canForget && isRowHighlighted,
            hasFavorite: true
        )

        switch target {
        case .favoriteButton:
            // 星标原位翻转：菜单保持打开，行内立即反映新收藏态。
            if let delegate = NSApp.delegate as? AppDelegate {
                delegate.toggleFavoriteDeviceGroup(row.groupKey)
                reflectFavoriteState(!isFavorite)
            }

        case .forgetButton:
            // 忘记设备：关闭菜单，menuDidClose 挂起的重建移除该行。
            if let delegate = NSApp.delegate as? AppDelegate {
                delegate.forgetDevice(id: row.forgetKey)
                closeEnclosingMenu()
            }

        case .rowBody:
            guard DeviceRowHitTesting.isActionEnabled(
                .rowBody,
                stateOffline: state == .offline
            ) else { return }
            if let delegate = NSApp.delegate as? AppDelegate {
                // 点击＝切换该组选中：多选互不排斥，不触发
                // 连接验证转圈——勾选/取消的对勾即时经集合 didSet 的原
                // 位刷新落位；可达性确认由发送时失败隔离兜底承担。离线行
                // 主体点击不可勾选（既有离线护栏）。
                delegate.toggleDeviceGroupSelection(actionKey: row.actionKey)
            }

        case .none:
            break
        }
    }

    private func reflectFavoriteState(_ favorite: Bool) {
        isFavorite = favorite
        updateFavoriteGlyph()
        needsDisplay = true
    }

    private func updateFavoriteGlyph() {
        favoriteButton.image = NSImage(
            systemSymbolName: isFavorite ? "star.fill" : "star",
            accessibilityDescription: AirLaneLocalization.localized(
                isFavorite ? "Unfavorite" : "Favorite"
            )
        )
    }

    /// 关闭按钮图形：朗读描述按当前语言现取（与 updateFavoriteGlyph 同
    /// 构，语言代次重刷入口共用）。
    private func updateForgetGlyph() {
        forgetButton.image = NSImage(
            systemSymbolName: "xmark.circle.fill",
            accessibilityDescription: AirLaneLocalization.localized("Forget device")
        )
    }

    private func closeEnclosingMenu() {
        enclosingMenuItem?.menu?.cancelTracking()
    }

    // MARK: - Accessibility

    /// 设备行是 VoiceOver 的叶子元素：菜单项 title 已置空，朗读信息全部
    /// 由本视图提供（名称、型号与在线状态、勾选态、是否已收藏），防止
    /// 同一行被读两遍。勾选态朗读用改名键（Row selected / Row not
    /// selected，与既有「Selected」消费点零耦合）。
    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityLabel() -> String? {
        var parts: [String] = [row.title]
        if !row.subtitle.isEmpty {
            parts.append(row.subtitle)
        }
        parts.append(AirLaneLocalization.localized(state == .offline ? "Offline" : "Online"))
        parts.append(AirLaneLocalization.localized(
            state == .connected ? "Row selected" : "Row not selected"
        ))
        if isFavorite {
            parts.append(AirLaneLocalization.localized("Favorite"))
        }
        return parts.joined(separator: ", ")
    }

    /// VoiceOver 操作与鼠标路径同构：切换勾选（菜单保持打开、与点击
    /// 行同一路径，动作名维持行标题现状，不新增键）、收藏/取消
    /// 收藏（原位翻转）、移除设备（注册表条目整档移除并关菜单）、忘记
    /// 设备（清记忆）。离线行的勾选与鼠标点击同样被护栏挡下；移除设备
    /// 无态门槛（与子菜单项恒在场同语义）。
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [
            NSAccessibilityCustomAction(
                name: row.title,
                target: self,
                selector: #selector(accessibilityToggleSelection)
            ),
            NSAccessibilityCustomAction(
                name: AirLaneLocalization.localized(isFavorite ? "Unfavorite" : "Favorite"),
                target: self,
                selector: #selector(accessibilityToggleFavorite)
            ),
            NSAccessibilityCustomAction(
                name: AirLaneLocalization.localized("Remove device"),
                target: self,
                selector: #selector(accessibilityRemoveDevice)
            ),
            NSAccessibilityCustomAction(
                name: AirLaneLocalization.localized("Forget device"),
                target: self,
                selector: #selector(accessibilityForgetDevice)
            )
        ]
    }

    @objc private func accessibilityToggleSelection() -> Bool {
        guard DeviceRowHitTesting.isActionEnabled(.rowBody, stateOffline: state == .offline),
            let delegate = NSApp.delegate as? AppDelegate
        else { return false }
        delegate.toggleDeviceGroupSelection(actionKey: row.actionKey)
        return true
    }

    @objc private func accessibilityToggleFavorite() -> Bool {
        guard let delegate = NSApp.delegate as? AppDelegate else { return false }
        delegate.toggleFavoriteDeviceGroup(row.groupKey)
        reflectFavoriteState(!isFavorite)
        return true
    }

    @objc private func accessibilityForgetDevice() -> Bool {
        guard let delegate = NSApp.delegate as? AppDelegate else { return false }
        delegate.forgetDevice(id: row.forgetKey)
        closeEnclosingMenu()
        return true
    }

    @objc private func accessibilityRemoveDevice() -> Bool {
        guard let delegate = NSApp.delegate as? AppDelegate else { return false }
        delegate.removeDeviceEntry(actionKey: row.actionKey)
        closeEnclosingMenu()
        return true
    }

    /// VoiceOver 焦点变化不保证驱动视图重绘，而「焦点即高亮」由 draw 时
    /// 的 `isAccessibilityFocused()` 查询落地；监听辅助功能焦点分布式通知
    /// 补上重绘一环，使焦点行的关闭按钮即时可见、失焦行即时还原。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(handleAccessibilityFocusChange),
                name: Self.accessibilityFocusChangedNotification,
                object: nil
            )
        } else {
            DistributedNotificationCenter.default().removeObserver(
                self,
                name: Self.accessibilityFocusChangedNotification,
                object: nil
            )
        }
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func handleAccessibilityFocusChange() {
        needsDisplay = true
    }

    private static let accessibilityFocusChangedNotification = Notification.Name(
        "NSAccessibilityFocusedUIElementChanged"
    )
}
