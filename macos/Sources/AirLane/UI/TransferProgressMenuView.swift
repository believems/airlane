import AirLaneConsoleSupport
import Cocoa

/// 传输进行中卡片：一个菜单项挂整卡容器（卡本体不可点、不高亮，行尾取
/// 消按钮除外）。卡内逐行：行首传输图标（强调色）+ 方向文案 + 右侧等宽数
/// 字百分比 + 行下方 5pt 进度条；排队中（queued）行的百分比区显示 `Queued`
/// 键文案、进度条保持 0（无有效进度可显，出队开始传输后经原位刷新切回百
/// 分比）；超出行数上限的传输聚合为卡尾计数行（queued 行同样计入，聚合行
/// 无单卡 id 故不带取消入口），菜单不被并行传输撑出屏幕。进度经
/// `updateProgress(activeProgressByID:)` 原位写入现存视图，不经菜单重建；
/// 传输结束后卡片消失走菜单重建路径（打开期间沿用刷新挂起语义，终态子行
/// 停在完成值）。
///
/// 行尾取消入口 hover 显现：默认态行尾只有百分比/排队文案（与无取消入口
/// 的布局逐像素一致），悬停某行时该行 ✕ 与百分比/排队文案在行尾交叉淡入
/// 淡出（NSAnimationContext 0.15s）。逐行 NSTrackingArea（.activeAlways——
/// 菜单窗口非 key window，标准模式收不到跟踪事件）驱动行内 hover 态；✕
/// 按钮自带按钮级 tracking area 管悬停提色与手型光标，指针落在 ✕ 上时仍
/// 在行区域之内，按钮保持显现。取消回调经 `onCancel` 注入（宿主接
/// `AppDelegate.cancelTransfer`）：按钮点击先收菜单再延后一拍派发回调，
/// 与动作行的 mouseUp 转发同模式（tracking 栈内同步派发会把后续工作嵌进
/// 未退出的菜单 tracking 会话）。隐形态按钮不可交互也不可朗读
/// （hitTest 与朗读资格随 alpha 阈值翻转），悬停显形后恢复。
@MainActor
class TransferProgressMenuView: NSView {
    private static let horizontalMargin: CGFloat = 13
    private static let percentLabelWidth: CGFloat = 40
    /// 卡尾聚合计数行的高度。
    private static let overflowRowHeight: CGFloat = 24
    /// 行尾 ✕ 取消按钮的边长（点击区，12pt 符号居中其中）。
    private static let cancelButtonSize: CGFloat = 20
    /// hover 显隐交叉淡入淡出时长。
    private static let hoverFadeDuration: TimeInterval = 0.15
    /// 行 tracking area userInfo 中行卡 id 的键。
    private static let rowCardIDUserInfoKey = "rowCardID"

    private var percentLabelsByID: [UUID: NSTextField] = [:]
    private var progressBarsByID: [UUID: RoundedProgressView] = [:]
    private var cancelButtonsByID: [UUID: TransferCancelButton] = [:]
    private var currentCards: [StatusMenuTransferCard] = []
    private var currentOverflowCount: Int = 0
    /// 卡内文案最近一次构建时的语言代次：卡集合与聚合计数等价短路键
    /// 不含语言，代次不匹配时卡内本地化文案须重建重取。
    private var currentLanguageTag = ""

    /// 行尾 ✕ 取消回调：宿主构建时注入一次（`rebuild` 只换卡内子视图，
    /// 闭包随视图终身有效），按钮点击以行卡 id 派发。
    var onCancel: ((UUID) -> Void)?

    init(cards: [StatusMenuTransferCard], overflowCount: Int) {
        super.init(frame: .zero)
        rebuild(cards: cards, overflowCount: overflowCount)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 差分重建的就地更新：卡内子行集合（会话增删、排队态翻转、对端
    /// 名变化）、聚合计数或语言代次变化时重建卡内子视图并重算卡高（语
    /// 言切换后方向文案、排队文案与聚合计数须按新语言重取）；全等时
    /// 短路——进度数值不走本通道（打开期间走 updateProgress 原位写入）。
    func configure(cards: [StatusMenuTransferCard], overflowCount: Int) {
        let languageChanged = AirLaneLocalization.languageTag != currentLanguageTag
        guard languageChanged
            || cards != currentCards
            || overflowCount != currentOverflowCount else { return }
        rebuild(cards: cards, overflowCount: overflowCount)
    }

    /// 卡内子视图重建（init 与差分就地共用）：先清场（现存子视图移
    /// 除、索引字典与行 tracking area 重置），再按卡集合自底向上逐行布
    /// 置并重算卡高。每行挂一个行级 tracking area（userInfo 携行卡 id）
    /// 驱动该行 ✕ 的 hover 显隐；✕ 按钮常驻行尾但初始隐形。
    private func rebuild(cards: [StatusMenuTransferCard], overflowCount: Int) {
        subviews.forEach { $0.removeFromSuperview() }
        trackingAreas.forEach { removeTrackingArea($0) }
        percentLabelsByID = [:]
        progressBarsByID = [:]
        cancelButtonsByID = [:]

        let hasOverflowRow = overflowCount > 0

        // 卡内自下而上逐行布置（AppKit 原点在左下角）：末行贴底，逐行
        // 上移；overflowCount > 0 时最底部是聚合计数行。
        var rowBottom = hasOverflowRow ? Self.overflowRowHeight : 0
        if hasOverflowRow {
            let overflowLabel = NSTextField(labelWithString: "")
            overflowLabel.stringValue = AirLaneLocalization.localized(
                "\(overflowCount) more transfers..."
            )
            overflowLabel.font = .systemFont(ofSize: 11)
            overflowLabel.textColor = .secondaryLabelColor
            overflowLabel.frame = NSRect(
                x: Self.horizontalMargin,
                y: 5,
                width: MenuMetrics.menuWidth - Self.horizontalMargin * 2,
                height: 14
            )
            addSubview(overflowLabel)
        }

        for card in cards.reversed() {
            let rowMinY = rowBottom
            let rowHeight = MenuMetrics.transferRowHeight
            let textLineY = rowMinY + 17

            let iconView = NSImageView()
            iconView.image = NSImage(
                systemSymbolName: "arrow.triangle.2.circlepath",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
            iconView.contentTintColor = .controlAccentColor
            iconView.frame = NSRect(x: Self.horizontalMargin, y: textLineY, width: 16, height: 16)
            addSubview(iconView)

            let directionLabel = NSTextField(labelWithString: "")
            directionLabel.stringValue = card.isOutgoing
                ? AirLaneLocalization.localized("Sending to \(card.peerName)...")
                : AirLaneLocalization.localized("Receiving from \(card.peerName)...")
            directionLabel.font = .systemFont(ofSize: 12, weight: .medium)
            directionLabel.textColor = .labelColor
            directionLabel.lineBreakMode = .byTruncatingTail
            directionLabel.frame = NSRect(
                x: Self.horizontalMargin + 16 + 8,
                y: textLineY,
                width: MenuMetrics.menuWidth - Self.horizontalMargin * 2 - 16 - 8
                    - Self.percentLabelWidth - 6,
                height: 16
            )
            addSubview(directionLabel)

            let percentLabel = NSTextField(labelWithString: "0%")
            percentLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            percentLabel.textColor = .secondaryLabelColor
            percentLabel.alignment = .right
            if card.isQueued {
                // queued 行：百分比区显示排队文案（非插值键直取表值）。
                percentLabel.stringValue = AirLaneLocalization.localized("Queued")
            }
            percentLabel.frame = NSRect(
                x: MenuMetrics.menuWidth - Self.horizontalMargin - Self.percentLabelWidth,
                y: textLineY,
                width: Self.percentLabelWidth,
                height: 16
            )
            addSubview(percentLabel)
            percentLabelsByID[card.id] = percentLabel

            // 行尾 ✕ 取消：与百分比区右缘对齐叠放，hover 该行时与百分比/
            // 排队文案交叉淡入淡出（隐形态 hitTest 返回 nil，不吞行尾点击）；
            // 点击经 onCancel 派发行卡 id，按钮 target 指自身。
            let cancelButton = TransferCancelButton(frame: NSRect(
                x: MenuMetrics.menuWidth - Self.horizontalMargin - Self.cancelButtonSize,
                y: textLineY - 2,
                width: Self.cancelButtonSize,
                height: Self.cancelButtonSize
            ))
            cancelButton.onCancelTap = { [weak self] in
                self?.onCancel?(card.id)
            }
            addSubview(cancelButton)
            cancelButtonsByID[card.id] = cancelButton

            // 行级 hover 追踪：悬停该行 → ✕ 显现，移出 → 收回。.activeAlways
            // 必需（菜单窗口非 key window）。
            addTrackingArea(NSTrackingArea(
                rect: NSRect(x: 0, y: rowMinY, width: MenuMetrics.menuWidth, height: rowHeight),
                options: [.mouseEnteredAndExited, .activeAlways],
                owner: self,
                userInfo: [Self.rowCardIDUserInfoKey: card.id]
            ))

            let progressBar = RoundedProgressView(
                frame: NSRect(
                    x: Self.horizontalMargin,
                    y: rowMinY + 6,
                    width: MenuMetrics.menuWidth - Self.horizontalMargin * 2,
                    height: 5
                )
            )
            progressBar.trackColor = .labelColor.withAlphaComponent(0.1)
            progressBar.barColors = [.controlAccentColor]
            addSubview(progressBar)
            progressBarsByID[card.id] = progressBar

            rowBottom += rowHeight
        }

        currentCards = cards
        currentOverflowCount = overflowCount
        currentLanguageTag = AirLaneLocalization.languageTag
        frame = NSRect(
            x: 0,
            y: 0,
            width: MenuMetrics.menuWidth,
            height: CGFloat(cards.count) * MenuMetrics.transferRowHeight
                + (hasOverflowRow ? Self.overflowRowHeight : 0)
        )
    }

    // MARK: 行级 hover 显隐

    override func mouseEntered(with event: NSEvent) {
        guard let id = Self.rowCardID(for: event) else { return }
        setRowCancelVisible(id, visible: true)
    }

    override func mouseExited(with event: NSEvent) {
        guard let id = Self.rowCardID(for: event) else { return }
        setRowCancelVisible(id, visible: false)
    }

    private static func rowCardID(for event: NSEvent) -> UUID? {
        event.trackingArea?.userInfo?[rowCardIDUserInfoKey] as? UUID
    }

    /// 行尾 ✕ 与百分比/排队文案原位交叉淡入淡出：hover 行显示 ✕ 隐去文
    /// 案，移出反向恢复。进出交叉无状态竞争——两动画各作用于自己的子视
    /// 图，快速切换由最后一次动画收敛到目标值。
    private func setRowCancelVisible(_ id: UUID, visible: Bool) {
        guard let label = percentLabelsByID[id],
              let button = cancelButtonsByID[id] else { return }
        button.setAccessibilityElement(visible)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.hoverFadeDuration
            label.animator().alphaValue = visible ? 0 : 1
            button.animator().alphaValue = visible ? 1 : 0
        }
    }

    /// 按活动进度表更新各子行的百分比与进度条；仍处排队态的子行百分比区
    /// 恒显 `Queued` 文案、进度条归零（出队开始传输后切回百分比）；表里
    /// 查不到的子行保持原值（传输终态停在完成值，卡片消失走菜单重建路径）。
    /// hover 中被 ✕ 顶替的行照常写入，alpha 恢复后即呈现新值。
    func updateProgress(activeProgressByID: [UUID: Double], activeQueuedIDs: Set<UUID> = []) {
        for (id, progress) in activeProgressByID {
            guard let percentLabel = percentLabelsByID[id] else { continue }
            if activeQueuedIDs.contains(id) {
                percentLabel.stringValue = AirLaneLocalization.localized("Queued")
                progressBarsByID[id]?.progress = 0
                continue
            }
            percentLabel.stringValue = "\(Int(progress * 100))%"
            progressBarsByID[id]?.progress = progress
        }
    }
}

/// 行尾 ✕ 取消按钮：无框纯符号（12pt xmark），隐形态 alphaValue 0、
/// hitTest 返回 nil（不吞行尾点击）；悬停提色至 labelColor 并切手型光标
/// （按钮级 tracking area，.activeAlways 同因菜单窗口非 key window）。
/// 菜单项内子控件正常接收鼠标事件（动作行/设备行的 mouseUp 转发同走此
/// 链），按钮 action 在自身 mouseUp 栈内同步发出——先请求菜单收尾再把
/// 回调延后一拍派发，与动作行转发模式一致：cancelTracking 只请求收尾，
/// tracking 会话等 mouseUp 返回后才 unwind，同步派发会把取消副作用嵌进
/// 未退出的 tracking 会话。
private final class TransferCancelButton: NSButton {
    /// 点击回调：宿主行以闭包捕获行卡 id 注入。
    var onCancelTap: (() -> Void)?
    /// alpha 阈值：低于此值按钮视作隐形（hitTest 不命中）。
    private static let visibleAlphaThreshold: CGFloat = 0.5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setButtonType(.momentaryChange)
        isBordered = false
        bezelStyle = .inline
        imagePosition = .imageOnly
        image = NSImage(
            systemSymbolName: "xmark",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        contentTintColor = .secondaryLabelColor
        alphaValue = 0
        target = self
        action = #selector(cancelTapped)
        setAccessibilityLabel(AirLaneLocalization.localized("Cancel transfer"))
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 隐形态不参与命中：alpha 低于阈值时返回 nil，hover 显形后恢复按钮。
    override func hitTest(_ point: NSPoint) -> NSView? {
        alphaValue < Self.visibleAlphaThreshold ? nil : super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        contentTintColor = .labelColor
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        contentTintColor = .secondaryLabelColor
        needsDisplay = true
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    @objc private func cancelTapped() {
        guard let menu = enclosingMenuItem?.menu else { return }
        menu.cancelTracking()
        let action = onCancelTap
        DispatchQueue.main.async {
            action?()
        }
    }
}
