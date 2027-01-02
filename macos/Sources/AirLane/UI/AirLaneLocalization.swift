import Foundation
import SwiftUI

enum AirLaneLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .simplifiedChinese: "简体中文"
        case .english: "English"
        }
    }
}

enum AirLaneLocalization {
    static let preferenceKey = "airlane.ui.language.v1"
    static let defaultLanguage = AirLaneLanguage.simplifiedChinese

    static var currentLanguage: AirLaneLanguage {
        let rawValue = UserDefaults.standard.string(forKey: preferenceKey)
        return rawValue.flatMap(AirLaneLanguage.init(rawValue:)) ?? defaultLanguage
    }

    /// 语言代次：当前语言的稳定标识，语言切换即变、语言内恒定。菜单
    /// 差分就地更新的等价短路键只覆盖行数据与文本键、不含语言——行数
    /// 据未变而代次不匹配时，构造时固化的本地化文本须强制重刷（品牌头
    /// 胶囊、设备行副题状态词与朗读描述、广播行标题、传输卡文案的
    /// configure 按此判定）。
    static var languageTag: String {
        currentLanguage.rawValue
    }

    static func setCurrentLanguage(_ rawValue: String) {
        let language = AirLaneLanguage(rawValue: rawValue) ?? defaultLanguage
        UserDefaults.standard.set(language.rawValue, forKey: preferenceKey)
    }

    static func localized(_ value: String) -> String {
        guard currentLanguage == .simplifiedChinese else { return value }
        if let translation = simplifiedChinese[value] {
            return translation
        }
        if value == value.uppercased(),
           let translation = simplifiedChinese.first(where: { $0.key.uppercased() == value })?.value {
            return translation
        }
        return localizedPattern(value) ?? value
    }

    private static func localizedPattern(_ value: String) -> String? {
        if value.hasPrefix("Send to ") {
            return "发送至 " + value.dropFirst("Send to ".count)
        }
        if value.hasPrefix("Receiving from "), value.hasSuffix("...") {
            let sender = value
                .dropFirst("Receiving from ".count)
                .dropLast(3)
            return "正在接收来自 \(sender) 的内容…"
        }
        if value.hasPrefix("Sending to "), value.hasSuffix("...") {
            let target = value
                .dropFirst("Sending to ".count)
                .dropLast(3)
            return "正在发送至 \(target)…"
        }
        if value.hasPrefix("Receive from "), value.hasSuffix("?") {
            let sender = value
                .dropFirst("Receive from ".count)
                .dropLast()
            return "接收来自 \(sender) 的内容？"
        }
        if value.hasPrefix("Received from ") {
            let sender = value.dropFirst("Received from ".count)
            return "已接收来自 \(sender) 的内容"
        }
        if value.hasPrefix("Sent to ") {
            let target = value.dropFirst("Sent to ".count)
            return "已发送至 \(target)"
        }
        if value.hasPrefix("Device not trusted · ") {
            return "设备未受信任 · " + value.dropFirst("Device not trusted · ".count)
        }
        if value.hasPrefix("Receiving is off · ") {
            return "接收已关闭 · " + value.dropFirst("Receiving is off · ".count)
        }
        if value == "just now" {
            return "刚刚"
        }
        if value.hasSuffix("m ago"), let minutes = Int(value.dropLast("m ago".count)) {
            return "\(minutes) 分钟前"
        }
        if value.hasSuffix("h ago"), let hours = Int(value.dropLast("h ago".count)) {
            return "\(hours) 小时前"
        }
        if value.hasSuffix("d ago"), let days = Int(value.dropLast("d ago".count)) {
            return "\(days) 天前"
        }
        if value.hasPrefix("Ports "), let marker = value.range(of: " · up ") {
            let ports = value[..<marker.lowerBound]
            let time = String(value[marker.upperBound...])
            return "端口 \(ports.dropFirst("Ports ".count)) · 已运行 \(localized(time))"
        }
        if value.hasPrefix("Protocol v"), value.contains(" · Config v"), value.contains(" · History v") {
            return value
                .replacingOccurrences(of: "Protocol", with: "协议")
                .replacingOccurrences(of: "Config", with: "配置")
                .replacingOccurrences(of: "History", with: "历史记录")
        }
        if value.hasPrefix("Clipboard "), value.contains(" · Screenshots ") {
            return value
                .replacingOccurrences(of: "Clipboard on", with: "剪贴板已开启")
                .replacingOccurrences(of: "Clipboard off", with: "剪贴板已关闭")
                .replacingOccurrences(of: "Screenshots watching", with: "截图监视中")
                .replacingOccurrences(of: "Screenshots unavailable", with: "截图不可用")
                .replacingOccurrences(of: "Screenshots off", with: "截图已关闭")
        }
        if value.hasPrefix("Watching ") {
            return "正在监视 " + value.dropFirst("Watching ".count)
        }
        if value.hasSuffix(" active transfer") || value.hasSuffix(" active transfers") {
            let count = value.split(separator: " ").first ?? "0"
            return "\(count) 个活动传输"
        }
        if value.hasSuffix(" more transfers...") {
            let count = value.split(separator: " ").first ?? "0"
            return "还有 \(count) 个传输…"
        }
        if value.hasSuffix(" device visible") || value.hasSuffix(" devices visible") {
            let count = value.split(separator: " ").first ?? "0"
            return "可见 \(count) 台设备"
        }
        if value.hasPrefix("HTTPS · checked ") || value.hasPrefix("HTTP compatibility · checked ") {
            let mode = value.hasPrefix("HTTPS") ? "HTTPS" : "HTTP 兼容模式"
            let marker = " · checked "
            guard let range = value.range(of: marker) else { return nil }
            return "\(mode) · \(localized(String(value[range.upperBound...])))检查"
        }
        if value.hasPrefix("HTTPS · failed: ") || value.hasPrefix("HTTP · failed: ") {
            let prefix = value.hasPrefix("HTTPS") ? "HTTPS" : "HTTP"
            let reason = value.dropFirst("\(prefix) · failed: ".count)
            return reason.isEmpty ? "\(prefix) · 失败" : "\(prefix) · 失败：\(reason)"
        }
        if value == "HTTPS · live state pending" || value == "HTTP compatibility · live state pending" {
            return value.hasPrefix("HTTPS") ? "HTTPS · 正在获取实时状态" : "HTTP 兼容模式 · 正在获取实时状态"
        }
        if value.hasPrefix("satisfied-") || value.hasPrefix("unsatisfied-") {
            return value
                .replacingOccurrences(of: "unsatisfied", with: "网络不可用")
                .replacingOccurrences(of: "satisfied", with: "网络正常")
                .replacingOccurrences(of: "wifi", with: "Wi-Fi")
                .replacingOccurrences(of: "expensive:true", with: "计费网络")
                .replacingOccurrences(of: "expensive:false", with: "非计费网络")
                .replacingOccurrences(of: "constrained:true", with: "受限网络")
                .replacingOccurrences(of: "constrained:false", with: "非受限网络")
                .replacingOccurrences(of: "-", with: " · ")
        }
        if value.hasSuffix(" · ready") {
            return String(value.dropLast("ready".count)) + "就绪"
        }
        if value.hasSuffix(" · Offline") {
            return String(value.dropLast("Offline".count)) + "离线"
        }
        if value.hasPrefix("ID ") {
            return value
        }
        if value.hasPrefix("Showing "), value.hasSuffix(" visible devices on the current LAN.") {
            let count = value
                .dropFirst("Showing ".count)
                .dropLast(" visible devices on the current LAN.".count)
            return "当前局域网内显示 \(count) 台可见设备。"
        }
        if value.hasPrefix("Showing 1 visible device") {
            return "当前局域网内显示 1 台可见设备。"
        }
        if value == "Clear Sent History?" {
            return "清除已发送历史记录？"
        }
        if value == "Clear Received History?" {
            return "清除已接收历史记录？"
        }
        if value == "Clear sent history" {
            return "清除已发送历史记录"
        }
        if value == "Clear received history" {
            return "清除已接收历史记录"
        }
        if value.hasSuffix("s ago"), let seconds = Int(value.dropLast("s ago".count)) {
            return "\(seconds) 秒前"
        }
        if value.hasSuffix(" online"), let count = Int(value.dropLast(" online".count)) {
            return "\(count) 台在线"
        }
        if value.hasSuffix(" active"), let count = Int(value.dropLast(" active".count)) {
            return "\(count) 个活动"
        }
        if value.hasSuffix(" live"), let count = Int(value.dropLast(" live".count)) {
            return "\(count) 台在线"
        }
        if value.hasPrefix("Found "), value.hasSuffix(" online device") || value.hasSuffix(" online devices") {
            let count = value
                .dropFirst("Found ".count)
                .dropLast(value.hasSuffix(" online device") ? " online device".count : " online devices".count)
            return "发现 \(count) 台在线设备"
        }
        if value.hasSuffix(" requires a PIN before receiving. Enter it to retry the transfer.") {
            let peer = value.dropLast(" requires a PIN before receiving. Enter it to retry the transfer.".count)
            return "\(peer) 接收前需要 PIN。输入 PIN 后重试传输。"
        }
        if value.hasSuffix(" requires a PIN. Send manually once to remember it.") {
            let peer = value.dropLast(" requires a PIN. Send manually once to remember it.".count)
            return "\(peer) 需要 PIN。手动发送一次即可记住。"
        }
        if let separator = value.range(of: " item(s) · "),
           let count = Int(value[..<separator.lowerBound]) {
            return "\(count) 项 · \(value[separator.upperBound...])"
        }
        if value.hasPrefix("Clipboard sent to ") {
            return "已将剪贴板发送到 " + value.dropFirst("Clipboard sent to ".count)
        }
        if value.hasPrefix("Clipboard received from ") {
            return "已收到来自 " + value.dropFirst("Clipboard received from ".count) + " 的剪贴板"
        }
        if value.hasPrefix("HTTPS · ") {
            let state = String(value.dropFirst("HTTPS · ".count))
            guard !state.isEmpty else { return nil }
            return "HTTPS · \(localized(state.capitalized))"
        }
        if value.hasPrefix("HTTP · ") {
            let state = String(value.dropFirst("HTTP · ".count))
            guard !state.isEmpty else { return nil }
            return "HTTP · \(localized(state.capitalized))"
        }
        // 组键迁移丢弃摘要（控制台活动详情）：计数与键列表两端动态，
        // 键列表是技术键形态（favorite:/target:/history: 前缀+键值）原样
        // 保留；计数部分须全数字，防误吞。
        let migrationDropTail = " device setting(s) had no matching device and were discarded: "
        if let tailRange = value.range(of: migrationDropTail) {
            let countPart = value[..<tailRange.lowerBound]
            if !countPart.isEmpty, countPart.allSatisfy(\.isNumber) {
                return "\(countPart) 项设备设置因未匹配到设备而被丢弃：\(value[tailRange.upperBound...])"
            }
        }
        // 截图排除命中详情（控制台活动详情）：文件名与模式两端动态，
        // 首个 " matched " 分隔（两端均为数据原样保留）。
        if let matchedRange = value.range(of: " matched ") {
            return "\(value[..<matchedRange.lowerBound]) 命中模式 \(value[matchedRange.upperBound...])"
        }
        return nil
    }

    private static let simplifiedChinese: [String: String] = [
        "Status": "状态",
        "Devices": "设备",
        "Transfers": "传输",
        "Settings": "设置",
        "Console": "控制台",
        "Runtime health, automation, and diagnostics.": "运行状态、自动化与诊断。",
        "Current target, nearby devices, and discovery.": "当前目标、附近设备与发现。",
        "Send and receive activity, progress, and history.": "发送与接收活动、进度和历史记录。",
        "Automation, receiving, network, diagnostics, and identity.": "语言、自动化、接收、网络、诊断与身份。",
        "General": "通用",
        "Language": "语言",
        "Choose the language used throughout AirLane.": "选择 AirLane 全局使用的语言。",
        "Appearance": "外观",
        "Choose light or dark for the whole app, or follow the system.": "选择 App 全局使用的浅色或深色外观，或跟随系统。",
        "Follow System": "跟随系统",
        "Light": "浅色",
        "Dark": "深色",
        "Interface Effects": "界面模糊特效",
        "On (smart default · Apple Silicon)": "开（智能默认 · Apple Silicon）",
        "Off (smart default · Intel)": "关（智能默认 · Intel）",
        "On (user setting)": "开（用户设置）",
        "Off (user setting)": "关（用户设置）",
        "Reset to Smart Default": "恢复智能默认",
        "Silent Launch": "静默启动",
        "Start with the menu bar only; turn off to show the window on launch.": "启动后仅常驻菜单栏；关闭后启动时打开设置窗口。",
        "Receiver Failed": "接收失败",
        "Ports 53317-53319 are busy": "53317-53319 端口被占用",
        "Ports 53317-53319 are busy. Close the app using those ports or restart AirLane. If the firewall asks to allow incoming connections, click Allow.": "53317-53319 端口被占用。请关闭占用端口的进程或重启 AirLane；若系统防火墙提示「允许传入连接」，请点「允许」。",
        "Receiver could not start": "接收服务未能启动",
        "The receiver could not start. Restart AirLane and check the network settings. If the firewall asks to allow incoming connections, click Allow.": "接收服务未能启动。请重启 AirLane 并检查网络设置；若系统防火墙提示「允许传入连接」，请点「允许」。",
        "Receiver failed to start": "接收服务启动失败",
        "Receiver port fallback": "接收端口备选",
        "Health": "运行状况",
        "Recent Activity": "最近活动",
        "Current Target": "当前目标",
        "LAN Devices": "局域网设备",
        "Manual Devices": "手动设备",
        "Activity": "活动",
        "Transfer Queue": "传输队列",
        "Send Options": "发送选项",
        "Receive Options": "接收选项",
        "Automation": "自动化",
        "Receiving": "接收",
        "Trusted Devices": "受信任设备",
        "Network": "网络",
        "History": "历史记录",
        "Startup": "启动",
        "Diagnostics": "诊断",
        "Diagnostic Tools": "诊断工具",
        "Logs": "日志",
        "Identity": "身份",
        "About": "关于",
        "Send": "发送",
        "Receive": "接收",
        "Clipboard Sync": "剪贴板同步",
        "Notifications": "通知",
        "Master switch for the four notification categories below.": "统管下方四类通知的总开关。",
        "Incoming Requests": "接收请求",
        "System notifications for ask-first receive prompts.": "询问接收弹窗同时发出的系统通知。",
        "Transfer Results": "传输结果",
        "Completion and failure notices for file transfers.": "文件传输的完成与失败通知。",
        "Clipboard text and image notices between devices.": "设备间剪贴板文本与图片的通知。",
        "Web upload completions and web clipboard notices.": "网页上传完成与网页剪贴板形态通知。",
        "Incoming requests, transfer results, clipboard sync, and web share": "接收请求、传输结果、剪贴板同步与 Web 分享",
        "Allow AirLane in System Settings notifications": "请在系统设置中允许 AirLane 发送通知",
        "System notification permission is off — open System Settings": "系统通知权限已关闭——点按打开系统设置",
        "Denied by system": "被系统拒绝",
        "Allowed": "已允许",
        "Open System Settings": "打开系统设置",
        "PIN Protection": "PIN 保护",
        "Require a PIN before a sender can start an upload. Set a code to activate it.": "发送方开始上传前需提供 PIN，设置一个 PIN 码即可启用。",
        "Set Receiver PIN": "设置接收 PIN",
        "Senders must include this PIN when they start an upload. Leave it empty to keep the PIN gate off.": "发送方开始上传时需附带此 PIN。留空表示不启用 PIN 门槛。",
        "PIN stored securely in the keychain.": "PIN 已安全存储于钥匙串。",
        "PIN storage unavailable. Receiver protection is not active. Enter a PIN to restore it.": "PIN 存储不可用，接收保护未生效。重新输入 PIN 可恢复。",
        "Ask": "每次询问",
        "Show in Finder": "在 Finder 中显示",
        "Open with Quick Look": "用快速预览打开",
        "Select transfer": "选择传输",
        "Cancel transfer": "取消传输",
        "Retry transfer": "重试传输",
        "Delete history item": "删除历史记录项",
        "Receive Failed": "接收失败",
        "Send Failed": "发送失败",
        "Declined by Peer": "对方已拒绝",
        "Transfer received": "已接收传输",
        "Transfer sent": "已发送传输",
        "Transfer failed": "传输失败",
        "Transfer Failed": "传输失败",
        "Saved to Downloads": "已保存到下载文件夹",
        "Written to clipboard": "已写入剪贴板",
        "Files sent": "文件已发送",
        "Files not sent": "文件未发送",
        "File send failed": "文件发送失败",
        "No candidates available": "没有可用设备",
        "Clipboard text sent": "剪贴板文本已发送",
        "Clipboard image sent": "剪贴板图片已发送",
        "Clipboard send failed": "剪贴板发送失败",
        "Image send failed": "图片发送失败",
        "Drop files only": "仅支持拖放文件",
        "Device Offline": "设备离线",
        "Screenshot sent": "截图已发送",
        "Screenshot not sent": "截图未发送",
        "Screenshot send failed": "截图发送失败",
        "Choose one trusted device for automatic screenshots": "请为自动截图选择一个受信任的设备",
        "Device reachable": "设备可达",
        "Device updated": "设备信息已更新",
        "AirLane will recover when the LAN returns": "局域网恢复后 AirLane 会自动恢复",
        "Configuration recovered": "配置已恢复",
        "Configuration unavailable": "配置不可用",
        "Settings not saved": "设置未保存",
        "PIN storage unavailable": "PIN 存储不可用",
        "PIN migration unavailable": "PIN 迁移不可用",
        "Configuration cleanup unavailable": "配置清理不可用",
        "Retry failed": "重试失败",
        "Retry unavailable": "无法重试",
        "The original target is offline": "原来的目标设备已离线",
        "Trust unavailable": "无法设置信任",
        "Add the device fingerprint to this manual peer first": "请先将设备指纹补充到此手动设备",
        "Device trusted": "设备已信任",
        "Device trust revoked": "已撤销设备信任",
        "Manual device added": "手动设备已添加",
        "Manual device not added": "手动设备未添加",
        "Connecting to manual device": "正在连接手动设备",
        "Enter a valid address and port": "请输入有效的地址和端口",
        "Sync copied text and images to the current target device.": "将复制的文本和图片同步到当前选中的目标设备。",
        "New text and images copied on your Mac will be pushed to the selected mobile client.": "在本 Mac 上新复制的文本和图片将推送到选中的移动客户端。",
        "Screenshot Sync": "截图同步",
        "Send new macOS screenshots to one trusted target.": "将新的 macOS 截图发送到一个受信任目标。",
        "Watch new screenshots and send them to one trusted target.": "监视新截图并发送到一个受信任目标。",
        "Screenshot watcher": "截图监视器",
        "Run Diagnostics": "运行诊断",
        "Running diagnostics…": "正在诊断…",
        "Last diagnostics": "上次诊断",
        "Not yet run": "尚未运行",
        "Refresh Devices": "刷新设备",
        "Refreshing…": "正在刷新…",
        "Restart Runtime": "重启运行服务",
        "Refreshing devices": "正在刷新设备",
        "Refreshing devices on the current LAN": "正在刷新当前局域网的设备",
        "Rebinding discovery on the current network": "正在当前网络上重新绑定发现服务",
        "Devices refreshed": "设备已刷新",
        "Ready to refresh devices": "可以刷新设备",
        "No online devices found": "未发现在线设备",
        "Diagnostics started": "诊断已开始",
        "Reading live runtime state": "正在读取实时运行状态",
        "Diagnostics complete": "诊断完成",
        "Runtime state refreshed": "运行状态已刷新",
        "No recent activity": "暂无最近活动",
        "Discovery, transfers, and diagnostics will appear here.": "设备发现、传输和诊断记录将显示在这里。",
        "No devices found": "未发现设备",
        "Make sure the other device is on the same LAN, then rescan.": "请确认另一台设备位于同一局域网，然后重新扫描。",
        "No manual devices": "暂无手动设备",
        "Direct endpoints appear here.": "手动添加的直连设备将显示在这里。",
        "Add Manual Device": "添加手动设备",
        "Add by IP": "通过 IP 添加",
        "Use Broadcast": "使用广播",
        "Choose Files": "选择文件",
        "Choose an online target first": "请先选择在线目标",
        "Nearby Targets": "附近目标",
        "Receive Requests": "接收请求",
        "No active requests": "暂无活动请求",
        "Send Clipboard": "发送剪贴板",
        "Send Files…": "发送文件…",
        "Broadcast to All": "广播至所有设备",
        "Target Offline (Select another)": "目标离线（请选择其他设备）",
        "Requesting...": "正在请求…",
        "Sent!": "发送成功！",
        "Saved!": "保存成功！",
        "Click to dismiss · Transfer continues": "点击收起 · 传输继续",
        "Click to close": "点击关闭",
        "KNOWN DEVICES": "已知设备",
        "OTHER DEVICES": "其他设备",
        "FAVORITES": "收藏设备",
        "Waiting for phone...": "正在等待手机…",
        "Text or image from the clipboard": "剪贴板中的文本或图片",
        "Files": "文件",
        "Images & Video": "图片与视频",
        "No trusted devices": "暂无受信任设备",
        "Trust is only needed for unattended receiving and automation.": "无人值守接收与自动化功能需要信任设备。",
        "Trust Device…": "信任设备…",
        "Compatibility Mode": "兼容模式",
        "Use the simpler HTTP path on tricky networks.": "在复杂网络中使用更简单的 HTTP 通道。",
        "Current transport": "当前传输协议",
        "Launch at login": "登录时启动",
        "Start AirLane when you sign in.": "登录系统时启动 AirLane。",
        "Export Logs": "导出日志",
        "Clear Logs": "清除日志",
        "Fingerprint": "指纹",
        "Reset Identity": "重置身份",
        "Clear Devices": "清除设备",
        "Version": "版本",
        "Open AirSend Repository": "打开 AirSend 仓库",
        "Visible": "可见",
        "Remembered": "已记住",
        "Transport": "传输协议",
        "Broadcast": "广播",
        "Same LAN": "同一局域网",
        "Selected": "已选择",
        "Manual": "手动",
        "Online": "在线",
        "Offline": "离线",
        "Live": "在线",
        "Selected target": "已选目标",
        "Waiting for other AirLane devices on this LAN.": "正在等待同一局域网内的其他 AirLane 设备。",
        "Phone": "手机",
        "Computer": "电脑",
        "Tablet": "平板电脑",
        "Server": "服务器",
        "Web": "网页端",
        "Headless": "无界面设备",
        "Device": "设备",
        "companion module": "伴生模块",
        "Revoke": "撤销信任",
        "No sent files yet": "暂无已发送文件",
        "No received files yet": "暂无已接收文件",
        "Shared files and clipboard sends will appear here.": "发送的文件与剪贴板内容将显示在这里。",
        "Incoming transfers will appear here.": "收到的传输将显示在这里。",
        "From": "来自",
        "To": "发送至",
        "Multiple files": "多个文件",
        "Android package": "Android 安装包",
        "Image file": "图片文件",
        "Video file": "视频文件",
        "Audio file": "音频文件",
        "PDF document": "PDF 文档",
        "Archive file": "压缩文件",
        "Presentation": "演示文稿",
        "Spreadsheet": "电子表格",
        "Word processing document": "文字处理文档",
        "HTML document": "HTML 文档",
        "Markdown document": "Markdown 文档",
        "Structured data file": "结构化数据文件",
        "Source code file": "源代码文件",
        "Text file": "文本文件",
        "Document": "文档",
        "File": "文件",
        "Waiting": "等待中",
        "Preparing": "准备中",
        "Preparing...": "准备中…",
        "Transferring": "传输中",
        "Completed": "已完成",
        "Failed": "失败",
        "Cancelled": "已取消",
        "Declined": "已拒绝",
        "No log entries": "暂无日志",
        "Run diagnostics to refresh the log view.": "运行诊断以刷新日志。",
        "Receive requests": "接收请求",
        "Full Access": "完全开放",
        "Trusted Only": "仅受信任设备",
        "Off": "关闭",
        "Items per direction": "每个方向保留数量",
        "Ready": "就绪",
        "Waiting for devices": "正在等待设备",
        "Network unavailable": "网络不可用",
        "Waiting for a usable network path": "正在等待可用网络",
        "Receiver stopped": "接收服务已停止",
        "Target Offline": "目标离线",
        "Choose another device or rescan": "请选择其他设备或重新扫描",
        "All Devices": "所有设备",
        "Broadcast to every online device": "广播到所有在线设备",
        "HTTP Compatibility": "HTTP 兼容模式",
        "HTTPS Default": "HTTPS 默认模式",
        "HTTPS Mode": "HTTPS 模式",
        "Watching": "监视中",
        "Starting": "正在启动",
        "Active": "活动",
        "Idle": "空闲",
        "Available": "可用",
        "Unavailable": "不可用",
        "Listening": "正在监听",
        "Stopped": "已停止",
        "Writable": "可写",
        "Needs attention": "需要处理",
        "Network path": "网络路径",
        "Receiver": "接收服务",
        "TLS identity": "TLS 身份",
        "Storage": "存储",
        "Downloads and media destinations": "下载与媒体保存位置",
        "Runtime": "运行时",
        "Compatibility mode": "兼容模式",
        "Open AirLane…": "打开 AirLane…",
        "All Devices (Broadcast)": "所有设备（广播）",
        "Searching nearby devices…": "正在搜索附近的设备…",
        "Quit AirLane": "退出 AirLane",
        "Auto accept": "自动接收",
        "Ask first": "询问后接收",
        "Trusted only": "仅信任设备",
        "Receiving off": "接收已关闭",
        "Favorite": "收藏",
        "Unfavorite": "取消收藏",
        "Remove device": "移除设备",
        "Forget device": "忘记设备",
        "Receive status": "接收状态",
        "Clear History": "清除历史记录",
        "Cancel": "取消",
        "Accept": "接受",
        "Decline": "拒绝",
        "OK": "好",
        "No Devices Available to Trust": "没有可供信任的设备",
        "PIN Required": "需要 PIN",
        "Retry": "重试",
        "Save": "保存",
        "Remember this device": "记住此设备",
        "The entered PIN will replace the PIN remembered for this device.": "输入的 PIN 将替换此设备已记住的 PIN。",
        "Remembered PINs": "已记住的 PIN",
        "No remembered PINs yet. Sending to a PIN-protected peer will offer to remember it.": "暂无已记住的 PIN。向开启 PIN 的对端发送时可勾选记住。",
        "offline peer": "离线设备",
        "Clear": "清除",
        "Clear remembered PIN": "清除已记住的 PIN",
        "Remembered PIN storage is unavailable. Peers asking for a PIN will prompt again.": "已记住 PIN 的存储不可用。对端要求 PIN 时会重新弹出输入。",
        "Remembered PIN cleared": "已记住的 PIN 已清除",
        "The peer could not verify this Mac's identity": "对方无法验证本 Mac 的身份",
        "The peer declined the transfer": "对方拒绝了本次传输",
        "The peer only accepts transfers from trusted devices": "对方仅接受受信任设备的传输，请先在对方设备上信任本机后再发送",
        "Receiving is turned off on the peer": "对方已关闭接收，请对方开启接收后再发送",
        "Transfer blocked: device not trusted": "已拦截传输：设备未受信任",
        "Transfer blocked: receiving is off": "已拦截传输：接收已关闭",
        "“\\(sender)” tried to send you \\(items). Your receive policy only allows trusted devices.": "“\\(sender)” 尝试向你发送 \\(items)内容。当前接收策略仅允许受信任设备。",
        "“\\(sender)” tried to send you \\(items). Receiving is turned off on this Mac.": "“\\(sender)” 尝试向你发送 \\(items)内容。本机接收已关闭。",
        "Transfer blocked": "已拦截传输",
        "Blocked: Trusted Devices Only": "被拦截：对方仅接受受信任设备",
        "Blocked: Receiving Is Off": "被拦截：对方已关闭接收",
        "Trust This Device": "信任该设备",
        "Open Settings": "打开设置",
        "Turn On Receiving": "开启接收",
        "The peer rejected the submitted PIN": "对方拒绝了提交的 PIN",
        "Could not connect to the peer": "无法连接对方设备",
        "The peer's certificate is not trusted": "无法信任对方证书",
        "The peer returned an unexpected response": "对方返回了异常响应",
        "The transfer failed": "传输失败",
        "Discover an untrusted device on the current LAN, then try again.": "请先在当前局域网中发现一台尚未信任的设备，然后重试。",
        "Trust a Device": "信任设备",
        "Trusted devices may send files without a prompt when receiving is limited to trusted devices. Only trust devices you control.": "当接收范围设为仅受信任设备时，受信任设备可无需确认直接发送文件。请只信任你控制的设备。",
        "Trust Device": "信任设备",
        "Clear AirLane logs?": "清除 AirLane 日志？",
        "This removes the local diagnostic log history.": "这会移除本机的诊断日志历史记录。",
        "AirLane will remember this endpoint and probe it directly. Add its fingerprint to use verified HTTPS.": "AirLane 会记住此端点并直接探测。填写设备指纹即可使用经过验证的 HTTPS。",
        "Add": "添加",
        "Living Room Phone": "客厅手机",
        "Optional SHA-256 fingerprint": "可选的 SHA-256 指纹",
        "Name": "名称",
        "Address": "地址",
        "Port": "端口",
        "Device Could Not Be Added": "无法添加设备",
        "Open Repository": "打开仓库",
        "Continue": "继续",
        "This removes completed and failed transfer records. Saved files are not deleted.": "这会移除已完成和失败的传输记录，但不会删除已保存的文件。",
        "Web Share": "Web 分享",
        "Web share": "Web 分享",
        "Share Files": "分享文件",
        "Share Files via Web…": "通过 Web 分享文件…",
        "Web Receive…": "Web 接收…",
        "Web Share Active": "Web 分享进行中",
        "Web Receive Active": "Web 接收进行中",
        "Stop Web Share": "停止 Web 分享",
        "Web share started": "Web 分享已开启",
        "Web receive started": "Web 接收已开启",
        "Browsers can upload files to this Mac": "浏览器可向此 Mac 上传文件",
        "Web share stopped": "Web 分享已停止",
        "The share link no longer answers": "分享链接已不再响应",
        "Web share failed": "Web 分享启动失败",
        "Set Web Share PIN": "设置 Web 分享 PIN",
        "A random PIN is prefilled. Save it as is, regenerate, or type your own (4-16 characters).": "已预填随机 PIN：可直接保存、重新生成或自行输入（4-16 位）。",
        "Regenerate": "重新生成",
        "PIN length": "PIN 长度",
        "Turn Off Web Share PIN?": "关闭 Web 分享 PIN？",
        "Anyone on your network will then be able to download or upload without a PIN, and share links will stop carrying an access token.": "此后局域网内任何访客都可免 PIN 直接下载或上传，分享链接也不再携带访问令牌。",
        "Turn Off PIN": "关闭 PIN",
        "Web share PIN generated": "已生成 Web 分享 PIN",
        "Web share PIN not applied": "Web 分享 PIN 未应用",
        "A PIN must be 4-16 characters.": "PIN 须为 4-16 位。",
        "A PIN was generated automatically; share links now carry an access token (old plain links no longer work).": "已自动生成 PIN；分享链接改携带访问令牌（旧明文链接不再直接可用）。",
        "Share links carry an access token: visitors open them without typing the PIN. Plain links from before no longer work.": "分享链接携带访问令牌：访客打开即免输 PIN；旧明文链接不再直接可用。",
        "Screenshot sync enabled": "截图同步已开启",
        "Screenshot sync disabled": "截图同步已关闭",
        "Screenshot folder watcher stopped": "截图文件夹监视已停止",
        "Compatibility mode enabled": "兼容模式已开启",
        "HTTPS mode enabled": "HTTPS 模式已开启",
        "Local receiver prefers HTTP compatibility": "本地接收服务优先使用 HTTP 兼容模式",
        "Local receiver prefers HTTPS": "本地接收服务优先使用 HTTPS",
        "Incoming transfer failed": "入站传输失败",
        "Operation Log": "操作日志",
        "Write a short entry to the local log for menu, receive, and settings actions.": "菜单动作、接收裁决与开关变更会在本地日志留下一条动作名记录。",
        "Share": "共享",
        "Choose": "选择",
        "Export": "导出",
        "Choose where received files are saved.": "选择接收文件的保存位置。",
        "Choose where received images and videos are saved.": "选择接收图片和视频的保存位置。",
        "Choose folder": "选择文件夹",
        "Remove manual device": "移除手动设备",
        "Remove exclusion pattern": "移除排除模式",
        "Add exclusion pattern": "添加排除模式",
        "Add pattern, e.g. Screenshot*": "添加模式，如 Screenshot*",
        "Screenshot Exclusions": "截图排除模式",
        "Filename patterns (glob: * and ?) that skip automatic sending. Patterns match the whole filename.": "文件名模式（glob，支持 * 与 ?）：命中的截图跳过自动发送。模式匹配整个文件名。",
        "No patterns — every screenshot is sent.": "暂无模式——所有截图都会发送。",
        "Auto Accept": "自动接受",
        "Approve browser requests without confirmation.": "无需确认即批准浏览器请求。",
        "Require PIN": "需要 PIN",
        "Browsers must enter this PIN before downloading or uploading.": "浏览器下载或上传前需输入此 PIN。",
        "Current PIN": "当前 PIN",
        "Set PIN…": "设置 PIN…",
        "Change PIN…": "更改 PIN…",
        "Copied": "已复制",
        "Copy": "复制",
        "Copy link": "复制链接",
        "Copy Access Address": "复制访问地址",
        "Accepted": "已接受",
        "Browsers that open the link will ask for your approval here.": "打开链接的浏览器会在此请求你的批准。",
        "Offered files": "分享文件",
        "Receive page": "接收页",
        "Browsers can upload files here": "浏览器可在此上传文件",
        "Unknown": "未知",
        "Unknown device": "未知设备",
        "Browser": "浏览器",
        "Device Name": "设备名称",
        "The name other devices see when discovering this Mac.": "其他设备发现此 Mac 时看到的名称。",
        "Save device name": "保存设备名称",
        "Local alias": "本地别名",
        "Save local alias": "保存本地别名",
        "Renamed": "已重命名",
        "Rename device": "重命名设备",
        "Device settings migrated": "设备设置已迁移",
        "Device keys with no matching device were discarded:": "以下设备键因未匹配到设备而被丢弃：",
        "Dismiss": "知道了",
        "Device keys migrated": "设备键已迁移",
        "Screenshot skipped by rule": "截图已按规则跳过",
        "Show QR code": "显示二维码",
        "Scan to open": "扫码打开",
        "Close": "关闭",
        "About AirLane": "关于 AirLane",
        "Edit": "编辑",
        "Window": "窗口",
        "Close Window": "关闭窗口",
        "Undo": "撤销",
        "Redo": "重做",
        "Cut": "剪切",
        "Paste": "粘贴",
        "Select All": "全选",
        "Minimize": "最小化",
        "Zoom": "缩放",
        "Clipboard image received from \\(sender)": "已接收来自 \\(sender) 的剪贴板图片",
        "Clipboard image sent to \\(names)": "剪贴板图片已发送至 \\(names)",
        "No sendable content in the clipboard": "剪贴板中没有可发送的内容",
        "Copy text or an image on this Mac, then send it again.": "在这台 Mac 上复制文本或图片后重试",
        "Image too large to sync": "图片过大未同步",
        "Queued": "排队中",
        "Sending to \\(n) devices...": "正在发送至 \\(n) 台设备…",
        "Send target: \\(n) devices": "发送目标：\\(n) 台设备",
        "\\(succeeded)/\\(count) devices succeeded": "\\(succeeded)/\\(count) 台设备成功",
        "Transfer cancelled while queued": "已取消排队中的传输",
        "A send is already in progress": "已在发送中",
        "Please wait for the current batch to finish before starting another one.": "请等待当前批次发送完成后再发起",
        "Row selected": "已选中",
        "Row not selected": "未选中",
        "Received from Web browser": "已从网页接收",
        "Web browser upload · \\(count) · \\(size)": "网页上传 · \\(count) · \\(size)",
        "Search transfers": "搜索传输记录",
        "Clear search": "清除搜索词",
        "Match Case": "区分大小写",
        "Whole Word": "全字匹配",
        "Regular Expression": "使用正则表达式",
        "Invalid search pattern": "正则表达式无效",
        "Invalid date range": "结束日期不能早于开始日期",
        "Time Range": "时间范围",
        "Sort Order": "排序方式",
        "Any Time": "不限时间",
        "Today": "今天",
        "Last 7 Days": "最近 7 天",
        "Last 30 Days": "最近 30 天",
        "Custom Range": "自定义时间",
        "From Date": "开始日期",
        "To Date": "结束日期",
        "Newest First": "最新优先",
        "Oldest First": "最早优先",
        "Name A-Z": "文件名升序",
        "Name Z-A": "文件名降序",
        "Smallest First": "文件大小从小到大",
        "Largest First": "文件大小从大到小",
        "Reset": "重置",
        "Reset filters and sort": "重置筛选和排序",
        "No matching transfers": "没有符合筛选条件的记录",
        "Adjust the search text or filters to see more transfers.": "调整搜索词或筛选条件可查看更多记录。",
    ]
}

@MainActor
func AirLaneText(_ value: String) -> Text {
    Text(verbatim: AirLaneLocalization.localized(value))
}
