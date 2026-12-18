import AirLaneConsoleSupport
import Cocoa

/// 传输进行中卡片：一个菜单项挂整卡容器（卡不可点、不高亮，故单 item 可
/// 行）。卡内逐行：行首传输图标（强调色）+ 方向文案 + 右侧等宽数字百分
/// 比 + 行下方 5pt 进度条；排队中（queued）行的百分比区显示 `Queued` 键
/// 文案、进度条保持 0（无有效进度可显，出队开始传输后经原位刷新切回百分
/// 比）；超出行数上限的传输聚合为卡尾计数行（queued 行同样计入），菜单
/// 不被并行传输撑出屏幕。进度经 `updateProgress(activeProgressByID:)` 原
/// 位写入现存视图，不经菜单重建；传输结束后卡片消失走菜单重建路径（打开
/// 期间沿用刷新挂起语义，终态子行停在完成值）。
@MainActor
class TransferProgressMenuView: NSView {
    private static let horizontalMargin: CGFloat = 13
    private static let percentLabelWidth: CGFloat = 40
    /// 卡尾聚合计数行的高度。
    private static let overflowRowHeight: CGFloat = 24

    private var percentLabelsByID: [UUID: NSTextField] = [:]
    private var progressBarsByID: [UUID: RoundedProgressView] = [:]
    private var currentCards: [StatusMenuTransferCard] = []
    private var currentOverflowCount: Int = 0
    /// 卡内文案最近一次构建时的语言代次：卡集合与聚合计数等价短路键
    /// 不含语言，代次不匹配时卡内本地化文案须重建重取。
    private var currentLanguageTag = ""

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
    /// 除、索引字典重置），再按卡集合自底向上逐行布置并重算卡高。
    private func rebuild(cards: [StatusMenuTransferCard], overflowCount: Int) {
        subviews.forEach { $0.removeFromSuperview() }
        percentLabelsByID = [:]
        progressBarsByID = [:]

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

    /// 按活动进度表更新各子行的百分比与进度条；仍处排队态的子行百分比区
    /// 恒显 `Queued` 文案、进度条归零（出队开始传输后切回百分比）；表里
    /// 查不到的子行保持原值（传输终态停在完成值，卡片消失走菜单重建路径）。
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
