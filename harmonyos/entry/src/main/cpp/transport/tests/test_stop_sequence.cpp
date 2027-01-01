#include <cerrno>
#include <chrono>
#include <string>
#include <thread>
#include <vector>

#include "../trans_core/limits.h"
#include "../trans_net/listener.h"
#include "../trans_net/session.h"
#include "net_mocks.h"
#include "test_harness.h"

namespace {

using airlanetrans::Acceptor;
using airlanetrans::EventKind;
using airlanetrans::InboundSession;
using airlanetrans::TransportEvent;
using atl_net::CountKind;
using atl_net::DrainEvents;
using atl_net::FakeNetSyscall;
using atl_net::FnvDigest;
using atl_net::MemoryFileIO;
using atl_net::TlsScript;

// 停止序列五步的组件级语义（napi_glue 的线程编排归设备面冒烟/真机矩阵）：
// ①停 acceptor（含停止期 Accept 唤醒不判死）②关活跃 fd（阻塞读 unblock、
// 收口恰一次）③线程 join 归编排 ④队列排空可消费至空 ⑤表释放。

struct StopEnv {
  FakeNetSyscall sys;
  TlsScript tls;
  airlanetrans::EventQueue queue;
  MemoryFileIO io;
  airlanetrans::SessionTable table;

  InboundSession::Deps Deps() {
    InboundSession::Deps deps;
    deps.sys = &sys;
    deps.tlsFactory = atl_net::TlsFactoryFor(tls);
    deps.queue = &queue;
    deps.fileIo = &io;
    deps.digestFactory = [] {
      return std::unique_ptr<airlanetrans::Sha256Digest>(new FnvDigest());
    };
    deps.table = &table;
    deps.controlTempDir = [] { return std::string(); };
    return deps;
  }
};

ATL_CASE(stop_sequence, acceptor_stop_silences_subsequent_steps) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  acceptor.Stop();
  for (int i = 0; i < 5; i += 1) {
    sys.acceptQueue.push_back({-EBADF, std::string()});
    ATL_CHECK(!acceptor.Step());
  }
  const auto events = DrainEvents(queue);
  ATL_CHECK_EQ(events.size(), static_cast<size_t>(0));
}

ATL_CASE(stop_sequence, acceptor_wakes_with_ebadf_without_server_fatal) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  // 停止①关监听 fd 后阻塞 accept 以 -EBADF 唤醒——非致命
  acceptor.Stop();
  sys.acceptQueue.push_back({-EBADF, std::string()});
  ATL_CHECK(!acceptor.Step());
  const auto events = DrainEvents(queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kServerFatal), 0);
}

ATL_CASE(stop_sequence, acceptor_ebadf_without_stop_is_fatal) {
  FakeNetSyscall sys;
  airlanetrans::EventQueue queue;
  Acceptor acceptor(10, sys, queue, [](int, const std::string&) {});
  // 对照：未停止时 EBADF＝真致命（判死＋事件）
  sys.acceptQueue.push_back({-EBADF, std::string()});
  ATL_CHECK(!acceptor.Step());
  const auto events = DrainEvents(queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kServerFatal), 1);
}

ATL_CASE(stop_sequence, force_close_unblocks_blocked_session) {
  StopEnv env;
  airlanetrans::RegisteredFile file;
  file.fileId = "f1";
  file.fileName = "x.bin";
  file.size = 10;
  file.token = "tok";
  env.table.Register("s1", {file}, "/staging", env.sys.nowMs);
  env.io.dirs.insert("/staging");
  env.tls.QueueData("POST /api/localsend/v2/upload?sessionId=s1&fileId=f1&token=tok "
                    "HTTP/1.1\r\nHost: p\r\nContent-Length: 10\r\n\r\npart");
  env.tls.QueueBlock(); // 停摆容忍循环中的无限阻塞读（upload 在途）
  InboundSession session(6, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.ForceClose();
  runner.join();
  // ②关活跃 fd：收口恰一次（ShutdownBoth+Close 单次）
  ATL_CHECK_EQ(env.sys.CloseCount(6), 1);
  size_t shutdownCount = 0;
  for (int fd : env.sys.shutdowns) {
    if (fd == 6) {
      shutdownCount += 1;
    }
  }
  ATL_CHECK_EQ(shutdownCount, static_cast<size_t>(1));
}

ATL_CASE(stop_sequence, force_close_idempotent_closes_once) {
  StopEnv env;
  airlanetrans::RegisteredFile file;
  file.fileId = "f1";
  file.fileName = "x.bin";
  file.size = 10;
  file.token = "tok";
  env.table.Register("s1", {file}, "/staging", env.sys.nowMs);
  env.io.dirs.insert("/staging");
  env.tls.QueueData("POST /api/localsend/v2/upload?sessionId=s1&fileId=f1&token=tok "
                    "HTTP/1.1\r\nHost: p\r\nContent-Length: 10\r\n\r\npart");
  env.tls.QueueBlock();
  InboundSession session(6, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.ForceClose();
  session.ForceClose();
  runner.join();
  ATL_CHECK_EQ(env.sys.CloseCount(6), 1);
}

ATL_CASE(stop_sequence, force_close_during_decision_wait_suppresses_403) {
  StopEnv env;
  env.tls.QueueData("POST /api/localsend/v2/prepare-upload HTTP/1.1\r\nHost: p\r\n"
                    "Content-Length: 0\r\n\r\n");
  InboundSession session(6, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.ForceClose();
  runner.join();
  // 停止期不产生 403 决策超时与 decisionTimeout 事件
  ATL_CHECK_EQ(env.tls.written.find("403"), std::string::npos);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kDecisionTimeout), 0);
}

ATL_CASE(stop_sequence, force_close_during_upload_aborts_part_and_stays_silent) {
  StopEnv env;
  airlanetrans::RegisteredFile file;
  file.fileId = "f1";
  file.fileName = "x.bin";
  file.sha256 = "";
  file.size = 10;
  file.token = "tok";
  env.table.Register("s1", {file}, "/staging", env.sys.nowMs);
  env.io.dirs.insert("/staging");
  env.tls.QueueData("POST /api/localsend/v2/upload?sessionId=s1&fileId=f1&token=tok "
                    "HTTP/1.1\r\nHost: p\r\nContent-Length: 10\r\n\r\npart");
  env.tls.QueueBlock();
  InboundSession session(6, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.ForceClose();
  runner.join();
  // .part 残件清理（Abort 清残件尽力而为）
  int partLeft = 0;
  for (const auto& entry : env.io.files) {
    if (entry.first.find(".part") != std::string::npos) {
      partLeft += 1;
    }
  }
  ATL_CHECK_EQ(partLeft, 0);
  // 停止期零终态事件（人为停止不冒 connection_lost）
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kUploadSettled), 0);
}

ATL_CASE(stop_sequence, queue_drains_to_empty) {
  airlanetrans::EventQueue queue;
  for (int i = 0; i < 5; i += 1) {
    TransportEvent event;
    event.kind = EventKind::kLog;
    event.line = "x";
    queue.PushLog(std::move(event));
  }
  TransportEvent terminal;
  terminal.kind = EventKind::kServerFatal;
  terminal.errorText = "probe";
  queue.PushMustDeliver(std::move(terminal));
  const auto events = DrainEvents(queue);
  ATL_CHECK_EQ(events.size(), static_cast<size_t>(6));
  ATL_CHECK_EQ(queue.TotalSize(), static_cast<size_t>(0));
}

ATL_CASE(stop_sequence, table_clear_releases_all_sessions) {
  airlanetrans::SessionTable table;
  airlanetrans::RegisteredFile file;
  file.fileId = "f1";
  table.Register("s1", {file}, "/st", 100);
  table.Register("s2", {file}, "/st", 100);
  table.Clear();
  ATL_CHECK(!table.Has("s1"));
  ATL_CHECK(!table.Has("s2"));
  ATL_CHECK_EQ(table.Size(), static_cast<size_t>(0));
}

ATL_CASE(stop_sequence, finish_closes_fd_exactly_once) {
  StopEnv env;
  env.tls.QueueData("GET /api/localsend/v2/info HTTP/1.1\r\nHost: p\r\nContent-Length: 0\r\n\r\n");
  InboundSession session(6, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.SetPendingResponse(1, 200, "text/plain", "ok");
  runner.join();
  // Run 返回后的 ForceClose（迟到）不得二次关
  session.ForceClose();
  ATL_CHECK_EQ(env.sys.CloseCount(6), 1);
}

ATL_CASE(stop_sequence, force_close_leaves_fd_to_session_thread_and_never_writes_after_close) {
  // 强制关闭只唤醒阻塞读：socket 仍由会话线程持有（此刻未关闭、会话线程仍在 TLS 读写中），
  // 由会话线程的 Finish 收口恰一次；fd 号随后被复用也不再有任何写入
  StopEnv env;
  airlanetrans::RegisteredFile file;
  file.fileId = "f1";
  file.fileName = "x.bin";
  file.size = 10;
  file.token = "tok";
  env.table.Register("s1", {file}, "/staging", env.sys.nowMs);
  env.io.dirs.insert("/staging");
  env.tls.QueueData("POST /api/localsend/v2/upload?sessionId=s1&fileId=f1&token=tok "
                    "HTTP/1.1\r\nHost: p\r\nContent-Length: 10\r\n\r\npart");
  env.tls.QueueBlock();
  env.tls.rawWrite = [&env](int fd, const uint8_t* data, size_t len) {
    return env.sys.Write(fd, data, len);
  };
  env.sys.MarkOpen(6);
  {
    InboundSession session(6, "10.0.0.9", 1, env.Deps());
    std::thread runner([&session] { session.Run(); });
    std::this_thread::sleep_for(std::chrono::milliseconds(100));
    session.ForceClose();
    ATL_CHECK_EQ(env.sys.CloseCount(6), 0);
    runner.join();
    ATL_CHECK_EQ(env.sys.CloseCount(6), 1);
    env.sys.OpenReallocated(6);
  } // 析构再次收口：空操作
  ATL_CHECK_EQ(env.sys.staleWrites, 0);
  ATL_CHECK_EQ(env.sys.writesOnClosedFd, 0);
  ATL_CHECK_EQ(env.sys.CloseCount(6), 1);
}

} // namespace
