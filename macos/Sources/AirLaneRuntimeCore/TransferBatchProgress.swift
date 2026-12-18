import Foundation

/// 拖放批次聚合进度（已入宪）：纯函数——批次记录先过滤终态，
/// 活跃记录求和（transferredBytes 沿用 TransferDomain 的 min 上限截断口
/// 径，聚合分子不越分母）；任一活跃记录 `totalBytes <= 0`（聚合分母无
/// 效）或无活跃记录（空集合/全终态）返回 nil——nil 即降级信号，消费侧
/// 回退单焦点行呈现。
public enum TransferBatchProgress {
    public static func aggregate(
        records: [TransferRecord]
    ) -> (transferredBytes: Int64, totalBytes: Int64)? {
        let activeRecords = records.filter { !$0.status.isTerminal }
        guard !activeRecords.isEmpty else { return nil }

        var transferredBytes: Int64 = 0
        var totalBytes: Int64 = 0
        for record in activeRecords {
            let recordTotal = record.totalBytes
            guard recordTotal > 0 else { return nil }
            totalBytes += recordTotal
            transferredBytes += min(record.transferredBytes, recordTotal)
        }
        return (transferredBytes, totalBytes)
    }
}
