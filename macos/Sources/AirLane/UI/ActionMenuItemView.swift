import Cocoa
import AirLaneConsoleSupport

/// 带图标的动作行：行首 SF Symbol + 标题 + 右侧按键等价。菜单项保留
/// action / target / keyEquivalent / representedObject——键盘等价/回车/
/// VoiceOver 走 NSMenu 原生；鼠标点击由本视图 mouseUp 转发 item.action
/// （视图项不自动派发 action，SDK 头文件与探针实证）。
/// `cardLayout` 含 cardTop 时本行充当卡首行（空态搜索行），画出卡上缘
/// （含 3pt 卡内边距区）与卡背景、描边——与设备卡同一套；默认不画卡缘。
/// 发送动作行可带目标摘要副标题：标题右侧、按键等价左侧的
/// 二级文字色摘要行（单台设备名或 `Send target: \(n) devices`），菜单
/// 打开期间经 `updateSubtitle` 原位刷新。
@MainActor
class ActionMenuItemView: NSView {
    private static let horizontalMargin: CGFloat = 13
    private static let iconSize: CGFloat = 16
    private static let iconTextSpacing: CGFloat = 8
    private static let titleFontSize: CGFloat = 13
    private static let titleWidth: CGFloat = 190
    private static let labelHeight: CGFloat = 18
    private static let subtitleFontSize: CGFloat = 11
    private static let subtitleSpacing: CGFloat = 8

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let keyEquivalentLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let cardLayout: StatusMenuCardLayout

    /// 目标摘要槽位开关：仅发送动作行（发送剪贴板/发送文件…）开启——
    /// 原位刷新入口据此识别哪些动作行需要更新摘要。
    var isTargetSummaryEnabled = false

    /// 行首图标符号名（构建时传入的原始名）：设备行子菜单原位刷新据此
    /// 比对行图标态是否陈旧（NSImage 无符号名回读 API，构建时存名回读）。
    private(set) var symbolName: String = ""

    init(
        title: String,
        symbolName: String,
        keyEquivalent: String = "",
        cardLayout: StatusMenuCardLayout = [],
        subtitle: String? = nil
    ) {
        self.cardLayout = cardLayout
        self.symbolName = symbolName
        // cardTop 行的视图顶部额外带 3pt 卡内边距区，行内容区仍是 28。
        let hasCardTop = cardLayout.contains(.cardTop)
        super.init(frame: NSRect(
            x: 0,
            y: 0,
            width: MenuMetrics.menuWidth,
            height: MenuMetrics.actionRowHeight
                + (hasCardTop ? MenuMetrics.cardPadding : 0)
        ))
        setupContent(title: title, symbolName: symbolName, keyEquivalent: keyEquivalent, subtitle: subtitle)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 行内容区：cardTop 行的顶部 3pt 是卡内边距区，行内容从底部 28pt 起算。
    private var rowContentRect: NSRect {
        if cardLayout.contains(.cardTop) {
            return NSRect(
                x: 0,
                y: 0,
                width: bounds.width,
                height: MenuMetrics.actionRowHeight
            )
        }
        return bounds
    }

    private func setupContent(title: String, symbolName: String, keyEquivalent: String, subtitle: String?) {
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(iconConfig)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.frame = NSRect(
            x: Self.horizontalMargin,
            y: (MenuMetrics.actionRowHeight - Self.iconSize) / 2,
            width: Self.iconSize,
            height: Self.iconSize
        )
        addSubview(iconView)

        let titleX = Self.horizontalMargin + Self.iconSize + Self.iconTextSpacing
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: Self.titleFontSize)
        titleLabel.textColor = .labelColor
        titleLabel.frame = NSRect(
            x: titleX,
            y: (MenuMetrics.actionRowHeight - Self.labelHeight) / 2,
            width: Self.titleWidth,
            height: Self.labelHeight
        )
        addSubview(titleLabel)

        // 按键等价：样式对齐系统行——⌘ 前缀 + 单字符，右对齐二级文字色。
        var keyEquivalentWidth: CGFloat = 0
        if !keyEquivalent.isEmpty {
            // 展示字符统一大写，对齐原生 NSMenu 渲染惯例（keyEquivalent 串大小写=Shift 语义，与展示无关）。
            keyEquivalentLabel.stringValue = "\u{2318}" + keyEquivalent.uppercased()
            keyEquivalentLabel.font = .systemFont(ofSize: Self.titleFontSize)
            keyEquivalentLabel.textColor = .secondaryLabelColor
            // 帧宽口径=渲染 cellSize（含 cell 4pt 内边距，防右缘尾 glyph 裁
            // 剪）：与设备行名称截断同族根因（字面度量帧宽不含 cell 内
            // 边距、必截尾 glyph，探针实证）；4pt 为 NSTextFieldCell 渲
            // 染探针实证的通用 cell 口径（复用 DeviceRowTitleWidth，非
            // 设备行专属），cell 缺席时按 intrinsic + 4 折算回退。
            let measuredKeyWidth: CGFloat
            if let keyCell = keyEquivalentLabel.cell {
                measuredKeyWidth = keyCell.cellSize(
                    forBounds: NSRect(
                        x: 0,
                        y: 0,
                        width: CGFloat.greatestFiniteMagnitude,
                        height: CGFloat.greatestFiniteMagnitude
                    )
                ).width
            } else {
                measuredKeyWidth = keyEquivalentLabel.intrinsicContentSize.width
                    + DeviceRowTitleWidth.cellHorizontalPadding
            }
            let keyWidth = ceil(measuredKeyWidth)
            keyEquivalentLabel.frame = NSRect(
                x: MenuMetrics.menuWidth - Self.horizontalMargin - keyWidth,
                y: (MenuMetrics.actionRowHeight - Self.labelHeight) / 2,
                width: keyWidth,
                height: Self.labelHeight
            )
            addSubview(keyEquivalentLabel)
            keyEquivalentWidth = keyWidth
        }

        // 目标摘要副标题：标题右侧到按键等价之间的右对齐二级文字色
        // 槽位；无摘要时不显示（槽位保留宽度供原位刷新写入）。
        let subtitleTrailingEdge = MenuMetrics.menuWidth - Self.horizontalMargin
            - keyEquivalentWidth
            - (keyEquivalentWidth > 0 ? Self.subtitleSpacing : 0)
        let subtitleLeadingEdge = Self.horizontalMargin + Self.iconSize + Self.iconTextSpacing
            + Self.titleWidth + Self.subtitleSpacing
        subtitleLabel.font = .systemFont(ofSize: Self.subtitleFontSize)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .right
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.frame = NSRect(
            x: subtitleLeadingEdge,
            y: (MenuMetrics.actionRowHeight - 14) / 2 + 1,
            width: max(subtitleTrailingEdge - subtitleLeadingEdge, 1),
            height: 14
        )
        addSubview(subtitleLabel)
        updateSubtitle(subtitle)
    }

    /// 目标摘要原位刷新：菜单打开期间随多选集合变化重写摘要文本；nil
    /// 隐藏槽位。
    func updateSubtitle(_ text: String?) {
        subtitleLabel.stringValue = text ?? ""
        subtitleLabel.isHidden = text == nil
        needsDisplay = true
    }

    /// 差分重建的就地更新：行型序稳定下按键等价与卡布局恒定，就地更
    /// 新题、图标与摘要（语言切换、Web 状态模式切换、发送目标摘要变
    /// 化）；全部等价时短路（图标符号 NSImage 构造有度量成本）。
    func configure(title: String, symbolName newSymbolName: String, subtitle: String? = nil) {
        let currentSubtitle = subtitleLabel.isHidden ? nil : subtitleLabel.stringValue
        guard titleLabel.stringValue != title
            || symbolName != newSymbolName
            || currentSubtitle != subtitle else { return }
        if symbolName != newSymbolName {
            symbolName = newSymbolName
            let iconConfig = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            iconView.image = NSImage(systemSymbolName: newSymbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(iconConfig)
        }
        titleLabel.stringValue = title
        updateSubtitle(subtitle)
    }

    // 视图项不自动派发 item.action（SDK NSMenuItem.h：视图正常接收
    // 鼠标与键盘事件，AppKit 不替视图触发 action）——点击靠本转发落地。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    // 点击派发：先请求菜单收尾，action 延后一个主队列节拍再派发。
    // cancelTracking 只是请求收尾，tracking 会话要等 mouseUp 返回后才
    // unwind——若在 mouseUp 栈内同步派发，runModal 类动作（文件面板）
    // 会把模态循环嵌进未退出的 tracking 会话，事件被 tracking 截获，
    // 面板不可交互成隐形模态，主线程死等。主队列块只在 common mode
    // 排空，天然落在 tracking 收尾之后，模态在干净的 runloop 节拍上
    // 打开。action 为 nil 或行禁用的状态行（webShareStatus、
    // searchingDevices 空态等）静默返回、菜单保持打开，不误关。
    override func mouseUp(with event: NSEvent) {
        guard let item = enclosingMenuItem, item.isEnabled,
              let action = item.action, let menu = item.menu else { return }
        let target = item.target
        menu.cancelTracking()
        DispatchQueue.main.async {
            NSApp.sendAction(action, to: target, from: item)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let isHighlighted = enclosingMenuItem?.isHighlighted == true

        // 卡缘：本行充当卡首行时画卡上缘与卡背景（圆角 10、填充文字色
        // 4.5%、描边 0.5pt 文字色 6.5%）；卡的水平范围与行内高亮同用
        // highlightInsetX，行高亮恰好填满卡内宽。底部两角保持直角，与
        // 下一行（画卡下缘）相接。
        if cardLayout.contains(.cardTop) {
            let cardRect = NSRect(
                x: MenuMetrics.highlightInsetX,
                y: 0,
                width: bounds.width - MenuMetrics.highlightInsetX * 2,
                height: bounds.height
            )
            let cardPath = Self.cardTopEdgePath(in: cardRect)
            NSColor.labelColor.withAlphaComponent(0.045).setFill()
            cardPath.fill()
            NSColor.labelColor.withAlphaComponent(0.065).setStroke()
            cardPath.lineWidth = 0.5
            cardPath.stroke()
        }

        // 高亮：读宿主菜单项的 isHighlighted 画系统选中底（内缩 6/1、
        // 圆角 6），文字与图标切反白选中色——与系统行一致。
        if isHighlighted {
            let highlightRect = rowContentRect.insetBy(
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

        let titleColor: NSColor = isHighlighted
            ? .alternateSelectedControlTextColor
            : .labelColor
        let symbolColor: NSColor = isHighlighted
            ? .alternateSelectedControlTextColor
            : .secondaryLabelColor
        iconView.contentTintColor = symbolColor
        titleLabel.textColor = titleColor
        keyEquivalentLabel.textColor = symbolColor
        subtitleLabel.textColor = symbolColor
    }

    /// 卡上缘路径：顶部两角按卡圆角画弧，底部两角直角。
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
}
