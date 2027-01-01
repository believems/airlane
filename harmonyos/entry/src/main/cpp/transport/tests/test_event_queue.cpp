#include <string>
#include <vector>

#include "../trans_core/event_queue.h"
#include "../trans_core/limits.h"
#include "test_harness.h"

namespace {

using airlanetrans::EventClass;
using airlanetrans::EventKind;
using airlanetrans::EventQueue;
using airlanetrans::TransportEvent;

TransportEvent MakeRequest(uint64_t reqId) {
  TransportEvent event;
  event.kind = EventKind::kRequest;
  event.reqId = reqId;
  event.method = "POST";
  event.path = "/api/localsend/v2/register";
  return event;
}

TransportEvent MakeProgress(const std::string& sessionId, int percent) {
  TransportEvent event;
  event.kind = EventKind::kUploadProgress;
  event.sessionId = sessionId;
  event.fileId = "f1";
  event.percent = percent;
  return event;
}

TransportEvent MakeLog(const std::string& line) {
  TransportEvent event;
  event.kind = EventKind::kLog;
  event.line = line;
  return event;
}

} // namespace

// ── 必达与出队序 ────────────────────────────────────────────────

ATL_CASE(event_queue, mustDeliver_neverDropped) {
  EventQueue queue;
  // 必达面（终态/错误/outcome）无丢弃路径：连投超 request 上限量级仍全在队
  for (int i = 0; i < 1000; i += 1) {
    TransportEvent event;
    event.kind = EventKind::kUploadSettled;
    event.sessionId = "s" + std::to_string(i);
    queue.PushMustDeliver(std::move(event));
  }
  ATL_CHECK_EQ(queue.TotalSize(), size_t(1000));
  int popped = 0;
  TransportEvent out;
  while (queue.Pop(out)) {
    popped += 1;
  }
  ATL_CHECK_EQ(popped, 1000);
}

ATL_CASE(event_queue, fifoOrder_mixedClasses) {
  EventQueue queue;
  queue.PushRequest(MakeRequest(1));
  queue.PushMustDeliver([] {
    TransportEvent event;
    event.kind = EventKind::kServerFatal;
    event.errorText = "fatal";
    return event;
  }());
  queue.PushLog(MakeLog("line"));
  TransportEvent out;
  ATL_CHECK(queue.Pop(out));
  ATL_CHECK_EQ(out.kind, EventKind::kRequest);
  ATL_CHECK(queue.Pop(out));
  ATL_CHECK_EQ(out.kind, EventKind::kServerFatal);
  ATL_CHECK(queue.Pop(out));
  ATL_CHECK_EQ(out.kind, EventKind::kLog);
  ATL_CHECK(!queue.Pop(out));
}

ATL_CASE(event_queue, requestFields_carried) {
  EventQueue queue;
  TransportEvent request = MakeRequest(42);
  request.submittedPin = "1234";
  request.bodyText = "{\"alias\":\"设备\"}";
  request.remoteAddress = "192.168.1.9";
  queue.PushRequest(std::move(request));
  TransportEvent out;
  queue.Pop(out);
  ATL_CHECK_EQ(out.reqId, uint64_t(42));
  ATL_CHECK_STREQ(out.method, "POST");
  ATL_CHECK_STREQ(out.path, "/api/localsend/v2/register");
  ATL_CHECK_STREQ(out.submittedPin, "1234");
  ATL_CHECK_STREQ(out.bodyText, "{\"alias\":\"设备\"}");
  ATL_CHECK_STREQ(out.remoteAddress, "192.168.1.9");
}

// ── request 有界＋背压 ──────────────────────────────────────────

ATL_CASE(event_queue, requestLimit_backpressureFlag) {
  EventQueue queue;
  for (size_t i = 0; i < airlanetrans::kEventQueueRequestLimit; i += 1) {
    const bool accepted = queue.PushRequest(MakeRequest(i));
    ATL_CHECK(accepted);
  }
  ATL_CHECK_EQ(queue.RequestCount(), airlanetrans::kEventQueueRequestLimit);
  ATL_CHECK(queue.RequestBackpressure());
  // 投满后新 request 被丢（返回 false），背压维持
  const bool dropped = queue.PushRequest(MakeRequest(999));
  ATL_CHECK(!dropped);
  ATL_CHECK_EQ(queue.RequestCount(), airlanetrans::kEventQueueRequestLimit);
}

ATL_CASE(event_queue, backpressure_releasedOnConsume) {
  EventQueue queue;
  for (size_t i = 0; i < airlanetrans::kEventQueueRequestLimit; i += 1) {
    queue.PushRequest(MakeRequest(i));
  }
  ATL_CHECK(queue.RequestBackpressure());
  TransportEvent out;
  queue.Pop(out);
  ATL_CHECK(!queue.RequestBackpressure());
}

ATL_CASE(event_queue, acceptedRequests_neverDropped) {
  EventQueue queue;
  for (size_t i = 0; i < airlanetrans::kEventQueueRequestLimit; i += 1) {
    queue.PushRequest(MakeRequest(i));
  }
  // 满档后的第 257 件丢弃，已收 256 件全部送达
  size_t popped = 0;
  TransportEvent out;
  while (queue.Pop(out)) {
    popped += 1;
  }
  ATL_CHECK_EQ(popped, size_t(256));
}

// ── 进度可合并（快照语义）──────────────────────────────────────

ATL_CASE(event_queue, progress_mergedSameKeySnapshot) {
  EventQueue queue;
  queue.PushProgress(MakeProgress("s1", 10));
  queue.PushProgress(MakeProgress("s1", 50));
  queue.PushProgress(MakeProgress("s1", 80));
  ATL_CHECK_EQ(queue.TotalSize(), size_t(1));
  TransportEvent out;
  queue.Pop(out);
  ATL_CHECK_EQ(out.percent, 80);
}

ATL_CASE(event_queue, outbound_progress_mergedByReqId_andDistinctFromInboundKeys) {
  EventQueue queue;
  queue.PushProgress(MakeProgress("s1", 10));
  TransportEvent first;
  first.kind = EventKind::kOutboundProgress;
  first.reqId = 7;
  first.percent = 20;
  first.bytesWritten = 200;
  first.size = 1000;
  TransportEvent second = first;
  second.percent = 60;
  second.bytesWritten = 600;
  TransportEvent other = first;
  other.reqId = 8;
  queue.PushProgress(std::move(first));
  queue.PushProgress(std::move(second));
  queue.PushProgress(std::move(other));
  // 同 reqId 合并一拍（最新快照），异 reqId 各留，入站键互不相干
  ATL_CHECK_EQ(queue.ProgressCount(), size_t(3));
  ATL_CHECK_EQ(queue.TotalSize(), size_t(3));
  TransportEvent out;
  ATL_CHECK(queue.Pop(out));
  ATL_CHECK(out.kind == EventKind::kUploadProgress);
  ATL_CHECK(queue.Pop(out));
  ATL_CHECK(out.kind == EventKind::kOutboundProgress);
  ATL_CHECK_EQ(out.reqId, uint64_t(7));
  ATL_CHECK_EQ(out.percent, 60);
  ATL_CHECK_EQ(out.bytesWritten, uint64_t(600));
  ATL_CHECK_EQ(out.size, uint64_t(1000));
  ATL_CHECK(queue.Pop(out));
  ATL_CHECK(out.kind == EventKind::kOutboundProgress);
  ATL_CHECK_EQ(out.reqId, uint64_t(8));
  ATL_CHECK_EQ(out.percent, 20);
  ATL_CHECK(!queue.Pop(out));
  ATL_CHECK_EQ(queue.ProgressCount(), size_t(0));
}

ATL_CASE(event_queue, progress_distinctKeysKept) {
  EventQueue queue;
  queue.PushProgress(MakeProgress("s1", 10));
  queue.PushProgress(MakeProgress("s2", 20));
  ATL_CHECK_EQ(queue.ProgressCount(), size_t(2));
  TransportEvent out;
  queue.Pop(out);
  queue.Pop(out);
  ATL_CHECK_EQ(queue.ProgressCount(), size_t(0));
}

ATL_CASE(event_queue, progress_fullEvictsOldest) {
  EventQueue queue;
  for (size_t i = 0; i < airlanetrans::kEventQueueProgressLimit; i += 1) {
    queue.PushProgress(MakeProgress("s" + std::to_string(i), 1));
  }
  ATL_CHECK_EQ(queue.ProgressCount(), airlanetrans::kEventQueueProgressLimit);
  // 满档新键：最旧条目淘汰（丢旧），总量不超限
  queue.PushProgress(MakeProgress("fresh", 99));
  ATL_CHECK_EQ(queue.ProgressCount(), airlanetrans::kEventQueueProgressLimit);
  // 首条已淘汰：s0 不在队（队头为 s1）
  TransportEvent out;
  queue.Pop(out);
  ATL_CHECK_STREQ(out.sessionId, "s1");
}

ATL_CASE(event_queue, progress_mergeDoesNotGrowQueue) {
  EventQueue queue;
  for (int round = 0; round < 10; round += 1) {
    queue.PushProgress(MakeProgress("s1", round));
    queue.PushProgress(MakeProgress("s2", round));
  }
  ATL_CHECK_EQ(queue.TotalSize(), size_t(2));
}

// ── 日志容量 ───────────────────────────────────────────────────

ATL_CASE(event_queue, log_fullDropsNew) {
  EventQueue queue;
  for (size_t i = 0; i < airlanetrans::kEventQueueLogLimit; i += 1) {
    queue.PushLog(MakeLog("line-" + std::to_string(i)));
  }
  ATL_CHECK_EQ(queue.LogCount(), airlanetrans::kEventQueueLogLimit);
  // 满档丢新：第 65 条不入队
  queue.PushLog(MakeLog("dropped"));
  ATL_CHECK_EQ(queue.LogCount(), airlanetrans::kEventQueueLogLimit);
  TransportEvent out;
  size_t popped = 0;
  while (queue.Pop(out)) {
    popped += 1;
  }
  ATL_CHECK_EQ(popped, size_t(64));
}

ATL_CASE(event_queue, log_countsRestoreAfterConsume) {
  EventQueue queue;
  for (size_t i = 0; i < airlanetrans::kEventQueueLogLimit; i += 1) {
    queue.PushLog(MakeLog("l"));
  }
  queue.PushLog(MakeLog("dropped"));
  TransportEvent out;
  queue.Pop(out);
  // 腾出槽位后新日志可入
  queue.PushLog(MakeLog("accepted"));
  ATL_CHECK_EQ(queue.LogCount(), airlanetrans::kEventQueueLogLimit);
}

// ── 队列容量纪律不互相污染 ──────────────────────────────────────

ATL_CASE(event_queue, requestBackpressure_unaffectedByOtherClasses) {
  EventQueue queue;
  for (size_t i = 0; i < airlanetrans::kEventQueueRequestLimit; i += 1) {
    queue.PushRequest(MakeRequest(i));
  }
  ATL_CHECK(queue.RequestBackpressure());
  // 必达/进度/日志投放不影响 request 计数与背压
  queue.PushMustDeliver([] {
    TransportEvent event;
    event.kind = EventKind::kOutboundOutcome;
    return event;
  }());
  queue.PushProgress(MakeProgress("s", 1));
  queue.PushLog(MakeLog("l"));
  ATL_CHECK_EQ(queue.RequestCount(), airlanetrans::kEventQueueRequestLimit);
  ATL_CHECK(queue.RequestBackpressure());
}
