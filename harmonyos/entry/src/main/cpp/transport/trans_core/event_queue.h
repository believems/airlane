#ifndef AIRLANETRANS_TRANS_CORE_EVENT_QUEUE_H
#define AIRLANETRANS_TRANS_CORE_EVENT_QUEUE_H

#include <cstddef>
#include <cstdint>
#include <list>
#include <mutex>
#include <string>
#include <unordered_map>

#include "limits.h"

namespace airlanetrans {

/** 事件类（容量/合并/必达分级）：request 有界＋背压；必达无丢弃；进度可合并；日志尽力而为。 */
enum class EventClass { kRequest, kMustDeliver, kProgress, kLog };

/** 事件类型（TSF 投递面单队列多路复用）。 */
enum class EventKind {
  kLog,
  kRequest,
  kUploadProgress,
  kUploadSettled,
  kSessionIdleTimeout,
  kDecisionTimeout,
  kOutboundOutcome,
  kExchangeFlowCredit,
  kOutboundProgress,
  kServerFatal,
};

/**
 * 事件载荷（全 string/number/boolean 字段，零共享 buffer；napi 层转 JS
 * 普通对象）。未用字段为默认值。
 */
struct TransportEvent {
  EventKind kind = EventKind::kLog;

  // request 面（控制面请求整块上抛）
  uint64_t reqId = 0;
  std::string method;
  /** 原始未脱敏 path（ArkTS 路由与请求日志行原封消费，脱敏在打点侧）。 */
  std::string path;
  /** raw query 提取的 pin 值（仅字段供给；401 判定责任单源在 ArkTS 安全门）。 */
  std::string submittedPin;
  std::string bodyText;
  /** bodyText 超限幅时的临时文件路径（超限正文留 staging 临时位）。 */
  std::string bodyTextFile;
  bool bodyTruncated = false;
  std::string remoteAddress;

  // 进度/终态面
  std::string sessionId;
  std::string fileId;
  /** 百分比：入站 upload 为 ≥5% 步进呈报值（99 钳）；出站 fd 直读档为整数
   * 百分比（每跨一个百分点呈报一次，终了 100）。 */
  int percent = 0;
  /** 出站进度面：已写出正文字节（size 承载声明总量）。 */
  uint64_t bytesWritten = 0;
  /** uploadSettled 终态：completed/oversize/error。 */
  std::string outcome;
  int statusCode = 0;
  std::string reason;
  std::string finalPath;
  std::string sha256Hex;
  uint64_t size = 0;
  bool sha256Matched = false;
  bool renamed = false;

  // 出站 outcome 面（ExchangeOutcome 同构）
  bool ok = false;
  bool timedOut = false;
  bool fingerprintMatches = false;
  std::string responseText;
  std::string outboundBodyText;
  std::string errorText;
  std::string fingerprintHex;

  // 日志面（脱敏在打点侧完成）
  std::string line;
};

/**
 * TSF 投递前的事件多路复用队列（有界容量＋背压纪律）：
 * - request 上限 256：投满置背压标记（acceptor 暂停 accept；ArkTS 消费
 *   出队后恢复），不丢已收请求；
 * - 终态/错误/出站 outcome＝必达（无丢弃路径，产率受连接/upload 限额钳制）；
 * - 进度可合并：入站同 (sessionId,fileId) 键、出站同 reqId 键原地快照更新
 *   （最新值语义），容量 256 满丢旧（最旧键淘汰——终态恒发收口无损）；
 * - 日志容量 64 满丢新（诊断尽力而为）。
 * 线程安全（会话/出站/acceptor 线程投递，TSF 泵线程消费）。
 */
class EventQueue {
public:
  /**
   * request 事件入队：队内 request 计数达上限时丢弃本件并置背压
   * （返回 false＝被丢；调用方消费 RequestBackpressure 暂停 accept）。
   */
  bool PushRequest(TransportEvent&& event);

  /** 必达入队（终态/错误/出站 outcome——零丢弃路径）。 */
  void PushMustDeliver(TransportEvent&& event);

  /** 进度入队（同键合并快照；容量满丢旧）：kind 为 kOutboundProgress 时按
   *  reqId 键合并，其余一律作入站 kUploadProgress（sessionId+fileId 键）。 */
  void PushProgress(TransportEvent&& event);

  /** 日志入队（容量满丢新）。 */
  void PushLog(TransportEvent&& event);

  /** FIFO 出队（全部事件类混合序）；空队返回 false。 */
  bool Pop(TransportEvent& out);

  /** request 背压标记（acceptor 消费：true＝暂停 accept）。 */
  bool RequestBackpressure() const;

  /** 队内总事件数（诊断/测试）。 */
  size_t TotalSize() const;
  size_t RequestCount() const;
  size_t ProgressCount() const;
  size_t LogCount() const;

private:
  void EvictOldestProgressLocked();
  void AdjustBackpressureLocked();

  mutable std::mutex mutex_;
  struct Entry {
    EventClass cls;
    TransportEvent event;
  };
  /** FIFO 队体：std::list（erase/pop 仅作废被删元素的迭代器——进度合并
   *  索引持迭代器跨 pop 存活，deque 会全量作废致悬空）。 */
  std::list<Entry> queue_;
  /** 进度合并索引（键→队内条目迭代器；原地快照更新）。 */
  std::unordered_map<std::string, std::list<Entry>::iterator> progressIndex_;
  size_t requestCount_ = 0;
  size_t progressCount_ = 0;
  size_t logCount_ = 0;
  bool backpressure_ = false;
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_CORE_EVENT_QUEUE_H
