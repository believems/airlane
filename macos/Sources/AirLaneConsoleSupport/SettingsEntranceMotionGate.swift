import Foundation

/// 设置窗入场动效调度判据（纯函数单源）：系统减弱动态效果开启或界面
/// 模糊特效关闭，任一命中即入场动画不调度——blur 半径直通 0、进度
/// 直通终值、入场宿主 task 早退不投递 settle 通知（特效关闭时仍发
/// settle 会触发一次无意义的 settled 滤镜扫描，早退判式从源头避免）。
/// reduceMotion（系统辅助功能层）优先级高于特效开关：两者叠加取更
/// 保守的禁用态。
public enum SettingsEntranceMotionGate {
    /// 入场动画是否调度：reduceMotion 关闭且特效开启。
    public static func isEntranceAnimationEnabled(
        reduceMotion: Bool,
        effectsEnabled: Bool
    ) -> Bool {
        !reduceMotion && effectsEnabled
    }
}
