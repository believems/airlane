#include "event_queue.h"

namespace airlanetrans {

namespace {

/** 进度合并键：出站进度按 reqId（前缀字节不入 sessionId 字符域，与入站
 *  sessionId+fileId 键零碰撞）；其余＝入站 sessionId+fileId。 */
std::string ProgressKey(const TransportEvent& event) {
  if (event.kind == EventKind::kOutboundProgress) {
    return std::string("\x1e") + std::to_string(event.reqId);
  }
  return event.sessionId + '\x1f' + event.fileId;
}

} // namespace

bool EventQueue::PushRequest(TransportEvent&& event) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (requestCount_ >= kEventQueueRequestLimit) {
    // 投满：丢本件＋背压置位（accept 已暂停形态下的防御路径；不丢已收）
    backpressure_ = true;
    return false;
  }
  event.kind = EventKind::kRequest;
  queue_.push_back(Entry{EventClass::kRequest, std::move(event)});
  requestCount_ += 1;
  AdjustBackpressureLocked();
  return true;
}

void EventQueue::PushMustDeliver(TransportEvent&& event) {
  std::lock_guard<std::mutex> lock(mutex_);
  queue_.push_back(Entry{EventClass::kMustDeliver, std::move(event)});
}

void EventQueue::PushProgress(TransportEvent&& event) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (event.kind != EventKind::kOutboundProgress) {
    event.kind = EventKind::kUploadProgress;
  }
  const std::string key = ProgressKey(event);
  const auto found = progressIndex_.find(key);
  if (found != progressIndex_.end()) {
    // 同键合并：原地快照更新（最新值语义，保留原队列位置）
    found->second->event = std::move(event);
    return;
  }
  if (progressCount_ >= kEventQueueProgressLimit) {
    // 容量满丢旧（最旧进度条目淘汰——终态 100% 恒发收口无损）
    EvictOldestProgressLocked();
  }
  queue_.push_back(Entry{EventClass::kProgress, std::move(event)});
  progressCount_ += 1;
  progressIndex_[key] = std::prev(queue_.end());
}

void EventQueue::PushLog(TransportEvent&& event) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (logCount_ >= kEventQueueLogLimit) {
    // 容量满丢新（诊断尽力而为）
    return;
  }
  event.kind = EventKind::kLog;
  queue_.push_back(Entry{EventClass::kLog, std::move(event)});
  logCount_ += 1;
}

bool EventQueue::Pop(TransportEvent& out) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (queue_.empty()) {
    return false;
  }
  Entry entry = std::move(queue_.front());
  queue_.pop_front();
  switch (entry.cls) {
    case EventClass::kRequest:
      requestCount_ -= 1;
      break;
    case EventClass::kProgress:
      progressCount_ -= 1;
      progressIndex_.erase(ProgressKey(entry.event));
      break;
    case EventClass::kLog:
      logCount_ -= 1;
      break;
    case EventClass::kMustDeliver:
      break;
  }
  AdjustBackpressureLocked();
  out = std::move(entry.event);
  return true;
}

bool EventQueue::RequestBackpressure() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return backpressure_;
}

size_t EventQueue::TotalSize() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return queue_.size();
}

size_t EventQueue::RequestCount() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return requestCount_;
}

size_t EventQueue::ProgressCount() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return progressCount_;
}

size_t EventQueue::LogCount() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return logCount_;
}

void EventQueue::EvictOldestProgressLocked() {
  for (auto it = queue_.begin(); it != queue_.end(); ++it) {
    if (it->cls == EventClass::kProgress) {
      progressIndex_.erase(ProgressKey(it->event));
      queue_.erase(it);
      progressCount_ -= 1;
      return;
    }
  }
}

void EventQueue::AdjustBackpressureLocked() {
  // 投满即背压（acceptor 暂停 accept）；消费出队腾出槽位即恢复
  backpressure_ = requestCount_ >= kEventQueueRequestLimit;
}

} // namespace airlanetrans
