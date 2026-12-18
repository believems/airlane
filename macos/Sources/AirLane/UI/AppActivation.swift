import AppKit

/// 弹出面板（runModal 模态弹窗/设置窗）前先请求激活本应用。菜单栏
/// accessory 形态（LSUIElement）下点击状态栏菜单不会自动激活本应用，
/// 未激活时面板弹在前台应用窗口后面、事件仍由本应用模态会话独占，
/// 面板不可交互成隐形模态。macOS 14 起官方迁移指引改用无参
/// activate()（SDK 头仅声明未来弃用，未言参数忽略）；activate 为协作
/// 式激活，框架不保证必然激活，用户交互窗口内生效。13 及以下沿用
/// ignoringOtherApps 硬拉前台。runModal 自带面板显示与 key 化，激活
/// 在前即得前台。
@MainActor
func activateAppBeforeModalPanel() {
    if #available(macOS 14.0, *) {
        NSApp.activate()
    } else {
        NSApp.activate(ignoringOtherApps: true)
    }
}
