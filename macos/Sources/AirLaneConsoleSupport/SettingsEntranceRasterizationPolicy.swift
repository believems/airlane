import Foundation

/// 设置窗 hostingView 根 layer 栅格化生命周期（纯函数单源，v3 时序）：
/// 开窗首帧静态树栅格化（windowWillShow → true——树静态渲染便宜，首
/// 帧立即可见，特效开态窗不再 live×数十 blur 首渲卡死；特效关态此值
/// 即终态）；特效开态在首帧后约 0.3 秒转 live 动画期
/// （entranceAnimationLive → false，入场动画帧 live 提交，窗已显示
/// 渐变可见）；换页进 live 提交串（pageWillChange → false，深浅外观
/// 与开关状态同路——true×换页提交串＝每笔全窗重栅×深色单栅 1.3 秒
/// 数十秒级，直通形态已回退）；恢复收敛一次栅格化：入场 settle 通知
/// （entranceDidSettle → true，特效开态动画终）或静态静默届满
/// （entranceQuiesced → true，0.3 秒延迟定时——特效关态换页的唯一
/// 恢复路径，开态与 settle 竞争被取消）。
/// 判别键注入位 debugForceRasterization 由 app 侧读
/// airlane.debug.rasterize.forceEnabled 传入，键开启时恒 true。
/// 三参签名保留：effectsEnabled 不差异化目标值（开关只影响控制器
/// 调度层的事件可达性——开态才有动画期转换与 settle，关态只有静默
/// 恢复定时），矩阵把「开关两态无差别」钉死防回归。
public enum SettingsEntranceRasterizationPolicy {
    /// 栅格化生命周期事件。
    public enum Event: Equatable, Sendable {
        /// 开窗（showSettingsWindow）：首帧静态树栅格化。特效开态窗立即
        /// 出现（治 live 首渲卡死）；关态此值即终态。
        case windowWillShow
        /// 开窗首帧栅格后的 live 动画期转换（仅特效开态调度，约 0.3 秒
        /// 定时）：入场动画帧 live 提交。
        case entranceAnimationLive
        /// TAB 切页（selectCategory）：整树经 .id(trigger) 身份重建，
        /// live 提交串开始（深浅与开关状态同路）。F3 换页重建窗后调度
        /// 层不再派发本事件（换页走窗重建路径——新窗 show→true 首帧即
        /// 终态）；事件语义保留供回归矩阵钉死与回退参考。
        case pageWillChange
        /// 入场动画 settle 通知到达（特效开态可达，动画已终）：恢复
        /// 栅格化；与静默恢复定时竞争，settle 先到即取消定时。
        case entranceDidSettle
        /// 静态静默届满（0.3 秒延迟恢复定时）：提交串静默后一次栅格化
        /// ——特效关态换页的唯一恢复路径（无 settle 事件）。
        case entranceQuiesced
    }

    /// 事件到栅格化目标态的映射（纯函数，参数注入）：
    /// - debugForceRasterization（判别键注入，默认 false）：true 时无
    ///   视事件恒 true——复测定位「位图缓存是否关键」。
    /// - windowWillShow / entranceDidSettle / entranceQuiesced → true
    ///   （首帧静态栅格 / settle 恢复 / 静默恢复）。
    /// - entranceAnimationLive / pageWillChange → false（动画期与换页
    ///   live 提交串）。
    /// - effectsEnabled 不参与映射（事件可达性由控制器调度层分派）。
    public static func targetRasterization(
        for event: Event,
        effectsEnabled: Bool,
        debugForceRasterization: Bool = false
    ) -> Bool {
        if debugForceRasterization {
            return true
        }
        switch event {
        case .windowWillShow, .entranceDidSettle, .entranceQuiesced:
            return true
        case .entranceAnimationLive, .pageWillChange:
            return false
        }
    }
}
