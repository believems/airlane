#ifndef AIRLANETRANS_TRANS_CORE_LIMITS_H
#define AIRLANETRANS_TRANS_CORE_LIMITS_H

#include <cstddef>
#include <cstdint>

namespace airlanetrans {

// ── 连接与并发限额 ──────────────────────────────────────────────
// 入站并发连接上限（超限 accept 后回 429 并关连接）。
constexpr int kMaxConcurrentConnections = 64;
// 活跃 upload 会话并发上限（prepare-upload 时超限回 429，errorText=upload_busy）。
constexpr int kMaxActiveUploads = 8;
// 出站 exchange 线程池上限（有界池）。
constexpr int kOutboundExchangePoolLimit = 4;

// ── body 与头区上限 ─────────────────────────────────────────────
// 请求 body 上限 1GiB（承袭 HttpWire HTTP_BODY_LIMIT_BYTES；超限归 400）。
constexpr uint64_t kHttpBodyLimitBytes = 1073741824ull;
// 响应收拢 body 上限 64MiB（malformed fail-closed 防失控）。
constexpr uint64_t kResponseBodyLimitBytes = 64ull * 1024 * 1024;
// 请求/响应头区收拢上限 64KiB（控制面头为 KB 级；超限 fail-closed 断连，
// 防慢速攻击以巨量头区字节占位）。
constexpr uint64_t kHeaderAreaLimitBytes = 64ull * 1024;
// request 事件 bodyText 限幅：超限正文留 staging 临时文件，事件改携
// bodyTextFile＋bodyTruncated（控制面常规 payload 为 KB 级）。
constexpr uint64_t kRequestBodyTextLimitBytes = 64ull * 1024;

// ── staging 落盘 ────────────────────────────────────────────────
// BufWriter 聚合块粒度 512KiB。
constexpr size_t kStagingBlockBytes = 512ull * 1024;
// BufWriter 聚合块上限 16（512KiB×16＝8MiB/连接，超限同步 flush）。
constexpr int kStagingAggregationBlocks = 16;
// 低内存档（totalMemory<4GB）聚合块上限 8（4MiB/连接，语义不变）。
constexpr int kStagingAggregationBlocksLowMemory = 8;
// 冲突改名「stem (N).ext」探测上限。
constexpr int kStagingMaxCollisionProbes = 10000;

// ── 停摆/空闲/超时 ──────────────────────────────────────────────
// upload 停摆 fail-fast 阈值 15s（poll 超时＋定长未收满→500 upload_stalled）。
constexpr int64_t kUploadStallFailFastMs = 15000;
// 会话空闲回收 300s（60s 周期扫描，超时摘表＋sessionIdleTimeout 事件）。
constexpr int64_t kSessionIdleTimeoutMs = 300000;
constexpr int64_t kIdleReclaimScanIntervalMs = 60000;
// 控制面头区收齐超时 30s（防慢速攻击持连接占位）。
constexpr int64_t kControlHeaderTimeoutMs = 30000;
// 控制面 body 逐块超时 30s（相邻数据块无新数据即断连）。
constexpr int64_t kControlBodyChunkTimeoutMs = 30000;
// 出站 connect 超时 8s。
constexpr int64_t kConnectTimeoutMs = 8000;
// prepare 响应超时 70s（跨决策窗 60+10s）。
constexpr int64_t kPrepareResponseTimeoutMs = 70000;
// 决策回传超时 60s（C++ 单源：到点未回传＝403＋decisionTimeout 事件）。
constexpr int64_t kDecisionTimeoutMs = 60000;

// ── TCP keepalive（死端检测兜底）────────────────────────────────
constexpr int kKeepaliveIdleSecs = 60;
constexpr int kKeepaliveIntervalSecs = 10;
constexpr int kKeepaliveCount = 3;

// ── 事件队列容量（有界容量＋背压纪律）───────────────────────────
// request 事件队列上限：投满即背压暂停 accept（不丢已收请求）。
constexpr size_t kEventQueueRequestLimit = 256;
// 可合并进度事件容量（快照语义，满丢旧——终态 100% 恒发收口）。
constexpr size_t kEventQueueProgressLimit = 256;
// 日志事件容量（诊断尽力而为，满丢新）。
constexpr size_t kEventQueueLogLimit = 64;

// ── 进度 ────────────────────────────────────────────────────────
// 增量进度呈报步进（written 跨 ≥5% expectedSize 才呈报一次）。
constexpr int kUploadProgressStepPercent = 5;

// ── 出站流送 ────────────────────────────────────────────────────
// 出站 upload 流送分块粒度 1MiB。
constexpr uint64_t kOutboundUploadChunkBytes = 1024ull * 1024;
// 兜底桥喂档信用窗 2×1MiB（窗满拒供，空出发 exchangeFlowCredit 续推）。
constexpr int kBridgeFeedCreditChunks = 2;

// ── accept 三分类容错（资源类指数退避）──────────────────────────
constexpr int64_t kAcceptResourceBackoffInitialMs = 100;
constexpr int64_t kAcceptResourceBackoffMaxMs = 10000;

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_CORE_LIMITS_H
