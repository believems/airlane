import AirLaneConsoleSupport
import Cocoa

/// 广播行：卡内末行（恒画卡片下缘）。行首广播图标 +「所有设备（广播）」，
/// 集合含广播键时行尾对勾。菜单项无 action，点击由 mouseUp 派发：
/// 「全部设备」快捷全选 toggle——勾选置集合为 `[broadcast]`（全选意图，
/// 其他成员清除）、取消勾选集合为空；菜单保持打开，对勾经集合 didSet
/// 的原位刷新即时落位（点击不走连接验证模拟）。
@MainActor
class BroadcastMenuItemView: NSView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let checkmarkView = NSImageView()
    /// 标题最近一次呈现时的语言代次：标题键固定在行内、不经行数据传
    /// 入，代次不匹配时标题须重取本地化。
    private var currentLanguageTag: String

    var state: DeviceMenuItemView.ConnectionState = .idle {
        didSet {
            updateContent()
        }
    }

    init(state: DeviceMenuItemView.ConnectionState) {
        currentLanguageTag = AirLaneLocalization.languageTag
        // 卡内末行：底部额外带 3pt 卡内边距区，行内容区仍是 30。
        super.init(frame: NSRect(
            x: 0,
            y: 0,
            width: MenuMetrics.menuWidth,
            height: MenuMetrics.deviceRowHeight + MenuMetrics.cardPadding
        ))
        setupContent()
        self.state = state
        updateContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 差分重建的就地更新：连接态走 state 写入（didSet 驱动图标与对
    /// 勾联动），语言代次变化时重写标题；全等时短路。
    func configure(state newState: DeviceMenuItemView.ConnectionState) {
        let languageChanged = AirLaneLocalization.languageTag != currentLanguageTag
        guard languageChanged || newState != state else { return }
        if languageChanged {
            currentLanguageTag = AirLaneLocalization.languageTag
            titleLabel.stringValue = AirLaneLocalization.localized("All Devices (Broadcast)")
        }
        if newState != state {
            state = newState
        }
    }

    /// 行内容区：底部 3pt 是卡内边距区，行内容从顶部 30pt 起算。
    private var contentRect: NSRect {
        NSRect(
            x: 0,
            y: MenuMetrics.cardPadding,
            width: bounds.width,
            height: MenuMetrics.deviceRowHeight
        )
    }

    private func setupContent() {
        let iconY = contentRect.minY + (MenuMetrics.deviceRowHeight - 16) / 2

        iconView.image = NSImage(
            systemSymbolName: "dot.radiowaves.left.and.right",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
        iconView.contentTintColor = .labelColor
        iconView.frame = NSRect(x: 13, y: iconY, width: 16, height: 16)
        addSubview(iconView)

        titleLabel.stringValue = AirLaneLocalization.localized("All Devices (Broadcast)")
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        // 行尾对勾与设备行星标同列，标题宽度止于对勾槽位之前。
        let checkmarkColumnX = DeviceRowHitTesting.favoriteButtonRect.minX
        titleLabel.frame = NSRect(
            x: 37,
            y: contentRect.minY + 7,
            width: checkmarkColumnX - 6 - 37,
            height: 16
        )
        addSubview(titleLabel)

        checkmarkView.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        checkmarkView.contentTintColor = .controlAccentColor
        checkmarkView.frame = NSRect(x: checkmarkColumnX, y: iconY, width: 16, height: 16)
        checkmarkView.isHidden = true
        addSubview(checkmarkView)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.frame = NSRect(x: 13, y: iconY, width: 16, height: 16)
        addSubview(spinner)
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
    }

    override func draw(_ dirtyRect: NSRect) {
        drawCardBottomEdge()

        let isHighlighted = enclosingMenuItem?.isHighlighted == true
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

        if isHighlighted {
            titleLabel.textColor = .alternateSelectedControlTextColor
            iconView.contentTintColor = .alternateSelectedControlTextColor
            checkmarkView.contentTintColor = .alternateSelectedControlTextColor
        } else {
            titleLabel.textColor = .labelColor
            iconView.contentTintColor = .labelColor
            checkmarkView.contentTintColor = .controlAccentColor
        }
    }

    /// 卡下缘路径：底部两角按卡圆角画弧，顶部两角直角（与上一行相接）。
    private func drawCardBottomEdge() {
        let cardRect = NSRect(
            x: MenuMetrics.highlightInsetX,
            y: 0,
            width: bounds.width - MenuMetrics.highlightInsetX * 2,
            height: bounds.height
        )
        let radius = MenuMetrics.cardCornerRadius
        let path = NSBezierPath()
        path.move(to: NSPoint(x: cardRect.minX, y: cardRect.maxY))
        path.line(to: NSPoint(x: cardRect.minX, y: cardRect.minY + radius))
        path.appendArc(
            withCenter: NSPoint(x: cardRect.minX + radius, y: cardRect.minY + radius),
            radius: radius,
            startAngle: 180,
            endAngle: 270,
            clockwise: false
        )
        path.line(to: NSPoint(x: cardRect.maxX - radius, y: cardRect.minY))
        path.appendArc(
            withCenter: NSPoint(x: cardRect.maxX - radius, y: cardRect.minY + radius),
            radius: radius,
            startAngle: 270,
            endAngle: 0,
            clockwise: false
        )
        path.line(to: NSPoint(x: cardRect.maxX, y: cardRect.maxY))
        path.close()
        NSColor.labelColor.withAlphaComponent(0.045).setFill()
        path.fill()
        NSColor.labelColor.withAlphaComponent(0.065).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseUp(with event: NSEvent) {
        if let delegate = NSApp.delegate as? AppDelegate {
            delegate.toggleBroadcastSelection()
        }
    }

    // MARK: - Accessibility

    /// 广播行是 VoiceOver 的叶子元素：菜单项 title 已置空，朗读由本视图
    /// 提供（标题与当前目标态），防止同一行被读两遍。
    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityLabel() -> String? {
        var parts: [String] = [AirLaneLocalization.localized("All Devices (Broadcast)")]
        if state == .connected {
            parts.append(AirLaneLocalization.localized("Selected"))
        }
        return parts.joined(separator: ", ")
    }

    /// VoiceOver 操作与鼠标路径同构：快捷全选 toggle（菜单保持打开）。
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [
            NSAccessibilityCustomAction(
                name: AirLaneLocalization.localized("All Devices (Broadcast)"),
                target: self,
                selector: #selector(accessibilitySelectAsTarget)
            )
        ]
    }

    @objc private func accessibilitySelectAsTarget() -> Bool {
        guard let delegate = NSApp.delegate as? AppDelegate else { return false }
        delegate.toggleBroadcastSelection()
        return true
    }
}
