import Darwin
import Foundation

/// 传输监听备选端口状态机（纯函数决策）：监听失败（EADDRINUSE 类端口
/// 不可用）按候选链逐个重试，非端口错误直通终态，全候选耗尽进终态。
/// 备选序与子网探测序对齐（53318 → 53319 → 53317 → 随机高位一次），
/// 保证对端探测路径最短；端口是协议宣告值（发现消息 port 字段可配
/// 置），备选生效后 announce/register 回写实际监听端口即不构成协议
/// 错配——NO FALLBACK 约束（防 HTTPS→HTTP 协议降级）保留原语义。
public enum TransferListenPortFallback {
    /// 监听失败分类：端口不可用（可备选重试）与其他错误（证书/参数类
    /// ，直通终态可见化）。
    public enum ListenFailure: Equatable, Sendable {
        case portUnavailable
        case other
    }

    /// 备选下一步：重试下一候选端口，或全耗尽终态。
    public enum NextStep: Equatable, Sendable {
        case retry(UInt16)
        case terminal
    }

    /// POSIX 码判端口不可用（EADDRINUSE=48，端口被占）。
    public static func isPortUnavailable(posixCode: Int32) -> Bool {
        posixCode == EADDRINUSE
    }

    /// 失败分类到下一步：非端口错误直通终态；端口不可用取下一候选，
    /// 无下一候选进终态。候选列表由调用方单源生成（app 侧
    /// candidateListenPorts），本函数只做序推进。
    public static func nextStep(
        afterFailure failure: ListenFailure,
        candidates: [UInt16],
        currentIndex: Int
    ) -> NextStep {
        switch failure {
        case .other:
            return .terminal
        case .portUnavailable:
            let nextIndex = currentIndex + 1
            guard nextIndex < candidates.count else { return .terminal }
            return .retry(candidates[nextIndex])
        }
    }

    /// 重试冷却判定（沿用 UDP 自愈 2 秒语义）：距上次失败不足冷却窗的
    /// 重试请求被节流，防失败抖动风暴；无失败记录即放行。
    public static func isRetryAllowed(
        lastFailureAt: Date?,
        now: Date,
        cooldown: TimeInterval
    ) -> Bool {
        guard let lastFailureAt else { return true }
        return now.timeIntervalSince(lastFailureAt) >= cooldown
    }

    /// announce/register 的 port 字段回写值：监听生效即回写实际端口
    /// （对端按宣告端口直连，备选端口生效无感），终态（无监听）返回
    /// nil——发失效端口会误导对端连接，终态下发现宣告停止（与传输
    /// 监听死亡一致）。
    public static func announcedPort(effectiveListenPort: UInt16?) -> Int? {
        effectiveListenPort.map(Int.init)
    }
}
