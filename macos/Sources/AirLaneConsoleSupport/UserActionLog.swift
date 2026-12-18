import Foundation

/// 用户动作日志门面：动作名一行落盘（时间戳在此层自动附加，调用方只
/// 传动作名），与网络日志共用 FileLogStore 的轮转与保留策略。门控开
/// 关由调用方注入——设置页「操作日志」开关关闭时静默不落盘，网络日
/// 志不受影响。落盘通道与格式同 FileLogger（ISO8601 前缀）；store 注
/// 入使门控行为可在自测中以临时目录隔离验证。
public enum UserActionLog {
    public static func record(
        _ actionName: String,
        isEnabled: Bool,
        store: FileLogStore,
        now: Date = Date()
    ) async {
        guard isEnabled else { return }
        let formatter = ISO8601DateFormatter()
        await store.persist("[\(formatter.string(from: now))] User action: \(actionName)\n")
    }

    /// 退出路径同步通道：行格式与 record 完全一致（ISO8601 前缀一行），
    /// 落盘走 store 的 O_APPEND 同步直写——进程即将终止时异步 Task 无法
    /// 保证执行，quit 动作日志必须同步写完才允许退出。
    public static func recordSynchronously(
        _ actionName: String,
        isEnabled: Bool,
        store: FileLogStore,
        now: Date = Date()
    ) {
        guard isEnabled else { return }
        let formatter = ISO8601DateFormatter()
        store.persistSynchronously("[\(formatter.string(from: now))] User action: \(actionName)\n")
    }
}
