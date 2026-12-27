import Foundation

/// 设备行子菜单动作语义（子菜单+首项行主体形态）：设备行挂 NSMenuItem
/// 标准子菜单补齐纯键盘可达性，首项恒为切换选择（切换该组勾选），收
/// 藏/取消收藏随收藏态翻转，移除设备恒在场（用户显式动作不设限），忘
/// 记设备在可忘记条件下随列。本枚举只承载语义 kind——项序由
/// `plan(isFavorite:canForget:)` 纯函数产出，文案与图标由 app 渲染层按
/// kind 查本地化表产出行（自测只断言语义 kind）。
public enum DeviceRowSubmenuAction: Equatable, Sendable {
    /// 切换选择（恒为首项）：切换该设备组进出勾选集合。
    case toggleSelection
    /// 收藏（未收藏态）：将设备组加入收藏。
    case favorite
    /// 取消收藏（已收藏态）：将设备组移出收藏。
    case unfavorite
    /// 移除设备（恒在场）：该设备的注册表条目整档移除——匹配手动对端
    /// 时连配置档与信任指纹联动清除；与忘记设备（只清记忆、行保留）
    /// 语义互补。
    case removeDevice
    /// 忘记设备（canForget 条件下）：移除该组历史与收藏记录。
    case forgetDevice

    /// 设备行子菜单项序（纯函数）：首项恒为切换选择；收藏项随
    /// isFavorite 翻转——未收藏列 favorite、已收藏列 unfavorite（二者
    /// 互斥）；移除设备恒在场（在线/离线均可移除）；canForget 为 false
    /// 时无忘记设备项（项集合收为三项）。
    public static func plan(isFavorite: Bool, canForget: Bool) -> [DeviceRowSubmenuAction] {
        var actions: [DeviceRowSubmenuAction] = [.toggleSelection]
        actions.append(isFavorite ? .unfavorite : .favorite)
        actions.append(.removeDevice)
        if canForget {
            actions.append(.forgetDevice)
        }
        return actions
    }
}
