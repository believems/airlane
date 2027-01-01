#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <memory>
#include <stdexcept>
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
using airlanetrans::RegisteredFile;
using airlanetrans::SessionTable;
using airlanetrans::TransportEvent;
using airlanetrans::UploadNotice;
using airlanetrans::UploadNoticeOf;
using airlanetrans::UploadStreamResult;
using atl_net::CountKind;
using atl_net::DrainEvents;
using atl_net::FakeNetSyscall;
using atl_net::FindEvent;
using atl_net::FnvDigest;
using atl_net::FnvHex;
using atl_net::MemoryFileIO;
using atl_net::TlsScript;

// ── 会话测试环境（假件组装）────────────────────────────────────

struct SessionEnv {
  FakeNetSyscall sys;
  TlsScript tls;
  airlanetrans::EventQueue queue;
  MemoryFileIO io;
  SessionTable table;
  std::string tempDir;

  SessionEnv() { io.dirs.insert("/staging"); }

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
    deps.controlTempDir = [this] { return tempDir; };
    return deps;
  }

  void RegisterUpload(const std::string& sessionId, const std::string& fileId,
                      const std::string& fileName, const std::string& sha256, uint64_t size,
                      const std::string& token) {
    RegisteredFile file;
    file.fileId = fileId;
    file.fileName = fileName;
    file.sha256 = sha256;
    file.size = size;
    file.token = token;
    table.Register(sessionId, {file}, "/staging", sys.nowMs);
  }
};

std::string RequestText(const std::string& method, const std::string& path,
                        const std::string& body) {
  return method + " " + path + " HTTP/1.1\r\nHost: peer\r\nContent-Length: " +
         std::to_string(body.size()) + "\r\n\r\n" + body;
}

std::string UploadPath(const std::string& sessionId, const std::string& fileId,
                       const std::string& token) {
  return "/api/localsend/v2/upload?sessionId=" + sessionId + "&fileId=" + fileId +
         "&token=" + token;
}

// ── SessionTable ────────────────────────────────────────────────

ATL_CASE(session, table_register_find_by_token) {
  SessionTable table;
  RegisteredFile file;
  file.fileId = "f1";
  file.fileName = "a.txt";
  file.sha256 = "abc";
  file.size = 5;
  file.token = "tok";
  table.Register("s1", {file}, "/st", 100);
  ATL_CHECK(table.Has("s1"));
  RegisteredFile out;
  ATL_CHECK(table.FindFileByToken("s1", "f1", "tok", out));
  ATL_CHECK_STREQ(out.fileName, "a.txt");
  ATL_CHECK_EQ(out.size, static_cast<uint64_t>(5));
}

ATL_CASE(session, table_find_by_token_rejects_wrong_token) {
  SessionTable table;
  RegisteredFile file;
  file.fileId = "f1";
  file.token = "tok";
  table.Register("s1", {file}, "/st", 100);
  RegisteredFile out;
  ATL_CHECK(!table.FindFileByToken("s1", "f1", "wrong", out));
  ATL_CHECK(!table.FindFileByToken("absent", "f1", "tok", out));
}

ATL_CASE(session, table_find_file_meta_and_staging_dir) {
  SessionTable table;
  RegisteredFile file;
  file.fileId = "f1";
  file.token = "tok";
  table.Register("s1", {file}, "/st", 100);
  RegisteredFile out;
  ATL_CHECK(table.FindFileMeta("s1", "f1", out));
  ATL_CHECK_STREQ(table.StagingDirOf("s1"), "/st");
  ATL_CHECK_STREQ(table.StagingDirOf("absent"), "");
}

ATL_CASE(session, table_touch_collect_idle) {
  SessionTable table;
  RegisteredFile file;
  file.fileId = "f1";
  table.Register("s1", {file}, "/st", 1000);
  table.Register("s2", {file}, "/st", 1000);
  table.Touch("s1", 1000 + 299999);
  const auto expired = table.CollectIdle(1000 + 300000, 300000);
  ATL_CHECK_EQ(expired.size(), static_cast<size_t>(1));
  ATL_CHECK_STREQ(expired[0], "s2");
  ATL_CHECK(!table.Has("s2"));
  ATL_CHECK(table.Has("s1"));
}

ATL_CASE(session, table_remove_clear_idempotent) {
  SessionTable table;
  RegisteredFile file;
  file.fileId = "f1";
  table.Register("s1", {file}, "/st", 1000);
  table.Remove("s1");
  table.Remove("s1");
  ATL_CHECK(!table.Has("s1"));
  table.Register("s2", {file}, "/st", 1000);
  table.Clear();
  ATL_CHECK(!table.Has("s2"));
  ATL_CHECK_EQ(table.Size(), static_cast<size_t>(0));
}

// ── 终态通知映射 ────────────────────────────────────────────────

ATL_CASE(session, notice_completed_matched_204) {
  UploadStreamResult result;
  result.outcome = UploadStreamResult::Outcome::kCompleted;
  result.hasStaging = true;
  result.staging.sha256Matched = true;
  const UploadNotice notice = UploadNoticeOf(result);
  ATL_CHECK_EQ(notice.statusCode, 204);
  ATL_CHECK_STREQ(notice.reason, "");
}

ATL_CASE(session, notice_completed_mismatch_422) {
  UploadStreamResult result;
  result.outcome = UploadStreamResult::Outcome::kCompleted;
  result.hasStaging = true;
  result.staging.sha256Matched = false;
  const UploadNotice notice = UploadNoticeOf(result);
  ATL_CHECK_EQ(notice.statusCode, 422);
  ATL_CHECK_STREQ(notice.reason, "sha256_mismatch");
}

ATL_CASE(session, notice_oversize_400) {
  UploadStreamResult result;
  result.outcome = UploadStreamResult::Outcome::kOversize;
  const UploadNotice notice = UploadNoticeOf(result);
  ATL_CHECK_EQ(notice.statusCode, 400);
  ATL_CHECK_STREQ(notice.reason, "upload_oversize");
}

ATL_CASE(session, notice_error_500_carries_text) {
  UploadStreamResult result;
  result.outcome = UploadStreamResult::Outcome::kError;
  result.errorText = "disk full";
  const UploadNotice notice = UploadNoticeOf(result);
  ATL_CHECK_EQ(notice.statusCode, 500);
  ATL_CHECK_STREQ(notice.reason, "disk full");
}

// ── HTTP 响应构造 ────────────────────────────────────────────────

ATL_CASE(session, response_string_shape) {
  const std::string response = airlanetrans::BuildHttpResponseString(204, "text/plain", "");
  ATL_CHECK_STREQ(response,
                  "HTTP/1.1 204 No Content\r\n"
                  "Content-Type: text/plain\r\n"
                  "Content-Length: 0\r\n"
                  "Connection: close\r\n\r\n");
}

ATL_CASE(session, response_string_body_length) {
  const std::string response =
      airlanetrans::BuildHttpResponseString(200, "application/json", "{\"ok\":true}");
  ATL_CHECK(response.find("Content-Length: 11\r\n") != std::string::npos);
  ATL_CHECK(response.find("HTTP/1.1 200 OK\r\n") == 0);
  ATL_CHECK(response.substr(response.size() - 11) == "{\"ok\":true}");
}

// ── 会话生命周期 ────────────────────────────────────────────────

ATL_CASE(session, handshake_failure_closes_with_library_error_log) {
  // 入站握手失败：关连接＋仅一条日志事件（来源地址＋库错误文本），不进协议事件流
  SessionEnv env;
  env.tls.serverHandshakeResult = -EIO;
  env.tls.handshakeErrorText = "ssl syscall (errno 104)";
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(events.size(), static_cast<size_t>(1));
  if (events.size() == 1) {
    ATL_CHECK_EQ(events[0].kind, EventKind::kLog);
    ATL_CHECK_EQ(events[0].line, std::string("入站 TLS 握手失败 10.0.0.9：ssl syscall (errno 104)"));
  }
}

ATL_CASE(session, handshake_failure_without_library_text_logs_address_only) {
  SessionEnv env;
  env.tls.serverHandshakeResult = -EIO;
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(events.size(), static_cast<size_t>(1));
  if (events.size() == 1) {
    ATL_CHECK_EQ(events[0].kind, EventKind::kLog);
    ATL_CHECK_EQ(events[0].line, std::string("入站 TLS 握手失败 10.0.0.9"));
  }
}

ATL_CASE(session, over_connection_limit_writes_429) {
  SessionEnv env;
  auto deps = env.Deps();
  deps.overConnectionLimit = true;
  InboundSession session(4, "10.0.0.9", 1, std::move(deps));
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 429 Too Many Requests") != std::string::npos);
  ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(events.size(), static_cast<size_t>(0));
}

ATL_CASE(session, control_request_event_and_response_roundtrip) {
  SessionEnv env;
  env.tls.QueueData(RequestText("GET", "/api/localsend/v2/info", ""));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.SetPendingResponse(1, 200, "application/json", "{\"alias\":\"alpha\"}");
  runner.join();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* request = FindEvent(events, EventKind::kRequest);
  ATL_CHECK(request != nullptr);
  if (request != nullptr) {
    ATL_CHECK_STREQ(request->method, "GET");
    ATL_CHECK_STREQ(request->path, "/api/localsend/v2/info");
    ATL_CHECK_STREQ(request->bodyText, "");
    ATL_CHECK(!request->bodyTruncated);
    ATL_CHECK_STREQ(request->remoteAddress, "10.0.0.9");
    ATL_CHECK_EQ(request->reqId, static_cast<uint64_t>(1));
  }
  ATL_CHECK(env.tls.written.find("HTTP/1.1 200 OK") != std::string::npos);
  ATL_CHECK(env.tls.written.find("{\"alias\":\"alpha\"}") != std::string::npos);
  ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
  ATL_CHECK_EQ(env.sys.keepaliveCalls, 1);
}

ATL_CASE(session, request_event_fields_pin_and_body) {
  SessionEnv env;
  env.tls.QueueData(RequestText("POST", "/api/localsend/v2/prepare-upload?pin=4321",
                                "{\"files\":[]}"));
  InboundSession session(4, "192.168.1.77", 9, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.SetPendingResponse(9, 200, "application/json", "{}");
  runner.join();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* request = FindEvent(events, EventKind::kRequest);
  ATL_CHECK(request != nullptr);
  if (request != nullptr) {
    ATL_CHECK_STREQ(request->submittedPin, "4321");
    ATL_CHECK_STREQ(request->bodyText, "{\"files\":[]}");
    ATL_CHECK_STREQ(request->method, "POST");
    ATL_CHECK_STREQ(request->remoteAddress, "192.168.1.77");
  }
}

ATL_CASE(session, request_body_spill_over_limit) {
  SessionEnv env;
  env.tempDir = "/tmpbox";
  const std::string body(airlanetrans::kRequestBodyTextLimitBytes + 100, 'x');
  env.tls.QueueData(RequestText("POST", "/api/localsend/v2/register", body));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.SetPendingResponse(1, 200, "application/json", "{}");
  runner.join();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* request = FindEvent(events, EventKind::kRequest);
  ATL_CHECK(request != nullptr);
  if (request != nullptr) {
    ATL_CHECK(request->bodyTruncated);
    ATL_CHECK_STREQ(request->bodyText, "");
    ATL_CHECK_STREQ(request->bodyTextFile, "/tmpbox/req-1.body");
  }
  // 响应写回/收口后临时位即删（消费面不读它——staging 目录零堆积）
  ATL_CHECK_EQ(env.io.files.count("/tmpbox/req-1.body"), static_cast<size_t>(0));
  ATL_CHECK_EQ(env.io.unlinkCalls, 1);
}

/** 临时位写失败假件：WriteRaw 一律拒绝（句柄已由 OpenWrite 打开——残件清理断言源）。 */
class WriteRefusedIO : public MemoryFileIO {
public:
  size_t WriteRaw(int, const uint8_t*, size_t) override {
    throw std::runtime_error("staging io write 失败(28): req-1.body");
  }
};

ATL_CASE(session, request_body_spill_write_failure_closes_handle_and_removes_temp) {
  // 超限正文临时位写入失败：句柄关闭、.body 残件删除；事件仍仅携 truncated 标记
  SessionEnv env;
  env.tempDir = "/tmpbox";
  WriteRefusedIO io;
  auto deps = env.Deps();
  deps.fileIo = &io;
  const std::string body(airlanetrans::kRequestBodyTextLimitBytes + 100, 'x');
  env.tls.QueueData(RequestText("POST", "/api/localsend/v2/register", body));
  InboundSession session(4, "10.0.0.9", 1, std::move(deps));
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.SetPendingResponse(1, 400, "text/plain", "");
  runner.join();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* request = FindEvent(events, EventKind::kRequest);
  ATL_CHECK(request != nullptr);
  if (request != nullptr) {
    ATL_CHECK(request->bodyTruncated);
    ATL_CHECK_STREQ(request->bodyTextFile, "");
  }
  ATL_CHECK(io.openHandles.empty());
  ATL_CHECK(io.files.count("/tmpbox/req-1.body") == 0);
}

ATL_CASE(session, request_body_spill_force_close_cleans_temp) {
  // 异常收口路径（无响应写回——强制关）：超限临时位随收口清理
  SessionEnv env;
  env.tempDir = "/tmpbox";
  const std::string body(airlanetrans::kRequestBodyTextLimitBytes + 100, 'x');
  env.tls.QueueData(RequestText("POST", "/api/localsend/v2/register", body));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  ATL_CHECK_EQ(env.io.files.count("/tmpbox/req-1.body"), static_cast<size_t>(1));
  session.ForceClose();
  runner.join();
  ATL_CHECK_EQ(env.io.files.count("/tmpbox/req-1.body"), static_cast<size_t>(0));
}

ATL_CASE(session, request_queue_full_writes_429_and_logs) {
  // request 队列投满丢件：一条日志＋429 收口（不留 300s 空等）
  SessionEnv env;
  for (size_t i = 0; i < airlanetrans::kEventQueueRequestLimit; i += 1) {
    TransportEvent filler;
    filler.reqId = 1000 + i;
    env.queue.PushRequest(std::move(filler));
  }
  env.tls.QueueData(RequestText("GET", "/api/localsend/v2/info", ""));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 429 Too Many Requests") != std::string::npos);
  const auto events = DrainEvents(env.queue);
  // 丢件留一条日志（不带 path——PIN 零日志）；无新增 request 事件
  const TransportEvent* log = FindEvent(events, EventKind::kLog);
  ATL_CHECK(log != nullptr);
  if (log != nullptr) {
    ATL_CHECK(log->line.find("request 队列投满丢弃") != std::string::npos);
    ATL_CHECK(log->line.find("10.0.0.9") != std::string::npos);
  }
  size_t requestCount = 0;
  for (const TransportEvent& event : events) {
    if (event.kind == EventKind::kRequest) {
      requestCount += 1;
    }
  }
  ATL_CHECK_EQ(requestCount, static_cast<size_t>(airlanetrans::kEventQueueRequestLimit));
  ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
}

ATL_CASE(session, late_response_after_finish_is_dropped) {
  SessionEnv env;
  env.tls.QueueData(RequestText("GET", "/api/localsend/v2/info", ""));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  session.SetPendingResponse(1, 200, "text/plain", "ok");
  runner.join();
  const std::string writtenBefore = env.tls.written;
  session.SetPendingResponse(1, 500, "text/plain", "late");
  ATL_CHECK_STREQ(env.tls.written, writtenBefore);
}

// ── upload 路由与落盘 ───────────────────────────────────────────

ATL_CASE(session, upload_single_packet_completes) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 5, "tok");
  env.tls.QueueData(RequestText("POST", UploadPath("s1", "f1", "tok"), "hello"));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kRequest), 0);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "completed");
    ATL_CHECK_EQ(settled->statusCode, 204);
    ATL_CHECK_STREQ(settled->sessionId, "s1");
    ATL_CHECK_STREQ(settled->fileId, "f1");
    ATL_CHECK(settled->sha256Matched);
    ATL_CHECK_STREQ(settled->sha256Hex, FnvHex("hello"));
    ATL_CHECK_STREQ(settled->finalPath, "/staging/hello.txt");
    ATL_CHECK(!settled->renamed);
    ATL_CHECK_EQ(settled->size, static_cast<uint64_t>(5));
  }
  ATL_CHECK(env.tls.written.find("HTTP/1.1 204 No Content") != std::string::npos);
  const auto stored = env.io.files.find("/staging/hello.txt");
  ATL_CHECK(stored != env.io.files.end());
  if (stored != env.io.files.end()) {
    ATL_CHECK_STREQ(stored->second, "hello");
  }
}

ATL_CASE(session, upload_split_packets_completes) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 5, "tok");
  env.tls.QueueData("POST " + UploadPath("s1", "f1", "tok") +
                    " HTTP/1.1\r\nHost: peer\r\nContent-Length: 5\r\n\r\n");
  env.tls.QueueData("hello");
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "completed");
    ATL_CHECK_EQ(settled->statusCode, 204);
  }
  ATL_CHECK(env.tls.written.find("HTTP/1.1 204 No Content") != std::string::npos);
}

ATL_CASE(session, upload_zero_length_content_length_completes) {
  // 零长 body（Content-Length: 0）：无 body 字节可分流——空喂收尾
  // （204＋响应写出，不落 connection_lost 断连终态）
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "empty.txt", FnvHex(""), 0, "tok");
  env.tls.QueueData(RequestText("POST", UploadPath("s1", "f1", "tok"), ""));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "completed");
    ATL_CHECK_EQ(settled->statusCode, 204);
    ATL_CHECK_STREQ(settled->sessionId, "s1");
    ATL_CHECK(settled->sha256Matched);
    ATL_CHECK_EQ(settled->size, static_cast<uint64_t>(0));
  }
  ATL_CHECK(env.tls.written.find("HTTP/1.1 204 No Content") != std::string::npos);
  const auto stored = env.io.files.find("/staging/empty.txt");
  ATL_CHECK(stored != env.io.files.end());
  if (stored != env.io.files.end()) {
    ATL_CHECK_EQ(stored->second.size(), static_cast<size_t>(0));
  }
}

ATL_CASE(session, upload_zero_length_chunked_completes) {
  // 零长 body（chunked 终结块直达，无数据块）：空喂收尾同口径
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "empty.txt", FnvHex(""), 0, "tok");
  env.tls.QueueData("POST " + UploadPath("s1", "f1", "tok") +
                    " HTTP/1.1\r\nHost: peer\r\nTransfer-Encoding: chunked\r\n\r\n");
  env.tls.QueueData("0\r\n\r\n");
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "completed");
    ATL_CHECK_EQ(settled->statusCode, 204);
    ATL_CHECK(settled->sha256Matched);
  }
  ATL_CHECK(env.tls.written.find("HTTP/1.1 204 No Content") != std::string::npos);
  const auto stored = env.io.files.find("/staging/empty.txt");
  ATL_CHECK(stored != env.io.files.end());
  if (stored != env.io.files.end()) {
    ATL_CHECK_EQ(stored->second.size(), static_cast<size_t>(0));
  }
}

ATL_CASE(session, upload_invalid_token_403) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 5, "tok");
  env.tls.QueueData(RequestText("POST", UploadPath("s1", "f1", "wrong"), "hello"));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 403 Forbidden") != std::string::npos);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kUploadSettled), 0);
}

ATL_CASE(session, upload_missing_params_400) {
  SessionEnv env;
  env.tls.QueueData(RequestText("POST", "/api/localsend/v2/upload?fileId=f1&token=tok", "hello"));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 400 Bad Request") != std::string::npos);
}

ATL_CASE(session, upload_filename_guard_400) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "evil/../evil.txt", FnvHex("hello"), 5, "tok");
  env.tls.QueueData(RequestText("POST", UploadPath("s1", "f1", "tok"), "hello"));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 400 Bad Request") != std::string::npos);
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kUploadSettled), 0);
}

ATL_CASE(session, upload_sha_mismatch_422_keeps_file) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", "0000000000000000", 5, "tok");
  env.tls.QueueData(RequestText("POST", UploadPath("s1", "f1", "tok"), "hello"));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "completed");
    ATL_CHECK_EQ(settled->statusCode, 422);
    ATL_CHECK(!settled->sha256Matched);
    ATL_CHECK_STREQ(settled->reason, "sha256_mismatch");
  }
  ATL_CHECK(env.tls.written.find("HTTP/1.1 422 Unprocessable Entity") != std::string::npos);
  // 比对不符不删仅标记
  const auto stored = env.io.files.find("/staging/hello.txt");
  ATL_CHECK(stored != env.io.files.end());
}

ATL_CASE(session, upload_conflict_renames) {
  SessionEnv env;
  env.io.files["/staging/hello.txt"] = "old";
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 5, "tok");
  env.tls.QueueData(RequestText("POST", UploadPath("s1", "f1", "tok"), "hello"));
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK(settled->renamed);
    ATL_CHECK_STREQ(settled->finalPath, "/staging/hello (1).txt");
  }
  ATL_CHECK(env.io.files.count("/staging/hello.txt") > 0);
  ATL_CHECK(env.io.files.count("/staging/hello (1).txt") > 0);
}

ATL_CASE(session, upload_stall_probes_500_upload_stalled) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 10, "tok");
  env.tls.QueueData(
      "POST " + UploadPath("s1", "f1", "tok") +
      " HTTP/1.1\r\nHost: peer\r\nContent-Length: 10\r\n\r\nhello");
  env.tls.QueueTimeout();
  env.tls.QueueTimeout();
  env.tls.QueueTimeout();
  env.tls.QueueTimeout();
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  env.sys.autoStepMs = 4000; // 每次读钟自进 4s：第 4 次超时打点越过 15s 停摆界
  session.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "error");
    ATL_CHECK_EQ(settled->statusCode, 500);
    ATL_CHECK_STREQ(settled->reason, "upload_stalled");
  }
  ATL_CHECK(env.tls.written.find("HTTP/1.1 500 Internal Server Error") != std::string::npos);
}

ATL_CASE(session, upload_peer_closed_mid_body_connection_lost) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 10, "tok");
  env.tls.QueueData(
      "POST " + UploadPath("s1", "f1", "tok") +
      " HTTP/1.1\r\nHost: peer\r\nContent-Length: 10\r\n\r\nhello");
  env.tls.QueueEof();
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "error");
    ATL_CHECK_STREQ(settled->reason, "connection_lost");
  }
  // 断连终态无响应写回
  ATL_CHECK_EQ(env.tls.written.find("HTTP/1.1"), std::string::npos);
}

ATL_CASE(session, upload_peer_closed_after_settle_no_second_event) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 5, "tok");
  env.tls.QueueData(RequestText("POST", UploadPath("s1", "f1", "tok"), "hello"));
  env.tls.QueueEof();
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kUploadSettled), 1);
}

ATL_CASE(session, upload_chunked_body_completes) {
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 5, "tok");
  // TE:chunked：定长取自登记元数据（5 字节）
  env.tls.QueueData("POST " + UploadPath("s1", "f1", "tok") +
                    " HTTP/1.1\r\nHost: peer\r\nTransfer-Encoding: chunked\r\n\r\n");
  env.tls.QueueData("5\r\nhello\r\n");
  env.tls.QueueData("0\r\n\r\n");
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "completed");
    ATL_CHECK_EQ(settled->statusCode, 204);
  }
  const auto stored = env.io.files.find("/staging/hello.txt");
  ATL_CHECK(stored != env.io.files.end());
  if (stored != env.io.files.end()) {
    ATL_CHECK_STREQ(stored->second, "hello");
  }
}

ATL_CASE(session, upload_progress_events_step_gated) {
  SessionEnv env;
  const std::string payload(100, 'z');
  env.RegisterUpload("s1", "f1", "data.bin", FnvHex(payload), payload.size(), "tok");
  env.tls.QueueData(
      "POST " + UploadPath("s1", "f1", "tok") + " HTTP/1.1\r\nHost: peer\r\nContent-Length: 100\r\n\r\n" +
      payload);
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  const auto events = DrainEvents(env.queue);
  // 100 字节单喂：一次 WriteChunk 即达预期（仅终态与收口进度）
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  ATL_CHECK(settled != nullptr && settled->outcome == "completed");
}

// ── 落盘不可用（路由期开流异常）────────────────────────────────

/** 落盘目录不可用假件：mkdir 拒绝（异常文本与设备 io 同口径携 errno）。 */
class DirUnavailableIO : public MemoryFileIO {
public:
  void MakeDir(const std::string& path) override {
    throw std::runtime_error("staging io mkdir 失败(13): " + path);
  }
};

ATL_CASE(session, upload_staging_dir_unavailable_500_and_session_fails_closed) {
  // 落盘目录不可用：开流异常不得逃出会话（设备面会话线程为 detach 线程，逃逸
  // 即进程终止）——对端收 500、在途 upload 以 error 终态收口、留一条含 errno
  // 文本的日志、socket 恰关一次
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 5, "tok");
  env.tls.QueueData(RequestText("POST", UploadPath("s1", "f1", "tok"), "hello"));
  DirUnavailableIO io;
  auto deps = env.Deps();
  deps.fileIo = &io;
  InboundSession session(4, "10.0.0.9", 1, std::move(deps));
  std::string escapedText;
  try {
    session.Run();
  } catch (const std::exception& err) {
    escapedText = err.what();
  }
  ATL_CHECK_STREQ(escapedText, "");
  ATL_CHECK(env.tls.written.find("HTTP/1.1 500 Internal Server Error") != std::string::npos);
  const auto events = DrainEvents(env.queue);
  const TransportEvent* settled = FindEvent(events, EventKind::kUploadSettled);
  ATL_CHECK(settled != nullptr);
  if (settled != nullptr) {
    ATL_CHECK_STREQ(settled->outcome, "error");
    ATL_CHECK_EQ(settled->statusCode, 500);
    ATL_CHECK_STREQ(settled->sessionId, "s1");
  }
  const TransportEvent* log = FindEvent(events, EventKind::kLog);
  ATL_CHECK(log != nullptr);
  if (log != nullptr) {
    ATL_CHECK(log->line.find("10.0.0.9") != std::string::npos);
    ATL_CHECK(log->line.find("mkdir 失败(13)") != std::string::npos);
  }
  ATL_CHECK_EQ(CountKind(events, EventKind::kLog), 1);
  ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
  ATL_CHECK(io.openHandles.empty());
}

// ── 提前返回路径的残件清理（.part 与句柄）───────────────────────

/** 目录内 .part 残件计数。 */
size_t CountPartFiles(const MemoryFileIO& io) {
  size_t count = 0;
  for (const auto& entry : io.files) {
    if (entry.first.size() >= 5 && entry.first.compare(entry.first.size() - 5, 5, ".part") == 0) {
      count += 1;
    }
  }
  return count;
}

/** 海量 body 写盘计数假件：字节计数不驻留（超限回归的 GiB 级流量）。 */
class CountingFileIO : public MemoryFileIO {
public:
  uint64_t writtenBytes = 0;

  size_t WriteRaw(int, const uint8_t*, size_t length) override {
    writtenBytes += length;
    return length;
  }
};

/** 零成本摘要（超限回归不比对摘要）。 */
class NullDigest : public airlanetrans::Sha256Digest {
public:
  void Update(const uint8_t*, size_t) override {}

  std::vector<uint8_t> Digest() override { return std::vector<uint8_t>(32, 0); }
};

/** 定长块续供 TLS 假件：首读出脚本数据，其后切出 chunk 共 chunks 次（零驻留），再 EOF。 */
class ChunkStreamTlsEngine : public atl_net::ScriptedTlsEngine {
public:
  ChunkStreamTlsEngine(atl_net::TlsScript& script, std::string chunk, uint64_t chunks)
      : ScriptedTlsEngine(script), chunk_(std::move(chunk)), remaining_(chunks) {}

  ssize_t TlsRead(uint8_t* buf, size_t len) override {
    if (!scriptDrained_) {
      scriptDrained_ = true;
      return ScriptedTlsEngine::TlsRead(buf, len);
    }
    if (remaining_ == 0) {
      return 0;
    }
    const size_t take = std::min(len, chunk_.size());
    std::memcpy(buf, chunk_.data(), take);
    remaining_ -= 1;
    return static_cast<ssize_t>(take);
  }

private:
  std::string chunk_;
  uint64_t remaining_;
  bool scriptDrained_ = false;
};

/** 时钟步进 TLS 假件：第 n 次读前把假件时钟拨到 clocks[n]（连接级界与停摆界的相对时钟驱动）。 */
class ClockSteppedTlsEngine : public atl_net::ScriptedTlsEngine {
public:
  ClockSteppedTlsEngine(atl_net::TlsScript& script, FakeNetSyscall& sys,
                        std::vector<int64_t> clocks)
      : ScriptedTlsEngine(script), sys_(sys), clocks_(std::move(clocks)) {}

  ssize_t TlsRead(uint8_t* buf, size_t len) override {
    if (readIndex_ < clocks_.size()) {
      sys_.nowMs = clocks_[readIndex_];
    }
    readIndex_ += 1;
    return ScriptedTlsEngine::TlsRead(buf, len);
  }

private:
  FakeNetSyscall& sys_;
  std::vector<int64_t> clocks_;
  size_t readIndex_ = 0;
};

/** 闸门 TLS 假件：首读出脚本数据，其后驻留直至 release 置位，再按脚本续读。 */
class GatedTlsEngine : public atl_net::ScriptedTlsEngine {
public:
  GatedTlsEngine(atl_net::TlsScript& script, std::shared_ptr<std::atomic<bool>> release)
      : ScriptedTlsEngine(script), release_(std::move(release)) {}

  ssize_t TlsRead(uint8_t* buf, size_t len) override {
    if (!scriptDrained_) {
      scriptDrained_ = true;
      return ScriptedTlsEngine::TlsRead(buf, len);
    }
    while (!release_->load()) {
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    return ScriptedTlsEngine::TlsRead(buf, len);
  }

private:
  std::shared_ptr<std::atomic<bool>> release_;
  bool scriptDrained_ = false;
};

ATL_CASE(session, upload_head_invalid_400_leaves_no_part) {
  // 非法请求头（CL 非数字）在开流前即拒：400、无 .part、无句柄
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 5, "tok");
  env.tls.QueueData("POST " + UploadPath("s1", "f1", "tok") +
                    " HTTP/1.1\r\nHost: peer\r\nContent-Length: abc\r\n\r\nhello");
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 400 Bad Request") != std::string::npos);
  ATL_CHECK_EQ(CountPartFiles(env.io), static_cast<size_t>(0));
  ATL_CHECK(env.io.openHandles.empty());
}

ATL_CASE(session, upload_body_over_limit_400_cleans_part) {
  // body 总量越过 1GiB 帧上限：帧器在投递前返回超限，会话回 400——已打开的
  // .part 与句柄随提前返回清理。CL 取上限值、头包携 1 字节 body，令上限在
  // 64KiB 读块中途越过（整块对齐则先达 bodyComplete）
  SessionEnv env;
  CountingFileIO io;
  auto deps = env.Deps();
  deps.fileIo = &io;
  deps.digestFactory = [] {
    return std::unique_ptr<airlanetrans::Sha256Digest>(new NullDigest());
  };
  const std::string chunk(64 * 1024, 'x');
  const uint64_t chunks = airlanetrans::kHttpBodyLimitBytes / chunk.size();
  deps.tlsFactory = [&env, &chunk, chunks] {
    return std::unique_ptr<airlanetrans::TlsEngine>(
        new ChunkStreamTlsEngine(env.tls, chunk, chunks));
  };
  env.RegisterUpload("s1", "f1", "big.bin", "", airlanetrans::kHttpBodyLimitBytes, "tok");
  env.tls.QueueData(
      "POST " + UploadPath("s1", "f1", "tok") + " HTTP/1.1\r\nHost: peer\r\nContent-Length: " +
      std::to_string(airlanetrans::kHttpBodyLimitBytes) + "\r\n\r\nx");
  InboundSession session(4, "10.0.0.9", 1, std::move(deps));
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 400 Bad Request") != std::string::npos);
  ATL_CHECK(io.writtenBytes > 0);
  ATL_CHECK_EQ(CountPartFiles(io), static_cast<size_t>(0));
  ATL_CHECK(io.openHandles.empty());
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kUploadSettled), 0);
}

ATL_CASE(session, upload_connection_idle_bound_cleans_part) {
  // 慢速续传未停摆但连接级 300s 界到点：会话断连——在途 .part 与句柄随断连清理
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 10, "tok");
  env.tls.QueueData(
      "POST " + UploadPath("s1", "f1", "tok") +
      " HTTP/1.1\r\nHost: peer\r\nContent-Length: 10\r\n\r\nhello");
  env.tls.QueueTimeout();
  env.tls.QueueEof();
  const int64_t start = env.sys.nowMs;
  auto deps = env.Deps();
  deps.tlsFactory = [&env, start] {
    return std::unique_ptr<airlanetrans::TlsEngine>(new ClockSteppedTlsEngine(
        env.tls, env.sys,
        {start + airlanetrans::kSessionIdleTimeoutMs,
         start + airlanetrans::kSessionIdleTimeoutMs + 10000}));
  };
  InboundSession session(4, "10.0.0.9", 1, std::move(deps));
  session.Run();
  ATL_CHECK_EQ(CountPartFiles(env.io), static_cast<size_t>(0));
  ATL_CHECK(env.io.openHandles.empty());
}

ATL_CASE(session, upload_peer_closed_after_session_unregistered_cleans_part) {
  // 会话先摘表、连接后断开：断连终态由摘方面唯一发（此处不发事件），在途
  // .part 与句柄仍随断连清理
  SessionEnv env;
  env.RegisterUpload("s1", "f1", "hello.txt", FnvHex("hello"), 10, "tok");
  env.tls.QueueData(
      "POST " + UploadPath("s1", "f1", "tok") +
      " HTTP/1.1\r\nHost: peer\r\nContent-Length: 10\r\n\r\nhello");
  const auto release = std::make_shared<std::atomic<bool>>(false);
  auto deps = env.Deps();
  deps.tlsFactory = [&env, release] {
    return std::unique_ptr<airlanetrans::TlsEngine>(new GatedTlsEngine(env.tls, release));
  };
  InboundSession session(4, "10.0.0.9", 1, std::move(deps));
  std::thread runner([&session] { session.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(50));
  env.table.Remove("s1");
  release->store(true);
  runner.join();
  ATL_CHECK_EQ(CountPartFiles(env.io), static_cast<size_t>(0));
  ATL_CHECK(env.io.openHandles.empty());
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kUploadSettled), 0);
}

ATL_CASE(session, head_invalid_content_length_400) {
  SessionEnv env;
  env.tls.QueueData("POST /api/localsend/v2/register HTTP/1.1\r\nHost: p\r\nContent-Length: abc\r\n\r\n");
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 400 Bad Request") != std::string::npos);
}

ATL_CASE(session, body_limit_cl_rejected_400) {
  SessionEnv env;
  // CL 超 1GiB body 上限：头区解析即拒（fail-closed）
  env.tls.QueueData("POST /api/localsend/v2/register HTTP/1.1\r\nHost: p\r\nContent-Length: 1073741825\r\n\r\n");
  InboundSession session(4, "10.0.0.9", 1, env.Deps());
  session.Run();
  ATL_CHECK(env.tls.written.find("HTTP/1.1 400 Bad Request") != std::string::npos);
}

// ── 会话收口次序（关闭握手先于 socket 关闭；socket 关闭后零写；重复收口空操作）──

void WireCloseNotify(SessionEnv& env) {
  env.tls.rawWrite = [&env](int fd, const uint8_t* data, size_t len) {
    return env.sys.Write(fd, data, len);
  };
}

ATL_CASE(session, close_handshake_precedes_socket_close_and_repeats_are_noop) {
  SessionEnv env;
  env.tls.QueueData("POST /api/localsend/v2/register HTTP/1.1\r\nHost: p\r\nContent-Length: abc\r\n\r\n");
  env.tls.QueueEof();
  WireCloseNotify(env);
  env.sys.MarkOpen(4);
  bool shutdownBeforeClose = false;
  env.tls.onShutdown = [&env, &shutdownBeforeClose]() {
    shutdownBeforeClose = env.sys.CloseCount(4) == 0;
  };
  {
    InboundSession session(4, "10.0.0.9", 1, env.Deps());
    session.Run();
    ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
  } // 析构再次收口：空操作
  ATL_CHECK(shutdownBeforeClose);
  ATL_CHECK_EQ(env.tls.closeNotifyWrites, 1);
  ATL_CHECK_EQ(env.tls.shutdowns, 1);
  ATL_CHECK_EQ(env.sys.writesOnClosedFd, 0);
  ATL_CHECK_EQ(env.sys.staleWrites, 0);
  ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
}

ATL_CASE(session, close_notify_never_lands_on_reallocated_fd) {
  // 会话收口后 fd 号被下一条连接复用：其后的再次收口（析构）不得向该 fd 写入
  SessionEnv env;
  env.tls.QueueData("POST /api/localsend/v2/register HTTP/1.1\r\nHost: p\r\nContent-Length: abc\r\n\r\n");
  env.tls.QueueEof();
  WireCloseNotify(env);
  env.sys.MarkOpen(4);
  {
    InboundSession session(4, "10.0.0.9", 1, env.Deps());
    session.Run();
    ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
    env.sys.OpenReallocated(4);
  }
  ATL_CHECK_EQ(env.sys.staleWrites, 0);
  ATL_CHECK_EQ(env.sys.writesOnClosedFd, 0);
  ATL_CHECK_EQ(env.tls.closeNotifyWrites, 1);
  ATL_CHECK_EQ(env.sys.CloseCount(4), 1);
}

} // namespace
