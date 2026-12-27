import Cocoa
import AirLaneConsoleSupport
import AirLaneDiscoverySupport
import AirLaneRuntimeCore

// 状态栏菜单的装配与生命周期集中在此：从运行时状态收集快照
// （makeStatusMenuSnapshot）、经 StatusMenuRowPlan 行模型生成行序、逐行产出
// NSMenuItem（makeMenuItem 工厂），以及菜单重建与打开期间的刷新挂起、
// NSMenuDelegate 事件。设备分组的纯数据整形（DeviceGroupViewModel 家族）也在
// 此；点击之后的连接、收藏与忘记动作实现留在 main.swift——同一条动作路径也
// 服务非菜单入口。

@MainActor
extension AppDelegate {
    struct DeviceGroupViewModel {
        let key: String
        let primary: Device
        let candidates: [Device]
    }

    /// 设备组键（决策 25+29）：HTTPS 对端按归一化指纹成键（对端改名不
    /// 漂移），HTTP 对端（指纹跨启动随机漂移）降级 alias|model|type 复合
    /// 键保稳定。实现与迁移器同源（AirLaneRuntimeCore DeviceGroupKey）。
    func deviceGroupKey(for device: Device) -> String {
        DeviceGroupKey.key(
            fingerprint: device.id,
            alias: device.alias,
            deviceModel: device.deviceModel,
            deviceType: device.deviceType,
            https: device.https
        )
    }

    func buildDeviceGroups() -> [DeviceGroupViewModel] {
        let remoteDevices = devices.values.filter {
            !DiscoveryIdentity.fingerprintsMatch($0.id, fingerprint)
        }
        let grouped = Dictionary(grouping: remoteDevices, by: { deviceGroupKey(for: $0) })
        let groups: [DeviceGroupViewModel] = grouped.compactMap { groupKey, candidates in
            // 组内候选按 lastSeen 降序：主候选（组行呈现与勾选对勾落
            // 点）取最新一台；指纹键组恒单候选，复合键组（HTTP 对端同
            // 名设备）可多候选分行呈现。
            let sorted = candidates.sorted { $0.lastSeen > $1.lastSeen }
            guard let primary = sorted.first else { return nil }
            return DeviceGroupViewModel(
                key: groupKey,
                primary: primary,
                candidates: sorted
            )
        }

        return groups.sorted {
            let lhsName = $0.primary.alias.lowercased()
            let rhsName = $1.primary.alias.lowercased()
            if lhsName == rhsName {
                return $0.primary.lastSeen > $1.primary.lastSeen
            }
            return lhsName < rhsName
        }
    }

    func isDeviceOnline(_ device: Device, now: Date = Date()) -> Bool {
        now.timeIntervalSince(device.lastSeen) <= deviceOnlineTimeout
    }

    func displayTitle(for group: DeviceGroupViewModel) -> String {
        displayName(for: group.primary)
    }
    
    func displaySubtitle(for group: DeviceGroupViewModel) -> String {
        if isAndroidModuleDevice(group.primary) {
            // 副标题中性：双匹配下对端别名可能是 airlane 或 airsend 前缀
            return "companion module"
        }
        return group.primary.deviceModel ?? ""
    }
    
    func displaySubtitle(for candidate: Device) -> String {
        "\(candidate.ip) • \(shortFingerprint(candidate.id))"
    }

    // Favorite groups persist by device group key (normalized fingerprint
    // for HTTPS peers, composite alias|model|type for HTTP peers), the same
    // key the remembered-device history and the selection state use, so the
    // pinning marker survives restarts and peer renames while matching how
    // menu rows are grouped.
    func isFavoriteGroup(_ groupKey: String) -> Bool {
        runtimeConfiguration.favoriteDevices.contains(groupKey)
    }

    /// 从运行时状态收集菜单快照：胶囊文案键、等待标记、Web 分享态与地址、
    /// 收藏/已知/多选集合键、设备分组镜像与进行中的传输（按开始时间升序）。
    /// 哪些行在什么条件下出现由 `StatusMenuRowPlan` 决定——快照只提供事实。
    private func makeStatusMenuSnapshot() -> StatusMenuSnapshot {
        let deviceGroups = makeStatusMenuDeviceGroups()
        let activeTransfers = runtimeTransfersByID.values
            .filter { !$0.status.isTerminal }
            .sorted { $0.startedAt < $1.startedAt }
            .map { record in
                StatusMenuTransferCard(
                    id: record.id,
                    isOutgoing: record.direction == .outgoing,
                    peerName: displayName(forPeer: record.peer),
                    isQueued: record.status == .queued
                )
            }
        return StatusMenuSnapshot(
            receiveStatusTextKey: runtimeConfiguration.receivePolicy.menuStatusTextKey,
            isRequestingInBackground: isRequestingInBackground,
            webShareActive: webShareStateCache.active,
            webShareMode: webShareStateCache.mode == .receive ? .receive : .share,
            webShareAddress: webShareLinkURLs.first,
            webShareListenError: webShareListenError,
            transferListenError: transferListenFailureKind.map {
                AirLaneLocalization.localized($0.menuSummaryKey)
            },
            favoriteGroupKeys: Set(runtimeConfiguration.favoriteDevices),
            knownGroupKeys: historyDeviceGroupKeys,
            selectedGroupKeys: selectedDeviceGroupKeys,
            broadcastKey: broadcastSelectionKey,
            connectingKey: connectingSelectionKey,
            deviceGroups: deviceGroups,
            transfersInProgress: activeTransfers
        )
    }

    /// 设备分组到快照镜像的整形（快照与发送摘要共用）。多候选组（HTTP
    /// 对端同名复合键组）与单候选组同构；分行与否由
    /// `StatusMenuRowPlan` 按候选数决定。
    private func makeStatusMenuDeviceGroups() -> [StatusMenuDeviceGroup] {
        buildDeviceGroups().map { group in
            StatusMenuDeviceGroup(
                key: group.key,
                title: displayTitle(for: group),
                subtitle: displaySubtitle(for: group),
                deviceType: group.primary.deviceType ?? "",
                primaryID: group.primary.id,
                candidates: group.candidates.map { candidate in
                    StatusMenuDeviceCandidate(
                        id: candidate.id,
                        actionKey: deviceSelectionActionKey(candidate.id),
                        subtitle: displaySubtitle(for: candidate),
                        isOnline: isDeviceOnline(candidate)
                    )
                }
            )
        }
    }

    /// 发送动作行的目标摘要副标题：集合含 broadcast 或多台 →
    /// `Send target: \(n) devices`（`\(n)` 占位替换）；单台 → 设备名；
    /// 空集合或选中键全部离线 → 无副标题。口径决策在
    /// `StatusMenuRowPlan.sendTargetSummary`（SelfTest 覆盖），本层只做
    /// 文案与插值落地。
    private func sendTargetSummaryText() -> String? {
        let onlineGroups = makeStatusMenuDeviceGroups()
            .filter { group in group.candidates.contains { $0.isOnline } }
        switch StatusMenuRowPlan.sendTargetSummary(
            selectedGroupKeys: selectedDeviceGroupKeys,
            broadcastKey: broadcastSelectionKey,
            onlineGroups: onlineGroups
        ) {
        case .hidden:
            return nil
        case .singleDevice(let title):
            return title
        case .deviceCount(let count):
            return AirLaneLocalization.localized("Send target: \\(n) devices")
                .replacingOccurrences(of: "\\(n)", with: "\(count)")
        }
    }

    /// 行模型到 NSMenuItem 的工厂。带 action 的行保留选择器与按键等价
    /// （动作行点击靠视图 mouseUp 转发 item.action，键盘等价/回车/
    /// VoiceOver 走 NSMenu 原生，title 保留本地化串供回退渲染）；设备行
    /// 与广播行的 title 置空、无 action、representedObject 挂 actionKey——
    /// 点击靠视图 mouseUp 派发 delegate，朗读全部由视图
    /// accessibilityLabel 提供，防止 VoiceOver 双读。
    private func makeMenuItem(for row: StatusMenuRow) -> NSMenuItem {
        switch row {
        case .brandHeader:
            // 品牌头置顶：只读信息行（App 图标 + 名称 + 接收状态胶囊），无
            // action 且禁用；胶囊随每次菜单重建反映最新接收策略。
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.view = BrandHeaderMenuItemView(
                receivePolicy: runtimeConfiguration.receivePolicy
            )
            item.isEnabled = false
            return item

        case .requestIndicator:
            let item = NSMenuItem()
            item.view = RequestIndicatorView(
                message: AirLaneLocalization.localized("Waiting for phone...")
            )
            item.isEnabled = false
            return item

        case .transferProgressCard(let cards, let overflowCount):
            // 传输进行中卡：整卡挂一个菜单项（卡不可点、不高亮，行尾 ✕
            // 取消按钮除外），菜单打开期间的进度原位更新走
            // refreshOpenMenuRowStates。取消回调接 AppDelegate.cancelTransfer
            // （排队→本地移除、传输中→远端 cancel），与设置窗传输页同一
            // 动作路径。
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            let cardView = TransferProgressMenuView(cards: cards, overflowCount: overflowCount)
            cardView.onCancel = { [weak self] id in
                self?.cancelTransfer(id: id.uuidString)
            }
            item.view = cardView
            item.isEnabled = false
            return item

        case .action(let action):
            let configuration = actionRowConfiguration(action)
            let item = NSMenuItem(
                title: configuration.title,
                action: configuration.selector,
                keyEquivalent: configuration.keyEquivalent
            )
            // 发送动作行带目标摘要副标题，其余动作行无摘要。
            let isSendAction = action == .sendClipboard || action == .sendFiles
            let actionRowView = ActionMenuItemView(
                title: configuration.title,
                symbolName: configuration.symbolName,
                keyEquivalent: configuration.keyEquivalent,
                subtitle: isSendAction ? sendTargetSummaryText() : nil
            )
            actionRowView.isTargetSummaryEnabled = isSendAction
            item.view = actionRowView
            return item

        case .transferListenFailure(let message):
            // 传输监听终态失败行：点击打开设置（处置入口指向诊断/网络
            // 节的指引文案），副题呈现失败短语；与动作行同一视觉。
            let title = AirLaneLocalization.localized("Receiver Failed")
            let item = NSMenuItem(title: title, action: #selector(openSettingsWindow(_:)), keyEquivalent: "")
            item.view = ActionMenuItemView(
                title: title,
                symbolName: "exclamationmark.triangle.fill",
                subtitle: message
            )
            item.isEnabled = true
            return item

        case .webShareStatus(let mode):
            // Web 状态行：不可点、不高亮，与动作行同一视觉。
            let statusTitle = AirLaneLocalization.localized(
                mode == .receive ? "Web Receive Active" : "Web Share Active"
            )
            let item = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
            item.view = ActionMenuItemView(title: statusTitle, symbolName: "safari")
            item.isEnabled = false
            return item

        case .webShareAddress(let address, let listenError):
            // 地址行：无 action 使 AppKit 保持菜单打开，整行复制由视图
            // mouseUp 完成；title 置空防 VoiceOver 双读（朗读由视图
            // accessibilityLabel 提供）。监听失败时视图渲染错误文案且不可
            // 复制。
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.representedObject = address
            item.isEnabled = true
            item.view = WebShareAddressMenuItemView(address: address, listenError: listenError)
            return item

        case .stopWebShareAction:
            let title = AirLaneLocalization.localized("Stop Web Share")
            let item = NSMenuItem(title: title, action: #selector(stopWebShare), keyEquivalent: "")
            item.view = ActionMenuItemView(title: title, symbolName: "stop.circle")
            return item

        case .sectionHeader(let textKey, let count):
            let item = NSMenuItem()
            item.view = MenuSectionHeaderView(
                title: AirLaneLocalization.localized(textKey),
                count: count
            )
            item.isEnabled = false
            return item

        case .searchingDevices(let cardLayout):
            // 空态搜索行：卡首行（画卡上缘与填充），不可点、不高亮。
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.view = ActionMenuItemView(
                title: AirLaneLocalization.localized("Searching nearby devices…"),
                symbolName: "magnifyingglass",
                cardLayout: cardLayout
            )
            return item

        case .deviceRow(let model):
            // IMPORTANT: No action here to prevent menu from auto-closing on click
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.representedObject = model.actionKey
            item.isEnabled = true
            item.view = DeviceMenuItemView(
                row: deviceRowInputs(for: model),
                state: deviceRowViewState(model.state)
            )
            // 设备行子菜单（纯键盘星标与忘记设备）：行本体保持无 action
            // （鼠标点行主体仍勾选、菜单保持打开——视图 mouseUp 三路派
            // 发不变，与子菜单 action 互不串扰）；子菜单补齐纯键盘路径
            // ——回车展开子菜单（NSMenu 原生 submenu 键盘行为）、子菜
            // 单项回车/点击触发 action 并关菜单（与动作行先例同构）。
            // chevron 依赖 NSMenu 系统 submenu 右箭头，不自绘槽位（行
            // 宽 296 布局零改动）。
            item.submenu = makeDeviceRowSubmenu(
                actionKey: model.actionKey,
                groupKey: model.groupKey,
                forgetKey: model.forgetKey,
                title: model.title,
                canForget: model.canForget,
                isFavorite: model.isFavorite
            )
            return item

        case .broadcastRow(let isCurrentTarget, _):
            // 广播行恒为卡内末行（画卡下缘）；无 action，点击由视图派发且
            // 菜单保持打开。
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.representedObject = broadcastSelectionKey
            item.isEnabled = true
            item.view = BroadcastMenuItemView(
                state: isCurrentTarget ? .connected : .idle
            )
            return item

        case .footer:
            // 末栏：左本机局域网地址、右版本号，只读禁用。
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.view = FooterMenuItemView()
            item.isEnabled = false
            return item

        case .separator:
            return NSMenuItem.separator()
        }
    }

    /// 动作行的本地化标题、选择器、按键等价与图标映射。
    private func actionRowConfiguration(_ action: StatusMenuAction)
        -> (title: String, selector: Selector, keyEquivalent: String, symbolName: String) {
        switch action {
        case .sendClipboard:
            return (
                AirLaneLocalization.localized("Send Clipboard"),
                #selector(sendClipboard),
                "s",
                "doc.on.clipboard"
            )
        case .sendFiles:
            return (
                AirLaneLocalization.localized("Send Files…"),
                #selector(chooseFilesToSend),
                "o",
                "doc"
            )
        case .webShareFiles:
            return (
                AirLaneLocalization.localized("Share Files via Web…"),
                #selector(chooseWebShareFiles),
                "",
                "safari"
            )
        case .webReceive:
            return (
                AirLaneLocalization.localized("Web Receive…"),
                #selector(startWebReceive),
                "",
                "arrow.down.doc"
            )
        case .openSettings:
            return (
                AirLaneLocalization.localized("Open AirLane…"),
                #selector(openSettingsWindow(_:)),
                ",",
                "gearshape"
            )
        case .refreshDevices:
            return (
                AirLaneLocalization.localized("Refresh Devices"),
                #selector(scanForDevices(_:)),
                "r",
                "arrow.clockwise"
            )
        case .quit:
            return (
                AirLaneLocalization.localized("Quit AirLane"),
                #selector(quit),
                "q",
                "power"
            )
        }
    }

    /// 行模型的设备行状态到视图连接态的映射（current 即当前目标对勾）。
    private func deviceRowViewState(_ state: StatusMenuDeviceRowState) -> DeviceMenuItemView.ConnectionState {
        switch state {
        case .idle: return .idle
        case .connecting: return .connecting
        case .current: return .connected
        case .offline: return .offline
        }
    }

    /// 设备行子菜单（纯键盘星标与忘记设备）：项序由
    /// `DeviceRowSubmenuAction.plan` 行模型产出，子项为原生 NSMenuItem
    /// 带 action（target=nil 经响应链派发到 AppDelegate 的三个设备动作，
    /// representedObject 挂对应键）、复用 ActionMenuItemView 带图标行形
    /// 态（与动作行先例同构，键盘回车原生触发、点击经视图 mouseUp 转发
    /// item.action——两条路径都触发后关菜单）。
    private func makeDeviceRowSubmenu(
        actionKey: String,
        groupKey: String,
        forgetKey: String,
        title: String,
        canForget: Bool,
        isFavorite: Bool
    ) -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for action in DeviceRowSubmenuAction.plan(isFavorite: isFavorite, canForget: canForget) {
            submenu.addItem(makeDeviceRowSubmenuItem(
                action: action,
                actionKey: actionKey,
                groupKey: groupKey,
                forgetKey: forgetKey,
                title: title
            ))
        }
        return submenu
    }

    /// 子菜单项构造：切换选择首项动作名用行标题先例口径（设备名，与
    /// VoiceOver customActions `name: row.title` 同款，不新增键）；收藏/
    /// 取消收藏、移除设备、忘记设备复用既有键形态（Favorite/Unfavorite/
    /// Remove device/Forget device）。图标语义对齐菜单稿 E 节：收藏
    /// star/star.fill（按收藏态）、移除设备 trash、忘记设备
    /// xmark.circle.fill、切换选择按勾选态翻转（选中 checkmark/未选中
    /// circle，与收藏项 star/star.fill 按态翻转同构）。item.title 保留
    /// 本地化串供回退渲染（动作行先例同款）。
    private func makeDeviceRowSubmenuItem(
        action: DeviceRowSubmenuAction,
        actionKey: String,
        groupKey: String,
        forgetKey: String,
        title: String
    ) -> NSMenuItem {
        let itemTitle: String
        let selector: Selector
        let symbolName: String
        let representedKey: String
        switch action {
        case .toggleSelection:
            itemTitle = title
            selector = #selector(toggleDeviceGroupSelectionFromMenu(_:))
            symbolName = selectedDeviceGroupKeys.contains(groupKey) ? "checkmark" : "circle"
            representedKey = actionKey
        case .favorite:
            itemTitle = AirLaneLocalization.localized("Favorite")
            selector = #selector(toggleFavoriteDeviceGroupFromMenu(_:))
            symbolName = "star"
            representedKey = groupKey
        case .unfavorite:
            itemTitle = AirLaneLocalization.localized("Unfavorite")
            selector = #selector(toggleFavoriteDeviceGroupFromMenu(_:))
            symbolName = "star.fill"
            representedKey = groupKey
        case .removeDevice:
            itemTitle = AirLaneLocalization.localized("Remove device")
            selector = #selector(removeDeviceFromMenu(_:))
            symbolName = "trash"
            representedKey = actionKey
        case .forgetDevice:
            itemTitle = AirLaneLocalization.localized("Forget device")
            selector = #selector(forgetDeviceFromMenu(_:))
            symbolName = "xmark.circle.fill"
            representedKey = forgetKey
        }
        let item = NSMenuItem(title: itemTitle, action: selector, keyEquivalent: "")
        item.representedObject = representedKey
        item.isEnabled = true
        item.view = ActionMenuItemView(title: itemTitle, symbolName: symbolName)
        return item
    }

    /// 子菜单动作的响应链入口（子菜单项 action 的终点）：键挂菜单项
    /// representedObject，转发到与设备行视图 mouseUp / VoiceOver
    /// customActions 同终点的三个动作——切换选择、收藏/取消收藏、忘记
    /// 设备。子项触发即关菜单＝NSMenu 原生语义（与动作行先例一致）；
    /// 行内星标的原位翻转（菜单保持打开）仍是视图 mouseUp 路径的独立
    /// 行为，两路径并存。
    @objc func toggleDeviceGroupSelectionFromMenu(_ sender: NSMenuItem?) {
        guard let actionKey = sender?.representedObject as? String else { return }
        toggleDeviceGroupSelection(actionKey: actionKey)
    }

    @objc func toggleFavoriteDeviceGroupFromMenu(_ sender: NSMenuItem?) {
        guard let groupKey = sender?.representedObject as? String else { return }
        toggleFavoriteDeviceGroup(groupKey)
    }

    @objc func forgetDeviceFromMenu(_ sender: NSMenuItem?) {
        guard let forgetKey = sender?.representedObject as? String else { return }
        forgetDevice(id: forgetKey)
    }

    @objc func removeDeviceFromMenu(_ sender: NSMenuItem?) {
        guard let actionKey = sender?.representedObject as? String else { return }
        removeDeviceEntry(actionKey: actionKey)
    }

    /// 行计划模型到设备行输入的映射（全量构建与差分就地更新共用）。
    private func deviceRowInputs(for model: StatusMenuDeviceRowModel) -> DeviceMenuItemView.RowInputs {
        DeviceMenuItemView.RowInputs(
            actionKey: model.actionKey,
            groupKey: model.groupKey,
            forgetKey: model.forgetKey,
            title: model.title,
            subtitle: model.subtitle,
            deviceType: model.deviceType,
            isFavorite: model.isFavorite,
            canForget: model.canForget,
            cardLayout: model.cardLayout
        )
    }

    func setupMenu() {
        let rows = StatusMenuRowPlan.rows(for: makeStatusMenuSnapshot())
        let menu: NSMenu
        if let existing = statusItem.menu {
            menu = existing
            // 差分重建：行数与行型序一致时逐行就地更新现存 NSMenuItem 与
            // 自绘 view（关闭态刷新不再全量析构重建，菜单打开期间的刷新
            // 本就挂起）；行数或行型序变化（设备增删、分区与传输卡出现
            // 消失、动作行换位）回退全量重建兜底。行键（representedObject、
            // action、submenu）随就地更新同步，点击路径不受影响。语言切
            // 换经同一差分入口就地重刷各行本地化文案（各 view 按语言代
            // 次强制重刷，不回退全量）。
            if updateMenuItemsInPlace(in: menu, rows: rows) { return }
            menu.removeAllItems()
        } else {
            menu = NSMenu()
            menu.autoenablesItems = false
            menu.delegate = self
            statusItem.menu = menu
        }
        for row in rows {
            menu.addItem(makeMenuItem(for: row))
        }
    }

    /// 菜单差分配对：现存菜单项与新行计划逐位比对，行数不同或任一位置
    /// 行型不配（自绘 view 类型、动作选择器或图标符号错位）返回 false
    /// 由调用方回退全量重建；配对成功则就地写行数据并返回 true。行型
    /// 序稳定下按键等价与卡布局恒定，就地更新不触碰。
    private func updateMenuItemsInPlace(in menu: NSMenu, rows: [StatusMenuRow]) -> Bool {
        guard menu.items.count == rows.count else { return false }
        for (item, row) in zip(menu.items, rows) {
            if !updateMenuItem(item, for: row) { return false }
        }
        return true
    }

    /// 单行就地更新：行型不配返回 false；行键与 action 随新行同步，自
    /// 绘 view 经 configure 就地重写（各 view 内部等价短路，等价刷新零
    /// 写入；语言代次不匹配时行数据等价也强制重刷本地化文案）。设备
    /// 行子菜单输入（行键/标题/可忘记性）变化时重建该行子菜单；输入
    /// 等价时沿用打开期间的子菜单原位对齐（收藏/勾选态/项题语言
    /// stale 判定短路）。
    private func updateMenuItem(_ item: NSMenuItem, for row: StatusMenuRow) -> Bool {
        switch row {
        case .brandHeader:
            guard let view = item.view as? BrandHeaderMenuItemView else { return false }
            view.configure(receivePolicy: runtimeConfiguration.receivePolicy)
            item.isEnabled = false
            return true

        case .requestIndicator:
            guard let view = item.view as? RequestIndicatorView else { return false }
            view.configure(message: AirLaneLocalization.localized("Waiting for phone..."))
            item.isEnabled = false
            return true

        case .transferProgressCard(let cards, let overflowCount):
            guard let view = item.view as? TransferProgressMenuView else { return false }
            view.configure(cards: cards, overflowCount: overflowCount)
            item.isEnabled = false
            return true

        case .action(let action):
            let configuration = actionRowConfiguration(action)
            guard let view = item.view as? ActionMenuItemView,
                  item.action == configuration.selector else { return false }
            let isSendAction = action == .sendClipboard || action == .sendFiles
            view.configure(
                title: configuration.title,
                symbolName: configuration.symbolName,
                subtitle: isSendAction ? sendTargetSummaryText() : nil
            )
            item.title = configuration.title
            return true

        case .webShareStatus(let mode):
            guard let view = item.view as? ActionMenuItemView,
                  item.action == nil,
                  view.symbolName == "safari" else { return false }
            let statusTitle = AirLaneLocalization.localized(
                mode == .receive ? "Web Receive Active" : "Web Share Active"
            )
            view.configure(title: statusTitle, symbolName: "safari")
            item.title = statusTitle
            item.isEnabled = false
            return true

        case .transferListenFailure(let message):
            guard let view = item.view as? ActionMenuItemView,
                  item.action == #selector(openSettingsWindow(_:)) else { return false }
            let title = AirLaneLocalization.localized("Receiver Failed")
            view.configure(
                title: title,
                symbolName: "exclamationmark.triangle.fill",
                subtitle: message
            )
            item.title = title
            return true

        case .webShareAddress(let address, let listenError):
            guard let view = item.view as? WebShareAddressMenuItemView else { return false }
            view.configure(address: address, listenError: listenError)
            item.representedObject = address
            item.isEnabled = true
            return true

        case .stopWebShareAction:
            guard let view = item.view as? ActionMenuItemView,
                  item.action == #selector(stopWebShare) else { return false }
            let title = AirLaneLocalization.localized("Stop Web Share")
            view.configure(title: title, symbolName: "stop.circle")
            item.title = title
            return true

        case .sectionHeader(let textKey, let count):
            guard let view = item.view as? MenuSectionHeaderView else { return false }
            view.configure(
                title: AirLaneLocalization.localized(textKey),
                count: count
            )
            return true

        case .searchingDevices:
            guard let view = item.view as? ActionMenuItemView,
                  item.action == nil,
                  view.symbolName == "magnifyingglass" else { return false }
            view.configure(
                title: AirLaneLocalization.localized("Searching nearby devices…"),
                symbolName: "magnifyingglass"
            )
            return true

        case .deviceRow(let model):
            guard let view = item.view as? DeviceMenuItemView else { return false }
            // 子菜单重建的输入子集：行键（actionKey/groupKey/forgetKey）、
            // 行标题与可忘记性即子菜单构造入参；全部等价时走原位对齐路
            // 径（收藏/勾选态与项题语言在 refresh 内比对）。语言切换时
            // configure 先强制重刷行内文案，子菜单项题随原位对齐按当前
            // 语言比对后重建。
            let submenuInputsChanged = view.row.actionKey != model.actionKey
                || view.row.groupKey != model.groupKey
                || view.row.forgetKey != model.forgetKey
                || view.row.title != model.title
                || view.row.canForget != model.canForget
            view.configure(row: deviceRowInputs(for: model), state: deviceRowViewState(model.state))
            item.representedObject = model.actionKey
            item.isEnabled = true
            if submenuInputsChanged {
                item.submenu = makeDeviceRowSubmenu(
                    actionKey: model.actionKey,
                    groupKey: model.groupKey,
                    forgetKey: model.forgetKey,
                    title: model.title,
                    canForget: model.canForget,
                    isFavorite: model.isFavorite
                )
            } else {
                refreshDeviceRowSubmenuIfNeeded(for: item, row: view.row)
            }
            return true

        case .broadcastRow(let isCurrentTarget, _):
            guard let view = item.view as? BroadcastMenuItemView else { return false }
            view.configure(state: isCurrentTarget ? .connected : .idle)
            item.representedObject = broadcastSelectionKey
            item.isEnabled = true
            return true

        case .footer:
            guard let view = item.view as? FooterMenuItemView else { return false }
            view.refreshAddressIfNeeded()
            return true

        case .separator:
            guard item.isSeparatorItem else { return false }
            return true
        }
    }

    func updateMenu() {
        guard !isStatusMenuOpen else {
            pendingStatusMenuRefresh = true
            updateWindowStatus()
            refreshSettingsWindowIfNeeded()
            return
        }

        setupMenu()
        updateWindowStatus()
        refreshSettingsWindowIfNeeded()
    }

    func refreshOpenMenuAfterDiscoveryIfNeeded(reason: String) {
        guard isStatusMenuOpen else { return }
        pendingStatusMenuRefresh = true
        logTransfer("🧭 Discovery UI refresh deferred while menu is open (\(reason))")
    }

    /// 菜单打开期间的行状态原位刷新：遍历现存菜单项，按连接选择键、当前
    /// 目标键与设备在线状态重算设备行/广播行的连接态，并按活动传输记录更
    /// 新传输卡各子行的百分比与进度条——全部写入现存视图，不经菜单重建
    /// （打开期间重建被挂起，关闭重开时才生效）。行内星标图形的原位翻转
    /// 保留 reflectFavoriteState 行内路径（独立链路，本入口不重复承担）；
    /// 设备行子菜单随当前收藏态与勾选态原位对齐——星标原位翻转、勾选原
    /// 位翻转（菜单保持打开）后子菜单项题与首项图标不陈旧。
    func refreshOpenMenuRowStates() {
        guard isStatusMenuOpen, let menu = statusItem.menu else { return }

        let groupsByKey = Dictionary(
            uniqueKeysWithValues: buildDeviceGroups().map { ($0.key, $0) }
        )
        let activeProgressByID = runtimeTransfersByID.values
            .filter { !$0.status.isTerminal }
            .reduce(into: [:]) { $0[$1.id] = $1.progress }
        let activeQueuedIDs = Set(
            runtimeTransfersByID.values
                .filter { $0.status == .queued }
                .map(\.id)
        )

        for item in menu.items {
            if let deviceRowView = item.view as? DeviceMenuItemView {
                deviceRowView.state = deviceRowViewState(
                    for: deviceRowView.row,
                    groupsByKey: groupsByKey
                )
                refreshDeviceRowSubmenuIfNeeded(for: item, row: deviceRowView.row)
            } else if let broadcastRowView = item.view as? BroadcastMenuItemView {
                if connectingSelectionKey == broadcastSelectionKey {
                    broadcastRowView.state = .connecting
                } else if selectedDeviceGroupKeys.contains(broadcastSelectionKey) {
                    broadcastRowView.state = .connected
                } else {
                    broadcastRowView.state = .idle
                }
            } else if let transferCardView = item.view as? TransferProgressMenuView {
                transferCardView.updateProgress(
                    activeProgressByID: activeProgressByID,
                    activeQueuedIDs: activeQueuedIDs
                )
            } else if let actionRowView = item.view as? ActionMenuItemView,
                actionRowView.isTargetSummaryEnabled {
                // 发送动作行摘要随勾选集合变化原位刷新（多台勾选并存时
                // 即时呈现新计数/设备名）。
                actionRowView.updateSubtitle(sendTargetSummaryText())
            }
        }
    }

    /// 设备行子菜单的原位对齐：菜单打开期间行内星标原位翻转、设备行勾
    /// 选原位翻转后（菜单保持打开），子菜单按当前态重建——「收藏/取消
    /// 收藏」项题与星标图标按收藏态、切换选择首项图标按勾选态（选中
    /// checkmark/未选中 circle）、「忘记设备」项题按当前语言。stale 判
    /// 定经 `deviceRowSubmenuIsCurrent` 纯函数逐项比对（项题构建时本地
    /// 化，期望值按当前语言现取——语言切换后任一译文有变即触发重建，
    /// 不依赖收藏项题间接触发），不 stale 则短路不动——传输进度等高频
    /// 原位刷新不无谓换子菜单对象；重建只发生在收藏态、勾选态或语言
    /// 代次翻转后，翻转路径点击落点在父行上，子菜单彼时已收起，换对
    /// 象安全。
    private func refreshDeviceRowSubmenuIfNeeded(
        for item: NSMenuItem,
        row: DeviceMenuItemView.RowInputs
    ) {
        guard let submenu = item.submenu else { return }
        let isFavorite = isFavoriteGroup(row.groupKey)
        let isCurrent = Self.deviceRowSubmenuIsCurrent(
            submenu,
            isFavorite: isFavorite,
            isSelected: selectedDeviceGroupKeys.contains(row.groupKey),
            canForget: row.canForget,
            expectedFavoriteTitle: AirLaneLocalization.localized(isFavorite ? "Unfavorite" : "Favorite"),
            expectedForgetTitle: AirLaneLocalization.localized("Forget device")
        )
        if isCurrent { return }
        item.submenu = makeDeviceRowSubmenu(
            actionKey: row.actionKey,
            groupKey: row.groupKey,
            forgetKey: row.forgetKey,
            title: row.title,
            canForget: row.canForget,
            isFavorite: isFavorite
        )
    }

    /// 设备行子菜单 stale 判定（纯函数）：现存子菜单与当前行态、当前
    /// 语言期望文案的逐项对齐——收藏项题按收藏态、切换选择首项图标按
    /// 勾选态（checkmark/circle）、忘记设备项题按当前语言。忘记设备项
    /// 的缺席与在场语义互斥：canForget=false 的子菜单本无该项（
    /// `DeviceRowSubmenuAction.plan` 项序约束），「缺席」即「当前态」；
    /// canForget=true 时该项必须在场，缺席即 stale。三项全齐返回 true
    /// （调用方短路不重建——菜单跟踪期间的高频原位刷新不无谓换子菜
    /// 单对象）；行键/标题/canForget 变化的重建由差分更新的
    /// submenuInputsChanged 前置护栏承担，不经本函数。
    static func deviceRowSubmenuIsCurrent(
        _ submenu: NSMenu,
        isFavorite: Bool,
        isSelected: Bool,
        canForget: Bool,
        expectedFavoriteTitle: String,
        expectedForgetTitle: String
    ) -> Bool {
        let favoriteItem = submenu.items.first {
            $0.action == #selector(toggleFavoriteDeviceGroupFromMenu(_:))
        }
        let selectionItem = submenu.items.first {
            $0.action == #selector(toggleDeviceGroupSelectionFromMenu(_:))
        }
        let forgetItem = submenu.items.first {
            $0.action == #selector(forgetDeviceFromMenu(_:))
        }
        let favoriteTitleIsCurrent = favoriteItem?.title == expectedFavoriteTitle
        let selectionSymbolIsCurrent =
            (selectionItem?.view as? ActionMenuItemView)?.symbolName == (isSelected ? "checkmark" : "circle")
        let forgetTitleIsCurrent = (forgetItem == nil && !canForget)
            || forgetItem?.title == expectedForgetTitle
        return favoriteTitleIsCurrent && selectionSymbolIsCurrent && forgetTitleIsCurrent
    }

    /// 原位重算一行设备行的连接态：离线最优先，其次连接中（行状态模型
    /// 保留，点击路径不触发），再次勾选态（集合含该组键即带对勾，多候
    /// 选组仅主候选行带对勾——多组勾选并存）；组已从发现快照消失的行
    /// 按离线呈现。
    private func deviceRowViewState(
        for row: DeviceMenuItemView.RowInputs,
        groupsByKey: [String: DeviceGroupViewModel]
    ) -> DeviceMenuItemView.ConnectionState {
        guard let group = groupsByKey[row.groupKey] else { return .offline }
        let device: Device?
        if group.candidates.count > 1 {
            device = group.candidates.first {
                deviceSelectionActionKey($0.id) == row.actionKey
            }
        } else {
            device = group.primary
        }
        guard let device, isDeviceOnline(device) else { return .offline }
        if connectingSelectionKey == row.actionKey {
            return .connecting
        }
        if selectedDeviceGroupKeys.contains(row.groupKey), device.id == group.primary.id {
            return .connected
        }
        return .idle
    }

    // MARK: - NSMenuDelegate
    
    func menuWillOpen(_ menu: NSMenu) {
        isStatusMenuOpen = true
        discoveryService.sendAnnouncement()
    }
    
    func menuDidClose(_ menu: NSMenu) {
        isStatusMenuOpen = false
        if pendingStatusMenuRefresh {
            pendingStatusMenuRefresh = false
            DispatchQueue.main.async { [weak self] in
                self?.updateMenu()
            }
        }
    }
}

// MARK: - UI Helpers

@MainActor
class RequestIndicatorView: NSView {
    private let messageLabel = NSTextField(labelWithString: "")

    init(message: String) {
        super.init(frame: NSRect(
            x: 0,
            y: 0,
            width: MenuMetrics.menuWidth,
            height: MenuMetrics.actionRowHeight
        ))
        setupUI(message: message)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 差分重建的就地更新：文案变化时重写等待提示（语言切换后新语言
    /// 文案与现值不等即触发）；等价时短路。
    func configure(message: String) {
        guard messageLabel.stringValue != message else { return }
        messageLabel.stringValue = message
    }

    private func setupUI(message: String) {
        // 等待确认行：行首沙漏图标、文案左对齐，均二级文字色；菜单项在
        // 接线处保持禁用，不可点、不高亮。
        let iconView = NSImageView()
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        iconView.image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(iconConfig)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.frame = NSRect(x: 13, y: 6, width: 16, height: 16)
        addSubview(iconView)

        messageLabel.stringValue = message
        messageLabel.font = .systemFont(ofSize: 12.5)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.frame = NSRect(x: 37, y: 6, width: 246, height: 16)
        addSubview(messageLabel)
    }
}
