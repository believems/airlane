#include <cerrno>

#include <chrono>
#include <string>
#include <thread>
#include <vector>

#include "../trans_core/limits.h"
#include "../trans_net/outbound.h"
#include "net_mocks.h"
#include "test_harness.h"

namespace {

using airlanetrans::EventKind;
using airlanetrans::ExchangeRequest;
using airlanetrans::OutboundExchange;
using airlanetrans::TransportEvent;
using atl_net::CountKind;
using atl_net::DrainEvents;
using atl_net::FakeNetSyscall;
using atl_net::FindEvent;
using atl_net::FnvHex;
using atl_net::MemoryFileIO;
using atl_net::TlsScript;

// ── 出站环境组装 ────────────────────────────────────────────────

struct OutboundEnv {
  FakeNetSyscall sys;
  TlsScript tls;
  airlanetrans::EventQueue queue;

  OutboundExchange::Deps Deps() {
    OutboundExchange::Deps deps;
    deps.sys = &sys;
    deps.tlsFactory = atl_net::TlsFactoryFor(tls);
    deps.queue = &queue;
    return deps;
  }

  ExchangeRequest TextRequest() {
    ExchangeRequest request;
    request.reqId = 1;
    request.address = "192.168.1.30";
    request.port = 53317;
    request.expectedFingerprint = "aa11bb22cc33dd44";
    request.requestText = "GET /api/localsend/v2/info HTTP/1.1\r\nHost: peer\r\n\r\n";
    return request;
  }
};

const std::string kOkResponse = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                                "Content-Length: 15\r\nConnection: close\r\n\r\n"
                                "{\"alias\":\"zoe\"}";

ATL_CASE(outbound, connect_refused_failure_outcome) {
  OutboundEnv env;
  env.sys.connectErrno = ECONNREFUSED;
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK(!outcome->timedOut);
    ATL_CHECK(outcome->errorText.find("connect") != std::string::npos);
    ATL_CHECK(outcome->errorText.find(std::to_string(ECONNREFUSED)) != std::string::npos);
  }
  ATL_CHECK(exchange.Done());
}

ATL_CASE(outbound, tls_handshake_failure_outcome) {
  OutboundEnv env;
  env.tls.clientHandshakeResult = -EIO;
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK_EQ(outcome->errorText, std::string("TLS 握手失败: errno 5"));
  }
}

ATL_CASE(outbound, tls_handshake_failure_carries_library_error_text) {
  // 握手失败文本带 TLS 库错误串（errno 形前缀＋括注库文本）；事件与终态形态不变
  OutboundEnv env;
  env.tls.clientHandshakeResult = -EIO;
  env.tls.handshakeErrorText = "error:0A000412:SSL routines::sslv3 alert unexpected message (ssl_error 1)";
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK(!outcome->timedOut);
    ATL_CHECK_EQ(outcome->errorText, std::string("TLS 握手失败: errno 5（error:0A000412:SSL routines::"
                                                 "sslv3 alert unexpected message (ssl_error 1)）"));
  }
  ATL_CHECK(exchange.Done());
}

ATL_CASE(outbound, fingerprint_mismatch_blocks_send) {
  OutboundEnv env;
  env.tls.peerFingerprint = "ffffffffffffffff";
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK(!outcome->fingerprintMatches);
    ATL_CHECK_STREQ(outcome->errorText, "fingerprint_mismatch");
    ATL_CHECK_STREQ(outcome->fingerprintHex, "ffffffffffffffff");
  }
  // 失配即终态不发送：零写出
  ATL_CHECK_EQ(env.tls.written.size(), static_cast<size_t>(0));
}

ATL_CASE(outbound, empty_expected_fingerprint_fail_closed) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  ExchangeRequest request = env.TextRequest();
  request.expectedFingerprint = "";
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK_STREQ(outcome->errorText, "fingerprint_mismatch");
  }
}

ATL_CASE(outbound, fingerprint_match_case_and_whitespace_tolerant) {
  OutboundEnv env;
  env.tls.peerFingerprint = "  AA11BB22CC33DD44 \n";
  env.tls.QueueData(kOkResponse);
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(outcome->ok);
    ATL_CHECK_EQ(outcome->statusCode, 200);
    // 请求已发送（指纹通过后写出）
    ATL_CHECK(env.tls.written.find("GET /api/localsend/v2/info") != std::string::npos);
  }
}

ATL_CASE(outbound, text_request_roundtrip_ok) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.QueueData(kOkResponse);
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(outcome->ok);
    ATL_CHECK_EQ(outcome->statusCode, 200);
    ATL_CHECK_STREQ(outcome->outboundBodyText, "{\"alias\":\"zoe\"}");
    ATL_CHECK_STREQ(outcome->errorText, "");
    ATL_CHECK(outcome->responseText.find("HTTP/1.1 200 OK") == 0);
    ATL_CHECK(outcome->fingerprintMatches);
  }
  ATL_CHECK_EQ(env.sys.connectCalls, 1);
  // connect 定时器在 connect 成功后即复位（0＝写面无限阻塞）
  ATL_CHECK_EQ(env.sys.writeTimeouts[3], 0);
  ATL_CHECK_EQ(env.sys.readTimeouts[3], airlanetrans::kPrepareResponseTimeoutMs);
  ATL_CHECK_EQ(env.sys.CloseCount(3), 1);
}

ATL_CASE(outbound, connect_success_resets_write_timeout_to_unlimited) {
  // connect 8s 只作 connect 定时器：成功即复位写面为无限阻塞（大文件上传
  // 对端读慢不落 write_error 假失败）；connect 失败路径不复位（定时器不越界）
  OutboundEnv refusedEnv;
  refusedEnv.sys.connectErrno = ECONNREFUSED;
  OutboundExchange refused(refusedEnv.TextRequest(), refusedEnv.Deps());
  refused.Run();
  ATL_CHECK_EQ(refusedEnv.sys.writeTimeouts[3], airlanetrans::kConnectTimeoutMs);
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.QueueData(kOkResponse);
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  ATL_CHECK_EQ(env.sys.writeTimeouts[3], 0);
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(outcome->ok);
  }
}

ATL_CASE(outbound, response_chunked_decoded) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.QueueData("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n"
                    "Transfer-Encoding: chunked\r\n\r\n");
  env.tls.QueueData("5\r\nhello\r\n");
  env.tls.QueueData("0\r\n\r\n");
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(outcome->ok);
    ATL_CHECK_STREQ(outcome->outboundBodyText, "hello");
  }
}

ATL_CASE(outbound, response_incomplete_on_eof) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.QueueData("HTTP/1.1 200 OK\r\nContent-Length: 15\r\n\r\nshort");
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK_STREQ(outcome->errorText, "response_incomplete");
  }
}

ATL_CASE(outbound, response_timeout_flagged) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.QueueTimeout();
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK(outcome->timedOut);
    ATL_CHECK_STREQ(outcome->errorText, "response_timeout");
  }
}

ATL_CASE(outbound, response_malformed_fail_closed) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.QueueData("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nZZ\r\nbad\r\n");
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK_STREQ(outcome->errorText, "response_malformed");
  }
}

ATL_CASE(outbound, write_epipe_connection_lost) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.writeErrno = EPIPE;
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK_STREQ(outcome->errorText, "connection_lost");
  }
}

ATL_CASE(outbound, upload_from_file_streams_exact_size) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.sys.sourceFiles["/data/movie.bin"] = "0123456789";
  env.tls.QueueData(kOkResponse);
  ExchangeRequest request = env.TextRequest();
  request.upload = true;
  request.headerText = "POST /api/localsend/v2/upload?x=1 HTTP/1.1\r\nContent-Length: 10\r\n\r\n";
  request.sourcePath = "/data/movie.bin";
  request.size = 10;
  const size_t headerSize = request.headerText.size();
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(outcome->ok);
  }
  // 头+精确 10 字节 body 顺序写出
  ATL_CHECK_EQ(env.tls.written.size(), headerSize + 10);
  ATL_CHECK_EQ(env.sys.openReadCalls, 1);
  // 单块源：进度恰一拍（整数百分点 100、已写 10/10），且先于 outcome
  ATL_CHECK_EQ(CountKind(events, EventKind::kOutboundProgress), 1);
  const TransportEvent* progress = FindEvent(events, EventKind::kOutboundProgress);
  ATL_CHECK(progress != nullptr);
  if (progress != nullptr && outcome != nullptr) {
    ATL_CHECK_EQ(progress->percent, 100);
    ATL_CHECK_EQ(progress->bytesWritten, uint64_t(10));
    ATL_CHECK_EQ(progress->size, uint64_t(10));
    ATL_CHECK(progress < outcome);
  }
}

ATL_CASE(outbound, upload_from_file_short_read_fails) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.sys.sourceFiles["/data/movie.bin"] = "0123456789"; // 实存 10，声明 15
  ExchangeRequest request = env.TextRequest();
  request.upload = true;
  request.headerText = "POST /api/localsend/v2/upload HTTP/1.1\r\nContent-Length: 15\r\n\r\n";
  request.sourcePath = "/data/movie.bin";
  request.size = 15;
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK_STREQ(outcome->errorText, "upload_source_short_read");
  }
}

ATL_CASE(outbound, upload_source_open_refused_fails) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.sys.openReadErrnos["/data/secret.bin"] = EACCES;
  ExchangeRequest request = env.TextRequest();
  request.upload = true;
  request.headerText = "POST /api/localsend/v2/upload HTTP/1.1\r\nContent-Length: 3\r\n\r\n";
  request.sourcePath = "/data/secret.bin";
  request.size = 3;
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK(outcome->errorText.find(std::to_string(EACCES)) != std::string::npos);
  }
}

ATL_CASE(outbound, upload_from_file_emits_percent_progress_per_block) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  // 600KiB 源：256KiB×2＋85.5KiB 尾块→整数百分点 43／85／100 恰三拍
  const std::string content(614400, 'x');
  env.sys.sourceFiles["/data/movie.bin"] = content;
  env.tls.QueueData(kOkResponse);
  ExchangeRequest request = env.TextRequest();
  request.upload = true;
  request.headerText = "POST /api/localsend/v2/upload HTTP/1.1\r\nContent-Length: 614400\r\n\r\n";
  request.sourcePath = "/data/movie.bin";
  request.size = content.size();
  const size_t headerSize = request.headerText.size();
  // 队列同键合并快照：逐拍取证须在每块写出后排空（观察钩子）
  std::vector<int> percents;
  std::vector<uint64_t> written;
  env.tls.onWrite = [&env, &percents, &written]() {
    for (const TransportEvent& event : DrainEvents(env.queue)) {
      if (event.kind == EventKind::kOutboundProgress) {
        percents.push_back(event.percent);
        written.push_back(event.bytesWritten);
      }
    }
  };
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(outcome->ok);
  }
  for (const TransportEvent& event : events) {
    if (event.kind == EventKind::kOutboundProgress) {
      percents.push_back(event.percent);
      written.push_back(event.bytesWritten);
    }
  }
  ATL_CHECK_EQ(env.tls.written.size(), headerSize + content.size());
  ATL_CHECK_EQ(percents.size(), size_t(3));
  ATL_CHECK_EQ(written.size(), size_t(3));
  if (percents.size() == 3 && written.size() == 3) {
    ATL_CHECK_EQ(percents[0], 43);
    ATL_CHECK_EQ(percents[1], 85);
    ATL_CHECK_EQ(percents[2], 100);
    ATL_CHECK_EQ(written[0], uint64_t(262144));
    ATL_CHECK_EQ(written[1], uint64_t(524288));
    ATL_CHECK_EQ(written[2], uint64_t(614400));
  }
}

ATL_CASE(outbound, upload_from_file_progress_coalesces_to_latest_snapshot) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  const std::string content(614400, 'x');
  env.sys.sourceFiles["/data/movie.bin"] = content;
  env.tls.QueueData(kOkResponse);
  ExchangeRequest request = env.TextRequest();
  request.upload = true;
  request.headerText = "POST /api/localsend/v2/upload HTTP/1.1\r\nContent-Length: 614400\r\n\r\n";
  request.sourcePath = "/data/movie.bin";
  request.size = content.size();
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run();
  // 消费方未及时排空：三拍合并为终了快照一件（最新值语义，TSF 泵侧零堆积）
  const auto events = DrainEvents(env.queue);
  ATL_CHECK_EQ(CountKind(events, EventKind::kOutboundProgress), 1);
  const TransportEvent* progress = FindEvent(events, EventKind::kOutboundProgress);
  ATL_CHECK(progress != nullptr);
  if (progress != nullptr) {
    ATL_CHECK_EQ(progress->percent, 100);
    ATL_CHECK_EQ(progress->bytesWritten, uint64_t(614400));
    ATL_CHECK_EQ(progress->size, uint64_t(614400));
  }
}

ATL_CASE(outbound, upload_source_read_error_fails_without_progress) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.sys.sourceFiles["/data/movie.bin"] = "0123456789";
  env.sys.preadErrnos[500] = EACCES; // 首个源句柄（假件句柄基值 500）读即错
  ExchangeRequest request = env.TextRequest();
  request.upload = true;
  request.headerText = "POST /api/localsend/v2/upload HTTP/1.1\r\nContent-Length: 10\r\n\r\n";
  request.sourcePath = "/data/movie.bin";
  request.size = 10;
  const size_t headerSize = request.headerText.size();
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK_STREQ(outcome->errorText, "upload_source_read_failed: errno " + std::to_string(EACCES));
  }
  // 读源失败＝零进度件、正文零写出（仅头部）、源句柄恰关一次（终态明确不悬挂）
  ATL_CHECK_EQ(CountKind(events, EventKind::kOutboundProgress), 0);
  ATL_CHECK_EQ(env.tls.written.size(), headerSize);
  ATL_CHECK_EQ(env.sys.CloseCount(500), 1);
}

ATL_CASE(outbound, upload_percent_rounds_and_clamps) {
  using airlanetrans::OutboundUploadPercent;
  ATL_CHECK_EQ(OutboundUploadPercent(0, 0), 0);
  ATL_CHECK_EQ(OutboundUploadPercent(0, 100), 0);
  ATL_CHECK_EQ(OutboundUploadPercent(1, 200), 1); // 0.5% 四舍五入进位
  ATL_CHECK_EQ(OutboundUploadPercent(1, 300), 0);
  ATL_CHECK_EQ(OutboundUploadPercent(99, 100), 99);
  ATL_CHECK_EQ(OutboundUploadPercent(100, 100), 100);
  ATL_CHECK_EQ(OutboundUploadPercent(150, 100), 100); // 超量钳 100
  ATL_CHECK_EQ(OutboundUploadPercent(262144, 614400), 43);
  ATL_CHECK_EQ(OutboundUploadPercent(524288, 614400), 85);
  ATL_CHECK_EQ(OutboundUploadPercent(1073741824ull, 1073741824ull), 100);
}

ATL_CASE(outbound, chunked_upload_credit_window_and_credit_events) {
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.QueueData(kOkResponse);
  ExchangeRequest request = env.TextRequest();
  request.reqId = 7;
  request.upload = true;
  request.chunked = true;
  request.headerText = "POST /api/localsend/v2/upload HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n";
  request.size = 8;
  const size_t headerSize = request.headerText.size();
  OutboundExchange exchange(std::move(request), env.Deps());
  std::thread runner([&exchange] { exchange.Run(); });
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  // 桥喂 8 字节（窗内受理）
  const uint8_t chunk[8] = {'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'};
  ATL_CHECK(exchange.ProvideChunk(chunk, sizeof(chunk)));
  runner.join();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(outcome->ok);
    ATL_CHECK_EQ(outcome->reqId, static_cast<uint64_t>(7));
  }
  // 空出通知：供块消费后信用窗空出事件
  ATL_CHECK(CountKind(events, EventKind::kExchangeFlowCredit) >= 1);
  // 写出＝头＋8 字节
  ATL_CHECK_EQ(env.tls.written.size(), headerSize + 8);
}

ATL_CASE(outbound, chunk_provide_rejects_over_credit_window) {
  OutboundEnv env;
  ExchangeRequest request = env.TextRequest();
  request.upload = true;
  request.chunked = true;
  request.headerText = "POST /api/localsend/v2/upload HTTP/1.1\r\n\r\n";
  request.size = 5 * 1024 * 1024; // 5MiB（信用窗 2×1MiB 之外）
  OutboundExchange exchange(std::move(request), env.Deps());
  std::vector<uint8_t> huge(3 * 1024 * 1024, 'x');
  ATL_CHECK(!exchange.ProvideChunk(huge.data(), huge.size()));
  // 拒收不入窗：取消收口（避免悬挂等待）
  exchange.Cancel();
}

ATL_CASE(outbound, cancel_before_connect_outcome_cancelled) {
  OutboundEnv env;
  env.sys.connectErrno = 0;
  ExchangeRequest request = env.TextRequest();
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Cancel();
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK_STREQ(outcome->errorText, "cancelled");
  }
}

ATL_CASE(outbound, chunk_provide_after_done_is_window_bounded) {
  OutboundEnv env;
  ExchangeRequest request = env.TextRequest();
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run(); // 已收尾
  const uint8_t chunk[4] = {'a', 'b', 'c', 'd'};
  // 收尾后供块仅窗语义判定（napi 层以注册表路由，reqId 缺席不到达本面）
  (void)exchange.ProvideChunk(chunk, sizeof(chunk));
  ATL_CHECK(exchange.Done());
}

ATL_CASE(outbound, request_accessor_carries_spec) {
  OutboundEnv env;
  ExchangeRequest request = env.TextRequest();
  request.reqId = 42;
  OutboundExchange exchange(std::move(request), env.Deps());
  ATL_CHECK_EQ(exchange.request()->reqId, static_cast<uint64_t>(42));
  ATL_CHECK_STREQ(exchange.request()->address, "192.168.1.30");
  ATL_CHECK_EQ(exchange.request()->port, static_cast<uint16_t>(53317));
}

ATL_CASE(outbound, socket_failure_outcome) {
  OutboundEnv env;
  env.sys.socketResult = -1; // Socket 返回 -1 → 视为 fd -1 走 socket 失败
  ExchangeRequest request = env.TextRequest();
  OutboundExchange exchange(std::move(request), env.Deps());
  exchange.Run();
  const auto events = DrainEvents(env.queue);
  const TransportEvent* outcome = FindEvent(events, EventKind::kOutboundOutcome);
  ATL_CHECK(outcome != nullptr);
  if (outcome != nullptr) {
    ATL_CHECK(!outcome->ok);
    ATL_CHECK(outcome->errorText.find("socket") != std::string::npos);
  }
}

// ── 连接收口次序（关闭握手先于 socket 关闭；socket 关闭后零写；重复收口空操作）──

/** 关闭握手落点接线：close_notify 经 syscall 层原始写落到连接 fd。 */
void WireCloseNotify(OutboundEnv& env) {
  env.tls.rawWrite = [&env](int fd, const uint8_t* data, size_t len) {
    return env.sys.Write(fd, data, len);
  };
}

ATL_CASE(outbound, close_handshake_precedes_socket_close_and_repeats_are_noop) {
  OutboundEnv env;
  env.tls.QueueData("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
  WireCloseNotify(env);
  bool shutdownBeforeClose = false;
  env.tls.onShutdown = [&env, &shutdownBeforeClose]() {
    shutdownBeforeClose = env.sys.CloseCount(3) == 0;
  };
  {
    OutboundExchange exchange(env.TextRequest(), env.Deps());
    exchange.Run();
    ATL_CHECK_EQ(env.sys.CloseCount(3), 1);
  } // 析构再次收口：空操作
  ATL_CHECK(shutdownBeforeClose);
  ATL_CHECK_EQ(env.tls.closeNotifyWrites, 1);
  ATL_CHECK_EQ(env.tls.shutdowns, 1);
  ATL_CHECK_EQ(env.sys.writesOnClosedFd, 0);
  ATL_CHECK_EQ(env.sys.staleWrites, 0);
  ATL_CHECK_EQ(env.sys.CloseCount(3), 1);
  size_t shutdownCount = 0;
  for (int fd : env.sys.shutdowns) {
    shutdownCount += fd == 3 ? 1 : 0;
  }
  ATL_CHECK_EQ(shutdownCount, static_cast<size_t>(1));
}

ATL_CASE(outbound, close_notify_never_lands_on_reallocated_fd) {
  // 一次完整 exchange 收口后 fd 号被下一条连接复用：其后的再次收口（析构）不得向该 fd 写入
  OutboundEnv env;
  env.tls.QueueData("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
  WireCloseNotify(env);
  {
    OutboundExchange exchange(env.TextRequest(), env.Deps());
    exchange.Run();
    ATL_CHECK_EQ(env.sys.CloseCount(3), 1);
    env.sys.OpenReallocated(3);
  }
  ATL_CHECK_EQ(env.sys.staleWrites, 0);
  ATL_CHECK_EQ(env.sys.writesOnClosedFd, 0);
  ATL_CHECK_EQ(env.tls.closeNotifyWrites, 1);
  ATL_CHECK_EQ(env.sys.CloseCount(3), 1);
}

ATL_CASE(outbound, cancel_after_connect_closes_fd_once_without_writes) {
  // 取消发生在请求写出之后（连接已建立）：只 shutdown 唤醒，fd 移交 CloseConnection
  // 收口恰一次；中止路径不发关闭握手
  OutboundEnv env;
  env.tls.peerFingerprint = "aa11bb22cc33dd44";
  env.tls.QueueBlock();
  WireCloseNotify(env);
  OutboundExchange exchange(env.TextRequest(), env.Deps());
  env.tls.onWrite = [&exchange] { exchange.Cancel(); };
  exchange.Run();
  ATL_CHECK_EQ(env.sys.CloseCount(3), 1);
  size_t shutdownCount = 0;
  for (int fd : env.sys.shutdowns) {
    shutdownCount += fd == 3 ? 1 : 0;
  }
  ATL_CHECK_EQ(shutdownCount, static_cast<size_t>(1));
  ATL_CHECK_EQ(env.sys.staleWrites, 0);
  ATL_CHECK_EQ(env.sys.writesOnClosedFd, 0);
  ATL_CHECK_EQ(env.tls.closeNotifyWrites, 0);
}

} // namespace
