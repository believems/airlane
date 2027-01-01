#include <cerrno>
#include <string>
#include <utility>
#include <vector>

#include "../trans_core/limits.h"
#include "../trans_net/listener.h"
#include "net_mocks.h"
#include "test_harness.h"

namespace {

using airlanetrans::Acceptor;
using airlanetrans::EventKind;
using airlanetrans::TransportEvent;
using atl_net::CountKind;
using atl_net::DrainEvents;
using atl_net::FakeNetSyscall;

// ── 三分类纯函数 ────────────────────────────────────────────────

ATL_CASE(listener, classify_transient_family) {
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(EINTR), 0);
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(EAGAIN), 0);
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(EWOULDBLOCK), 0);
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(ECONNABORTED), 0);
}

ATL_CASE(listener, classify_resource_family) {
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(EMFILE), 1);
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(ENFILE), 1);
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(ENOBUFS), 1);
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(ENOMEM), 1);
}

ATL_CASE(listener, classify_fatal_family) {
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(EBADF), 2);
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(EINVAL), 2);
  ATL_CHECK_EQ(Acceptor::ClassifyAcceptError(EPERM), 2);
}

// ── 资源退避计算（纯函数）──────────────────────────────────────

ATL_CASE(listener, backoff_initial) {
  ATL_CHECK_EQ(Acceptor::ResourceBackoffMs(0), airlanetrans::kAcceptResourceBackoffInitialMs);
  ATL_CHECK_EQ(Acceptor::ResourceBackoffMs(-3), airlanetrans::kAcceptResourceBackoffInitialMs);
}

ATL_CASE(listener, backoff_doubles) {
  ATL_CHECK_EQ(Acceptor::ResourceBackoffMs(1), 100);
  ATL_CHECK_EQ(Acceptor::ResourceBackoffMs(2), 200);
  ATL_CHECK_EQ(Acceptor::ResourceBackoffMs(3), 400);
}

ATL_CASE(listener, backoff_caps_at_max) {
  ATL_CHECK_EQ(Acceptor::ResourceBackoffMs(8), airlanetrans::kAcceptResourceBackoffMaxMs);
  ATL_CHECK_EQ(Acceptor::ResourceBackoffMs(100), airlanetrans::kAcceptResourceBackoffMaxMs);
}

// ── Step 单步驱动（脚本化 Accept）──────────────────────────────

ATL_CASE(listener, step_accept_dispatches_new_connection) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  int calls = 0;
  int gotFd = -1;
  std::string gotIp;
  Acceptor acceptor(10, sys, queue, [&](int fd, const std::string& ip) {
    calls += 1;
    gotFd = fd;
    gotIp = ip;
  });
  sys.acceptQueue.push_back({7, "192.168.1.42"});
  ATL_CHECK(acceptor.Step());
  ATL_CHECK_EQ(calls, 1);
  ATL_CHECK_EQ(gotFd, 7);
  ATL_CHECK_STREQ(gotIp, "192.168.1.42");
  ATL_CHECK_EQ(sys.acceptCalls, 1);
}

ATL_CASE(listener, step_without_callback_closes_connection) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, nullptr);
  sys.acceptQueue.push_back({9, "10.0.0.2"});
  ATL_CHECK(acceptor.Step());
  ATL_CHECK_EQ(sys.CloseCount(9), 1);
}

ATL_CASE(listener, step_transient_error_retries_without_event) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  sys.acceptQueue.push_back({-ECONNABORTED, std::string()});
  ATL_CHECK(acceptor.Step());
  sys.acceptQueue.push_back({-EINTR, std::string()});
  ATL_CHECK(acceptor.Step());
  const auto events = DrainEvents(queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kServerFatal), 0);
}

ATL_CASE(listener, step_resource_error_sets_backoff_window) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  int calls = 0;
  Acceptor acceptor(10, sys, queue, [&](int, const std::string&) { calls += 1; });
  sys.acceptQueue.push_back({-EMFILE, std::string()});
  ATL_CHECK(acceptor.Step());
  // 退避窗内（NowMs 未过窗）：不再触 Accept
  sys.acceptQueue.push_back({5, "10.0.0.3"});
  ATL_CHECK(acceptor.Step());
  ATL_CHECK_EQ(sys.acceptCalls, 1);
  ATL_CHECK_EQ(calls, 0);
}

ATL_CASE(listener, step_recovers_after_backoff_window) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  int calls = 0;
  Acceptor acceptor(10, sys, queue, [&](int, const std::string&) { calls += 1; });
  sys.acceptQueue.push_back({-EMFILE, std::string()});
  ATL_CHECK(acceptor.Step());
  sys.nowMs += airlanetrans::kAcceptResourceBackoffMaxMs + 1;
  sys.acceptQueue.push_back({6, "10.0.0.4"});
  ATL_CHECK(acceptor.Step());
  ATL_CHECK_EQ(sys.acceptCalls, 2);
  ATL_CHECK_EQ(calls, 1);
}

ATL_CASE(listener, step_resource_success_resets_backoff) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  sys.acceptQueue.push_back({-EMFILE, std::string()});
  ATL_CHECK(acceptor.Step());
  sys.nowMs += airlanetrans::kAcceptResourceBackoffMaxMs + 1;
  sys.acceptQueue.push_back({6, "10.0.0.4"});
  ATL_CHECK(acceptor.Step());
  // 成功后连发资源错：退避应从 100ms 重新起算（连续计数已复位）
  sys.acceptQueue.push_back({-ENFILE, std::string()});
  ATL_CHECK(acceptor.Step());
  sys.nowMs += airlanetrans::kAcceptResourceBackoffInitialMs;
  sys.acceptQueue.push_back({7, "10.0.0.5"});
  ATL_CHECK(acceptor.Step());
  ATL_CHECK_EQ(sys.acceptCalls, 4);
}

ATL_CASE(listener, step_fatal_error_stops_and_emits_server_fatal) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  sys.acceptQueue.push_back({-EBADF, std::string()});
  ATL_CHECK(!acceptor.Step());
  const auto events = DrainEvents(queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kServerFatal), 1);
}

ATL_CASE(listener, step_stop_wins_over_backpressure) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  // request 背压置满后停止：停止先于背压判定（Step 首查停止位）
  for (size_t i = 0; i < airlanetrans::kEventQueueRequestLimit; i += 1) {
    TransportEvent event;
    event.kind = EventKind::kRequest;
    queue.PushRequest(std::move(event));
  }
  acceptor.Stop();
  sys.acceptQueue.push_back({5, "10.0.0.9"});
  ATL_CHECK(!acceptor.Step());
  ATL_CHECK_EQ(sys.acceptCalls, 0);
}

ATL_CASE(listener, step_stopped_returns_false_immediately) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  acceptor.Stop();
  sys.acceptQueue.push_back({8, "10.0.0.6"});
  ATL_CHECK(!acceptor.Step());
  // 停止优先：未触 Accept 未分发
  ATL_CHECK_EQ(sys.acceptCalls, 0);
}

ATL_CASE(listener, step_stopped_accept_wake_is_not_fatal) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  // 停止期唤醒形态：Stop 后监听 fd 已关，Accept 返回 -EBADF
  acceptor.Stop();
  sys.acceptQueue.push_back({-EBADF, std::string()});
  ATL_CHECK(!acceptor.Step());
  const auto events = DrainEvents(queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kServerFatal), 0);
}

ATL_CASE(listener, step_repeated_after_stop_stays_silent) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  acceptor.Stop();
  for (int i = 0; i < 3; i += 1) {
    sys.acceptQueue.push_back({-EBADF, std::string()});
    ATL_CHECK(!acceptor.Step());
  }
  const auto events = DrainEvents(queue);
  ATL_CHECK_EQ(events.size(), static_cast<size_t>(0));
}

// ── request 背压联动 ────────────────────────────────────────────

ATL_CASE(listener, step_backpressure_pauses_accept) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  int calls = 0;
  Acceptor acceptor(10, sys, queue, [&](int, const std::string&) { calls += 1; });
  // request 事件投满（256）触发背压
  for (size_t i = 0; i < airlanetrans::kEventQueueRequestLimit; i += 1) {
    TransportEvent event;
    event.kind = EventKind::kRequest;
    queue.PushRequest(std::move(event));
  }
  ATL_CHECK(queue.RequestBackpressure());
  sys.acceptQueue.push_back({5, "10.0.0.7"});
  ATL_CHECK(acceptor.Step());
  ATL_CHECK_EQ(sys.acceptCalls, 0);
  ATL_CHECK_EQ(calls, 0);
}

ATL_CASE(listener, step_accept_resumes_after_queue_drain) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  int calls = 0;
  Acceptor acceptor(10, sys, queue, [&](int, const std::string&) { calls += 1; });
  for (size_t i = 0; i < airlanetrans::kEventQueueRequestLimit; i += 1) {
    TransportEvent event;
    event.kind = EventKind::kRequest;
    queue.PushRequest(std::move(event));
  }
  DrainEvents(queue);
  ATL_CHECK(!queue.RequestBackpressure());
  sys.acceptQueue.push_back({5, "10.0.0.8"});
  ATL_CHECK(acceptor.Step());
  ATL_CHECK_EQ(sys.acceptCalls, 1);
  ATL_CHECK_EQ(calls, 1);
}

} // namespace
