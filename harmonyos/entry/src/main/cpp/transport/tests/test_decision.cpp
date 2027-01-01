#include <chrono>
#include <string>
#include <thread>
#include <vector>

#include "../trans_core/limits.h"
#include "../trans_net/session.h"
#include "net_mocks.h"
#include "test_harness.h"

namespace {

using airlanetrans::EventKind;
using airlanetrans::InboundSession;
using airlanetrans::TransportEvent;
using atl_net::CountKind;
using atl_net::DrainEvents;
using atl_net::FakeNetSyscall;
using atl_net::FindEvent;
using atl_net::TlsScript;

// 60s 决策定时器 C++ 单源（prepare-upload 等待面承载）：到点未回传＝403＋
// decisionTimeout 事件（sessionId 空串、reqId 供 ArkTS 待决表回查）。

struct DecisionEnv {
  FakeNetSyscall sys;
  TlsScript tls;
  airlanetrans::EventQueue queue;
  airlanetrans::SessionTable table;
  atl_net::MemoryFileIO io;

  InboundSession::Deps Deps() {
    InboundSession::Deps deps;
    deps.sys = &sys;
    deps.tlsFactory = atl_net::TlsFactoryFor(tls);
    deps.queue = &queue;
    deps.fileIo = &io;
    deps.digestFactory = [] {
      return std::unique_ptr<airlanetrans::Sha256Digest>(new atl_net::FnvDigest());
    };
    deps.table = &table;
    deps.controlTempDir = [] { return std::string(); };
    return deps;
  }
};

const char* kPrepareRequest =
    "POST /api/localsend/v2/prepare-upload?sessionId=s9 HTTP/1.1\r\nHost: p\r\n"
    "Content-Length: 22\r\n\r\n{\"files\":[{\"id\":\"f\"}]}";

ATL_CASE(decision, timeout_writes_403_and_emits_event) {
  DecisionEnv env;
  env.tls.QueueData(kPrepareRequest);
  env.tls.QueueTimeout();
  env.tls.QueueTimeout();
  InboundSession session(5, "10.0.0.3", 11, env.Deps());
  // 时钟自进 10s/打点：等待面在 60s 决策界收口
  env.sys.autoStepMs = 10000;
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 403 Forbidden") != std::string::npos);
  const auto events = DrainEvents(env.queue);
  const TransportEvent* request = FindEvent(events, EventKind::kRequest);
  ATL_CHECK(request != nullptr);
  const TransportEvent* timeout = FindEvent(events, EventKind::kDecisionTimeout);
  ATL_CHECK(timeout != nullptr);
  if (timeout != nullptr) {
    ATL_CHECK_EQ(timeout->reqId, static_cast<uint64_t>(11));
    // sessionId 空串：回查归 ArkTS 待决请求表（reqId 键）
    ATL_CHECK_STREQ(timeout->sessionId, "");
  }
}

ATL_CASE(decision, response_before_deadline_writes_without_timeout_event) {
  DecisionEnv env;
  env.tls.QueueData(kPrepareRequest);
  InboundSession session(5, "10.0.0.3", 11, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.SetPendingResponse(11, 200, "application/json", "{\"files\":{}}");
  runner.join();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 200 OK") != std::string::npos);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kDecisionTimeout), 0);
  ATL_CHECK(FindEvent(events, EventKind::kRequest) != nullptr);
}

ATL_CASE(decision, late_response_after_timeout_is_dropped) {
  DecisionEnv env;
  env.tls.QueueData(kPrepareRequest);
  env.tls.QueueTimeout();
  env.tls.QueueTimeout();
  InboundSession session(5, "10.0.0.3", 11, env.Deps());
  env.sys.autoStepMs = 10000;
  session.Run();
  const std::string written = env.tls.written;
  const auto before = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(before, EventKind::kDecisionTimeout), 1);
  // 迟到回传：finished 态拒写（静默容错）
  session.SetPendingResponse(11, 200, "application/json", "{}");
  ATL_CHECK_STREQ(env.tls.written, written);
  const auto after = DrainEvents(env.queue);
  ATL_CHECK_EQ(after.size(), static_cast<size_t>(0));
}

ATL_CASE(decision, stale_reqid_response_dropped_and_timeout_still_fires) {
  // 陈旧 reqId 回传（非本请求）：丢弃不写回，等待继续——60s 决策界照常收口
  DecisionEnv env;
  env.tls.QueueData(kPrepareRequest);
  env.tls.QueueTimeout();
  env.tls.QueueTimeout();
  InboundSession session(5, "10.0.0.3", 11, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.SetPendingResponse(999, 200, "application/json", "{\"stale\":true}");
  env.sys.autoStepMs = 10000;
  runner.join();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 403 Forbidden") != std::string::npos);
  ATL_CHECK_EQ(env.tls.written.find("{\"stale\":true}"), std::string::npos);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kDecisionTimeout), 1);
}

ATL_CASE(decision, non_decision_endpoint_waits_idle_bound_not_60s) {
  DecisionEnv env;
  env.tls.QueueData("POST /api/localsend/v2/register HTTP/1.1\r\nHost: p\r\n"
                    "Content-Length: 2\r\n\r\n{}");
  env.tls.QueueTimeout();
  env.tls.QueueTimeout();
  InboundSession session(5, "10.0.0.3", 11, env.Deps());
  // 时钟推进至 70s（过决策界）：非决策端点不收 403
  env.sys.autoStepMs = 10000;
  session.Run();
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kDecisionTimeout), 0);
  ATL_CHECK_EQ(env.tls.written.find("403"), std::string::npos);
}

ATL_CASE(decision, forced_close_during_wait_exits_without_403) {
  DecisionEnv env;
  env.tls.QueueData(kPrepareRequest);
  InboundSession session(5, "10.0.0.3", 11, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.ForceClose();
  runner.join();
  ATL_CHECK_EQ(env.tls.written.find("403"), std::string::npos);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kDecisionTimeout), 0);
}

ATL_CASE(decision, decision_timeout_fires_once_only) {
  DecisionEnv env;
  env.tls.QueueData(kPrepareRequest);
  env.tls.QueueTimeout();
  env.tls.QueueTimeout();
  InboundSession session(5, "10.0.0.3", 11, env.Deps());
  env.sys.autoStepMs = 10000;
  session.Run();
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kRequest), 1);
  ATL_CHECK_EQ(CountKind(events, EventKind::kDecisionTimeout), 1);
}

} // namespace
