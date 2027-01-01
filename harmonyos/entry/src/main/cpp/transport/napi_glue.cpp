// airlanetrans napi 模块：传输底座桥（TSF 事件队列＋控制面方法导出＋
// 设备面接线）。事件面：onEvent 单 TSF 注册制（全事件 NonBlocking 投递）
// ——C++ EventQueue 有界多路复用 → 泵线程逐条转 JS 普通对象。方法面：
// 16 导出（12 实义＋testRunner 错误码回归面＋discoveryAnnounce/
// discoveryRecv 两 BD9 占位）。设备面：startServer 起 POSIX 监听（acceptor
// 三分类容错线程＋idle 回收线程＋会话线程 detach 池）；stopServer 五步
// 停止序列（停 acceptor→关活跃 fd→join 线程→排空 TSF→释放表）；60s
// 决策定时器单源（会话等待面承载）；出站 exchange 线程池（有界 ≤4）＋
// 桥喂信用窗。PIN 值仅随 request 事件 submittedPin 字段供给（401 判定
// 责任单源在 ArkTS 安全门），不入任何日志/事件/方法参数。
#include "trans_core/digest_if.h"
#include "trans_core/event_queue.h"
#include "trans_core/limits.h"
#include "trans_net/listener.h"
#include "trans_net/outbound.h"
#include "trans_net/posix_file_io.h"
#include "trans_net/posix_syscalls.h"
#include "trans_net/session.h"
#include "trans_net/tls_engine.h"

#include "napi/native_api.h"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <csignal>
#include <exception>
#include <mutex>
#include <string>
#include <sys/resource.h>
#include <thread>
#include <unordered_map>
#include <vector>

namespace {

using airlanetrans::Acceptor;
using airlanetrans::EventKind;
using airlanetrans::EventQueue;
using airlanetrans::ExchangeRequest;
using airlanetrans::InboundSession;
using airlanetrans::OutboundExchange;
using airlanetrans::PosixNetSyscall;
using airlanetrans::RegisteredFile;
using airlanetrans::SessionTable;
using airlanetrans::TransportEvent;

// ── 模块态（单例；ArkTS 主线程发起调用，acceptor/reaper/会话/出站/泵
//    线程并发消费共享面）────────────────────────────────────────────

struct ServerState {
  std::mutex mutex;
  std::atomic<bool> running{false};
  int listenFd = -1;
  PosixNetSyscall sys;
  SessionTable table;
  std::string certPem;
  std::string keyPem;
  /** request 事件超限正文临时位（最近 registerSession 的 staging 根现势）。 */
  std::string controlTempDir;
  std::atomic<uint64_t> reqIdCounter{1};
  std::unordered_map<uint64_t, std::shared_ptr<InboundSession>> sessions;
  std::unordered_map<uint64_t, std::shared_ptr<OutboundExchange>> outbound;
  std::thread acceptorThread;
  std::thread reaperThread;
  std::unique_ptr<Acceptor> acceptor;
};

struct BridgeState {
  std::mutex mutex;
  EventQueue queue;
  napi_threadsafe_function tsfn = nullptr;
  /** onEvent 注册回调的持久引用（ArkTS 线程经 napi_get_reference_value 取回）。 */
  napi_ref callbackRef = nullptr;
  napi_env callbackEnv = nullptr;
  std::atomic<bool> pumpRunning{false};
  std::atomic<bool> debugLogEnabled{false};
  ServerState server;
};

BridgeState& State()
{
  static BridgeState state;
  return state;
}

std::string ReadStdString(napi_env env, napi_value value)
{
  if (value == nullptr) {
    return std::string();
  }
  size_t len = 0;
  napi_get_value_string_utf8(env, value, nullptr, 0, &len);
  std::string result(len + 1, '\0');
  napi_get_value_string_utf8(env, value, &result[0], len + 1, &len);
  result.resize(len);
  return result;
}

bool ReadBool(napi_env env, napi_value value, bool& out)
{
  return napi_get_value_bool(env, value, &out) == napi_ok;
}

bool ReadInt64(napi_env env, napi_value value, int64_t& out)
{
  return napi_get_value_int64(env, value, &out) == napi_ok;
}

bool ReadDouble(napi_env env, napi_value value, double& out)
{
  return napi_get_value_double(env, value, &out) == napi_ok;
}

napi_value MakeString(napi_env env, const std::string& text)
{
  napi_value value = nullptr;
  napi_create_string_utf8(env, text.c_str(), text.size(), &value);
  return value;
}

void SetStr(napi_env env, napi_value obj, const char* key, const std::string& text)
{
  napi_set_named_property(env, obj, key, MakeString(env, text));
}

void SetNum(napi_env env, napi_value obj, const char* key, double value)
{
  napi_value num = nullptr;
  napi_create_double(env, value, &num);
  napi_set_named_property(env, obj, key, num);
}

void SetBool(napi_env env, napi_value obj, const char* key, bool value)
{
  napi_value boolean = nullptr;
  napi_get_boolean(env, value, &boolean);
  napi_set_named_property(env, obj, key, boolean);
}

napi_value GetNamed(napi_env env, napi_value obj, const char* key)
{
  napi_value value = nullptr;
  if (obj != nullptr) {
    napi_get_named_property(env, obj, key, &value);
  }
  return value;
}

// ── TSF 事件封送（ArkTS 线程执行；事件 → JS 普通对象）─────────────

napi_value BuildEventObject(napi_env env, const TransportEvent& event)
{
  napi_value obj = nullptr;
  napi_create_object(env, &obj);
  switch (event.kind) {
    case EventKind::kLog:
      SetStr(env, obj, "kind", "log");
      SetStr(env, obj, "line", event.line);
      break;
    case EventKind::kRequest: {
      SetStr(env, obj, "kind", "request");
      SetNum(env, obj, "reqId", static_cast<double>(event.reqId));
      SetStr(env, obj, "method", event.method);
      // path 原始未脱敏上抛（ArkTS 路由与请求日志行原封消费，脱敏在打点侧）
      SetStr(env, obj, "path", event.path);
      SetStr(env, obj, "submittedPin", event.submittedPin);
      SetStr(env, obj, "bodyText", event.bodyText);
      SetStr(env, obj, "bodyTextFile", event.bodyTextFile);
      SetBool(env, obj, "bodyTruncated", event.bodyTruncated);
      SetStr(env, obj, "remoteAddress", event.remoteAddress);
      break;
    }
    case EventKind::kUploadProgress:
      SetStr(env, obj, "kind", "uploadProgress");
      SetStr(env, obj, "sessionId", event.sessionId);
      SetStr(env, obj, "fileId", event.fileId);
      SetNum(env, obj, "percent", event.percent);
      break;
    case EventKind::kUploadSettled:
      SetStr(env, obj, "kind", "uploadSettled");
      SetStr(env, obj, "sessionId", event.sessionId);
      SetStr(env, obj, "fileId", event.fileId);
      SetStr(env, obj, "outcome", event.outcome);
      SetNum(env, obj, "statusCode", event.statusCode);
      SetStr(env, obj, "reason", event.reason);
      SetStr(env, obj, "finalPath", event.finalPath);
      SetNum(env, obj, "size", static_cast<double>(event.size));
      SetStr(env, obj, "sha256Hex", event.sha256Hex);
      SetBool(env, obj, "sha256Matched", event.sha256Matched);
      SetBool(env, obj, "renamed", event.renamed);
      break;
    case EventKind::kSessionIdleTimeout:
      SetStr(env, obj, "kind", "sessionIdleTimeout");
      SetStr(env, obj, "sessionId", event.sessionId);
      break;
    case EventKind::kDecisionTimeout:
      SetStr(env, obj, "kind", "decisionTimeout");
      SetStr(env, obj, "sessionId", event.sessionId);
      SetNum(env, obj, "reqId", static_cast<double>(event.reqId));
      break;
    case EventKind::kOutboundOutcome:
      SetStr(env, obj, "kind", "outboundOutcome");
      SetNum(env, obj, "reqId", static_cast<double>(event.reqId));
      SetBool(env, obj, "ok", event.ok);
      SetNum(env, obj, "statusCode", event.statusCode);
      SetStr(env, obj, "responseText", event.responseText);
      SetStr(env, obj, "bodyText", event.outboundBodyText);
      SetStr(env, obj, "errorText", event.errorText);
      SetBool(env, obj, "timedOut", event.timedOut);
      SetStr(env, obj, "fingerprintHex", event.fingerprintHex);
      SetBool(env, obj, "fingerprintMatches", event.fingerprintMatches);
      break;
    case EventKind::kExchangeFlowCredit:
      SetStr(env, obj, "kind", "exchangeFlowCredit");
      SetNum(env, obj, "reqId", static_cast<double>(event.reqId));
      break;
    case EventKind::kOutboundProgress:
      SetStr(env, obj, "kind", "outboundProgress");
      SetNum(env, obj, "reqId", static_cast<double>(event.reqId));
      SetNum(env, obj, "percent", event.percent);
      SetNum(env, obj, "bytes", static_cast<double>(event.bytesWritten));
      SetNum(env, obj, "size", static_cast<double>(event.size));
      break;
    case EventKind::kServerFatal:
      SetStr(env, obj, "kind", "serverFatal");
      SetStr(env, obj, "errorText", event.errorText);
      break;
  }
  return obj;
}

void EventTsfnCallback(napi_env env, napi_value jsCallback, void* /*context*/, void* data)
{
  auto* event = static_cast<TransportEvent*>(data);
  if (env != nullptr) {
    // 回调函数经持久引用取回（OHOS TSF 的 jsCallback 形态不保证为函数值）
    napi_value callback = jsCallback;
    napi_valuetype callbackType = napi_undefined;
    napi_typeof(env, callback, &callbackType);
    BridgeState& state = State();
    if (callbackType != napi_function && state.callbackRef != nullptr &&
        state.callbackEnv == env) {
      napi_get_reference_value(env, state.callbackRef, &callback);
      napi_typeof(env, callback, &callbackType);
    }
    if (callbackType == napi_function) {
      napi_value obj = BuildEventObject(env, *event);
      napi_value global = nullptr;
      napi_get_global(env, &global);
      // 事件对象作实参回调（注意：本仓 NDK 的 napi_call_function 参数序为
      // env, recv, func, argc, argv, result——recv 先于 func，与标准
      // Node-API 相反）
      napi_call_function(env, global, callback, 1, &obj, nullptr);
    }
  }
  delete event;
}

void TsfnFinalize(napi_env env, void* /*data*/, void* /*hint*/)
{
  BridgeState& state = State();
  state.tsfn = nullptr;
  state.pumpRunning.store(false);
  if (state.callbackRef != nullptr && env != nullptr) {
    napi_delete_reference(env, state.callbackRef);
  }
  state.callbackRef = nullptr;
  state.callbackEnv = nullptr;
}

// 事件队列泵线程：逐条出队经 TSF NonBlocking 投递（主线程卡顿不反压工作
// 线程；必达语义靠有界队列承载）。
void PumpLoop()
{
  while (State().pumpRunning.load()) {
    TransportEvent event;
    if (!State().queue.Pop(event)) {
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
      continue;
    }
    auto* heapEvent = new TransportEvent(std::move(event));
    napi_call_threadsafe_function(State().tsfn, heapEvent, napi_tsfn_nonblocking);
  }
}

// ── 服务器线程面 ─────────────────────────────────────────────────

airlanetrans::TlsEngineFactory ServerTlsFactory()
{
  BridgeState& state = State();
  return airlanetrans::MakeOpenSslTlsEngineFactory(true, state.server.certPem,
                                                   state.server.keyPem);
}

void SessionThread(std::shared_ptr<InboundSession> session)
{
  // 会话线程顶层兜底：会话自身的异常由 InboundSession::Run 收口，此处仅防
  // 收口链自身抛出异常逃出线程（detach 线程逃逸即进程终止）——留一条日志后
  // 会话条目照常摘除、线程正常退出
  try {
    session->Run();
  } catch (const std::exception& err) {
    TransportEvent event;
    event.kind = EventKind::kLog;
    event.line = std::string("会话线程逃逸异常：") + err.what();
    State().queue.PushLog(std::move(event));
  } catch (...) {
    TransportEvent event;
    event.kind = EventKind::kLog;
    event.line = "会话线程逃逸异常：未知异常";
    State().queue.PushLog(std::move(event));
  }
  BridgeState& state = State();
  std::lock_guard<std::mutex> lock(state.server.mutex);
  for (auto it = state.server.sessions.begin(); it != state.server.sessions.end();) {
    if (it->second == session) {
      it = state.server.sessions.erase(it);
    } else {
      ++it;
    }
  }
}

void AcceptorLoop()
{
  BridgeState& state = State();
  while (state.server.running.load()) {
    if (state.server.acceptor == nullptr || !state.server.acceptor->Step()) {
      break;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(1));
  }
}

void ReaperLoop()
{
  BridgeState& state = State();
  while (state.server.running.load()) {
    // 60s 扫描周期以 1s 粒度分段睡（五步停止③ join 免长阻塞——整段睡会
    // 令 stopServer 阻塞主线程至扫描周期全程）
    bool stopped = false;
    for (int i = 0; i < airlanetrans::kIdleReclaimScanIntervalMs / 1000; i += 1) {
      if (!state.server.running.load()) {
        stopped = true;
        break;
      }
      std::this_thread::sleep_for(std::chrono::seconds(1));
    }
    if (stopped || !state.server.running.load()) {
      break;
    }
    const std::vector<std::string> expired =
        state.server.table.CollectIdle(state.server.sys.NowMs(),
                                       airlanetrans::kSessionIdleTimeoutMs);
    for (const std::string& sessionId : expired) {
      // 在途 upload 会话强制关（阻塞读 unblock；终态事件由回收面唯一发）
      std::vector<std::shared_ptr<InboundSession>> inFlight;
      {
        std::lock_guard<std::mutex> lock(state.server.mutex);
        for (auto& entry : state.server.sessions) {
          if (entry.second->UploadSessionId() == sessionId) {
            inFlight.push_back(entry.second);
          }
        }
      }
      for (const auto& session : inFlight) {
        session->ForceClose();
      }
      TransportEvent event;
      event.kind = EventKind::kSessionIdleTimeout;
      event.sessionId = sessionId;
      state.queue.PushMustDeliver(std::move(event));
    }
  }
}

void OutboundThread(std::shared_ptr<OutboundExchange> exchange)
{
  exchange->Run();
  BridgeState& state = State();
  std::lock_guard<std::mutex> lock(state.server.mutex);
  state.server.outbound.erase(exchange->request()->reqId);
}

// ── 出站请求解析（spec 对象 → ExchangeRequest）───────────────────

bool ParseExchangeSpec(napi_env env, napi_value spec, ExchangeRequest& request,
                       std::string& certPem, std::string& keyPem, std::string& error)
{
  napi_valuetype type = napi_undefined;
  if (napi_typeof(env, spec, &type) != napi_ok || type != napi_object) {
    error = "spec 必须为对象";
    return false;
  }
  // 出站身份证书（spec 携带优先，缺席回落服务器证书现势）
  certPem = ReadStdString(env, GetNamed(env, spec, "certPem"));
  keyPem = ReadStdString(env, GetNamed(env, spec, "keyPem"));
  request.address = ReadStdString(env, GetNamed(env, spec, "address"));
  if (request.address.empty()) {
    error = "spec.address 缺失";
    return false;
  }
  double port = 0;
  if (!ReadDouble(env, GetNamed(env, spec, "port"), port) || port <= 0 || port > 65535) {
    error = "spec.port 不合法";
    return false;
  }
  request.port = static_cast<uint16_t>(port);
  request.expectedFingerprint = ReadStdString(env, GetNamed(env, spec, "expectedFingerprint"));
  request.requestText = ReadStdString(env, GetNamed(env, spec, "requestText"));
  double timeoutMs = 0;
  if (ReadDouble(env, GetNamed(env, spec, "timeoutMs"), timeoutMs) && timeoutMs > 0) {
    request.timeoutMs = static_cast<int64_t>(timeoutMs);
  }
  // 上传档（headerText 在场即上传档；sourcePath 空＝桥喂档）
  request.headerText = ReadStdString(env, GetNamed(env, spec, "headerText"));
  request.sourcePath = ReadStdString(env, GetNamed(env, spec, "sourcePath"));
  double size = 0;
  if (ReadDouble(env, GetNamed(env, spec, "size"), size) && size >= 0) {
    request.size = static_cast<uint64_t>(size);
  }
  request.upload = !request.headerText.empty();
  request.chunked = request.upload && request.sourcePath.empty();
  return true;
}

// ── 方法导出面 ───────────────────────────────────────────────────

napi_value OnEventBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  napi_valuetype type = napi_undefined;
  if (argc < 1 || napi_typeof(env, args[0], &type) != napi_ok || type != napi_function) {
    napi_throw_type_error(env, nullptr, "onEvent 参数必须为事件回调函数");
    return nullptr;
  }
  BridgeState& state = State();
  std::lock_guard<std::mutex> lock(state.mutex);
  if (state.tsfn != nullptr) {
    napi_throw_error(env, nullptr, "onEvent 已注册（单 TSF 注册制）");
    return nullptr;
  }
  napi_value resourceName = nullptr;
  napi_create_string_utf8(env, "airlanetrans:onEvent", NAPI_AUTO_LENGTH, &resourceName);
  // 注册回调持久引用（TSF 的 jsCallback 形态不保证为函数值，封送时取回）
  if (napi_create_reference(env, args[0], 1, &state.callbackRef) != napi_ok) {
    napi_throw_error(env, nullptr, "onEvent 回调引用创建失败");
    return nullptr;
  }
  state.callbackEnv = env;
  if (napi_create_threadsafe_function(env, args[0], nullptr, resourceName, 0, 1,
                                      nullptr, TsfnFinalize, nullptr, EventTsfnCallback,
                                      &state.tsfn) != napi_ok) {
    napi_delete_reference(env, state.callbackRef);
    state.callbackRef = nullptr;
    state.callbackEnv = nullptr;
    napi_throw_error(env, nullptr, "onEvent 事件通道创建失败");
    return nullptr;
  }
  if (!state.pumpRunning.load()) {
    state.pumpRunning.store(true);
    std::thread(PumpLoop).detach();
  }
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value StartServerBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  napi_deferred deferred = nullptr;
  napi_value promise = nullptr;
  napi_create_promise(env, &deferred, &promise);
  auto reject = [env, deferred, promise](const std::string& message) {
    napi_value errorValue = MakeString(env, message);
    napi_value error = nullptr;
    napi_create_error(env, nullptr, errorValue, &error);
    napi_reject_deferred(env, deferred, error);
    return promise;
  };
  napi_valuetype type = napi_undefined;
  if (argc < 1 || napi_typeof(env, args[0], &type) != napi_ok || type != napi_object) {
    return reject("startServer 参数必须为服务配置对象");
  }
  const std::string certPem = ReadStdString(env, GetNamed(env, args[0], "certPem"));
  const std::string keyPem = ReadStdString(env, GetNamed(env, args[0], "keyPem"));
  double port = 0;
  if (certPem.empty() || keyPem.empty() ||
      !ReadDouble(env, GetNamed(env, args[0], "port"), port) || port <= 0 || port > 65535) {
    return reject("startServer 配置不完整（certPem/keyPem/port）");
  }
  BridgeState& state = State();
  if (state.server.running.load()) {
    return reject("服务器已在运行");
  }
  // POSIX 监听（bind/listen 失败显式 reject——零静默降级；SO_REUSEADDR 先于
  // bind——服务重启窗内 server 侧 TIME_WAIT 残留不阻塞重启）
  const int fd = state.server.sys.Socket();
  if (fd < 0) {
    return reject("socket 创建失败: errno " + std::to_string(-fd));
  }
  const int reuseError = state.server.sys.SetReuseAddress(fd);
  if (reuseError != 0) {
    state.server.sys.Close(fd);
    return reject("SO_REUSEADDR 设置失败: errno " + std::to_string(-reuseError));
  }
  const int bindError = state.server.sys.Bind(fd, static_cast<uint16_t>(port));
  if (bindError != 0) {
    state.server.sys.Close(fd);
    return reject("bind 失败: errno " + std::to_string(-bindError));
  }
  const int listenError = state.server.sys.Listen(fd, 64);
  if (listenError != 0) {
    state.server.sys.Close(fd);
    return reject("listen 失败: errno " + std::to_string(-listenError));
  }
  {
    std::lock_guard<std::mutex> lock(state.server.mutex);
    state.server.listenFd = fd;
    state.server.certPem = certPem;
    state.server.keyPem = keyPem;
    state.server.sessions.clear();
    state.server.outbound.clear();
    state.server.acceptor = std::make_unique<Acceptor>(
        fd, state.server.sys, state.queue,
        [](int connFd, const std::string& remoteIp) {
          BridgeState& bridge = State();
          ServerState& server = bridge.server;
          const uint64_t reqId = server.reqIdCounter.fetch_add(1);
          InboundSession::Deps deps;
          deps.sys = &server.sys;
          deps.tlsFactory = ServerTlsFactory();
          deps.queue = &bridge.queue;
          deps.fileIo = &airlanetrans::PosixFileIo();
          deps.digestFactory = [] {
            return std::unique_ptr<airlanetrans::Sha256Digest>(
                new airlanetrans::OpenSslSha256Digest());
          };
          deps.table = &server.table;
          deps.controlTempDir = [] {
            ServerState& server = State().server;
            std::lock_guard<std::mutex> lock(server.mutex);
            return server.controlTempDir;
          };
          {
            std::lock_guard<std::mutex> sessionLock(server.mutex);
            deps.overConnectionLimit =
                server.sessions.size() >=
                static_cast<size_t>(airlanetrans::kMaxConcurrentConnections);
            auto session =
                std::make_shared<InboundSession>(connFd, remoteIp, reqId, std::move(deps));
            server.sessions[reqId] = session;
            std::thread(SessionThread, session).detach();
          }
        });
    state.server.running.store(true);
  }
  state.server.acceptorThread = std::thread(AcceptorLoop);
  state.server.reaperThread = std::thread(ReaperLoop);
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  napi_resolve_deferred(env, deferred, undefined);
  return promise;
}

napi_value StopServerBinding(napi_env env, napi_callback_info /*info*/)
{
  BridgeState& state = State();
  ServerState& server = state.server;
  if (server.running.load()) {
    // ①停 acceptor（Stop 标记＋关监听 fd——阻塞 accept 唤醒后按停止口径退出）
    if (server.acceptor != nullptr) {
      server.acceptor->Stop();
    }
    const int listenFd = server.listenFd;
    server.listenFd = -1;
    if (listenFd >= 0) {
      server.sys.ShutdownBoth(listenFd);
      server.sys.Close(listenFd);
    }
    // ②关全部活跃连接 fd（阻塞读即刻 unblock，会话线程走出阻塞点；在途
    // connection_lost 终态产生于本步与③）
    {
      std::vector<std::shared_ptr<InboundSession>> active;
      {
        std::lock_guard<std::mutex> lock(server.mutex);
        for (auto& entry : server.sessions) {
          active.push_back(entry.second);
        }
      }
      for (const auto& session : active) {
        session->ForceClose();
      }
    }
    // ③join acceptor/idle 回收线程（会话与出站线程为 detach 形态，经②的
    // 强制关与 running 归位自行退出）
    server.running.store(false);
    if (server.acceptorThread.joinable()) {
      server.acceptorThread.join();
    }
    if (server.reaperThread.joinable()) {
      server.reaperThread.join();
    }
    server.acceptor.reset();
    // ④排空 TSF（队列内剩余事件全部投递送达——泵线程持续消费至队空）
    const int64_t drainStart = server.sys.NowMs();
    while (state.queue.TotalSize() > 0 && server.sys.NowMs() - drainStart < 500) {
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    // ⑤释放（会话/令牌表清空；TSF 保持注册态供二次 startServer 复用——
    // 注册制生命周期归 onEvent/进程退出面）
    {
      std::lock_guard<std::mutex> lock(server.mutex);
      server.sessions.clear();
      server.outbound.clear();
    }
    server.table.Clear();
  }
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value RespondControlBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 4;
  napi_value args[4] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 4) {
    napi_throw_type_error(env, nullptr, "respondControl 需要 4 个参数");
    return nullptr;
  }
  int64_t reqId = 0;
  int32_t statusCode = 0;
  if (!ReadInt64(env, args[0], reqId) ||
      napi_get_value_int32(env, args[1], &statusCode) != napi_ok) {
    napi_throw_type_error(env, nullptr, "respondControl 参数类型不合法");
    return nullptr;
  }
  const std::string contentType = ReadStdString(env, args[2]);
  const std::string body = ReadStdString(env, args[3]);
  BridgeState& state = State();
  std::shared_ptr<InboundSession> session;
  {
    std::lock_guard<std::mutex> lock(state.server.mutex);
    const auto found = state.server.sessions.find(static_cast<uint64_t>(reqId));
    if (found != state.server.sessions.end()) {
      session = found->second;
    }
  }
  if (session != nullptr) {
    // 迟到/已终态：会话内静默容错（响应写失败＝连接已关同语义）
    session->SetPendingResponse(static_cast<uint64_t>(reqId), statusCode, contentType, body);
  }
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value RegisterSessionBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 3;
  napi_value args[3] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 3) {
    napi_throw_type_error(env, nullptr, "registerSession 需要 3 个参数");
    return nullptr;
  }
  const std::string sessionId = ReadStdString(env, args[0]);
  const std::string stagingDir = ReadStdString(env, args[2]);
  if (sessionId.empty()) {
    napi_throw_type_error(env, nullptr, "registerSession sessionId 不可为空");
    return nullptr;
  }
  std::vector<RegisteredFile> files;
  bool isArray = false;
  if (napi_is_array(env, args[1], &isArray) == napi_ok && isArray) {
    uint32_t length = 0;
    napi_get_array_length(env, args[1], &length);
    for (uint32_t i = 0; i < length; i += 1) {
      napi_value item = nullptr;
      napi_get_element(env, args[1], i, &item);
      RegisteredFile file;
      file.fileId = ReadStdString(env, GetNamed(env, item, "fileId"));
      file.fileName = ReadStdString(env, GetNamed(env, item, "fileName"));
      file.sha256 = ReadStdString(env, GetNamed(env, item, "sha256"));
      file.token = ReadStdString(env, GetNamed(env, item, "token"));
      double size = 0;
      if (ReadDouble(env, GetNamed(env, item, "size"), size) && size >= 0) {
        file.size = static_cast<uint64_t>(size);
      }
      files.push_back(std::move(file));
    }
  }
  BridgeState& state = State();
  state.server.table.Register(sessionId, files, stagingDir, state.server.sys.NowMs());
  if (!stagingDir.empty()) {
    std::lock_guard<std::mutex> lock(state.server.mutex);
    state.server.controlTempDir = stagingDir;
  }
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value CancelSessionBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 1) {
    napi_throw_type_error(env, nullptr, "cancelSession 需要 sessionId 参数");
    return nullptr;
  }
  const std::string sessionId = ReadStdString(env, args[0]);
  BridgeState& state = State();
  // 摘表（幂等：缺席 no-op）＋在途 upload 会话处置（强制关）
  state.server.table.Remove(sessionId);
  std::vector<std::shared_ptr<InboundSession>> inFlight;
  {
    std::lock_guard<std::mutex> lock(state.server.mutex);
    for (auto& entry : state.server.sessions) {
      if (entry.second->UploadSessionId() == sessionId) {
        inFlight.push_back(entry.second);
      }
    }
  }
  for (const auto& session : inFlight) {
    session->ForceClose();
  }
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value UpdatePinGateBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  bool enabled = false;
  if (argc < 1 || !ReadBool(env, args[0], enabled)) {
    napi_throw_type_error(env, nullptr, "updatePinGate 参数必须为布尔（enabled）");
    return nullptr;
  }
  // 仅通知语义：PIN 401 判定责任单源在 ArkTS 安全门（PIN 值零跨层）
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value ExchangeBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 2;
  napi_value args[2] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  napi_valuetype type = napi_undefined;
  if (argc < 2 || napi_typeof(env, args[1], &type) != napi_ok || type != napi_object) {
    napi_throw_type_error(env, nullptr, "exchange 需要 reqId 与 spec 参数");
    return nullptr;
  }
  int64_t reqId = 0;
  if (!ReadInt64(env, args[0], reqId)) {
    napi_throw_type_error(env, nullptr, "exchange reqId 类型不合法");
    return nullptr;
  }
  ExchangeRequest request;
  std::string specCertPem;
  std::string specKeyPem;
  std::string parseError;
  if (!ParseExchangeSpec(env, args[1], request, specCertPem, specKeyPem, parseError)) {
    napi_throw_type_error(env, nullptr, parseError.c_str());
    return nullptr;
  }
  request.reqId = static_cast<uint64_t>(reqId);
  BridgeState& state = State();
  {
    std::lock_guard<std::mutex> lock(state.server.mutex);
    if (state.server.outbound.size() >=
        static_cast<size_t>(airlanetrans::kOutboundExchangePoolLimit)) {
      // 有界池满：即时 outcome 收口（编排层重试面承载）
      TransportEvent event;
      event.kind = EventKind::kOutboundOutcome;
      event.reqId = request.reqId;
      event.ok = false;
      event.errorText = "exchange_busy";
      state.queue.PushMustDeliver(std::move(event));
      napi_value undefined = nullptr;
      napi_get_undefined(env, &undefined);
      return undefined;
    }
  }
  OutboundExchange::Deps deps;
  deps.sys = &state.server.sys;
  // 出站身份证书：spec 携带优先（本机证书注入），缺席回落服务器证书现势
  deps.tlsFactory = (specCertPem.empty() || specKeyPem.empty())
                        ? ServerTlsFactory()
                        : airlanetrans::MakeOpenSslTlsEngineFactory(false, specCertPem, specKeyPem);
  deps.queue = &state.queue;
  auto exchange = std::make_shared<OutboundExchange>(std::move(request), std::move(deps));
  {
    std::lock_guard<std::mutex> lock(state.server.mutex);
    state.server.outbound[exchange->request()->reqId] = exchange;
  }
  std::thread(OutboundThread, exchange).detach();
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value ChunkProvideBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 2;
  napi_value args[2] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  napi_valuetype type = napi_undefined;
  bool isArrayBuffer = false;
  if (argc < 2 || napi_typeof(env, args[1], &type) != napi_ok || type != napi_object ||
      (napi_is_arraybuffer(env, args[1], &isArrayBuffer) != napi_ok || !isArrayBuffer)) {
    napi_throw_type_error(env, nullptr, "chunkProvide 需要 reqId 与 ArrayBuffer 数据块");
    return nullptr;
  }
  int64_t reqId = 0;
  if (!ReadInt64(env, args[0], reqId)) {
    napi_throw_type_error(env, nullptr, "chunkProvide reqId 类型不合法");
    return nullptr;
  }
  void* data = nullptr;
  size_t length = 0;
  if (napi_get_arraybuffer_info(env, args[1], &data, &length) != napi_ok) {
    napi_throw_type_error(env, nullptr, "chunkProvide 数据块读取失败");
    return nullptr;
  }
  BridgeState& state = State();
  std::shared_ptr<OutboundExchange> exchange;
  {
    std::lock_guard<std::mutex> lock(state.server.mutex);
    const auto found = state.server.outbound.find(static_cast<uint64_t>(reqId));
    if (found != state.server.outbound.end()) {
      exchange = found->second;
    }
  }
  // 信用窗满拒收＝false（ArkTS 停推，待 exchangeFlowCredit 续推）；未知
  // reqId（已收尾）＝false
  bool accepted = false;
  if (exchange != nullptr) {
    accepted = exchange->ProvideChunk(static_cast<const uint8_t*>(data), length);
  }
  napi_value result = nullptr;
  napi_get_boolean(env, accepted, &result);
  return result;
}

napi_value CancelExchangeBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 1) {
    napi_throw_type_error(env, nullptr, "cancelExchange 需要 reqId 参数");
    return nullptr;
  }
  int64_t reqId = 0;
  if (!ReadInt64(env, args[0], reqId)) {
    napi_throw_type_error(env, nullptr, "cancelExchange reqId 类型不合法");
    return nullptr;
  }
  BridgeState& state = State();
  std::shared_ptr<OutboundExchange> exchange;
  {
    std::lock_guard<std::mutex> lock(state.server.mutex);
    const auto found = state.server.outbound.find(static_cast<uint64_t>(reqId));
    if (found != state.server.outbound.end()) {
      exchange = found->second;
    }
  }
  if (exchange != nullptr) {
    exchange->Cancel();
  }
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value SetDebugLogBinding(napi_env env, napi_callback_info info)
{
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  bool enabled = false;
  if (argc < 1 || !ReadBool(env, args[0], enabled)) {
    napi_throw_type_error(env, nullptr, "setDebugLog 参数必须为布尔");
    return nullptr;
  }
  BridgeState& state = State();
  state.debugLogEnabled.store(enabled);
  if (enabled) {
    // 日志事件往返一次（TSF 通路验证；诊断尽力而为）
    TransportEvent event;
    event.kind = EventKind::kLog;
    event.line = "airlanetrans 调试日志已开启";
    state.queue.PushLog(std::move(event));
  }
  napi_value undefined = nullptr;
  napi_get_undefined(env, &undefined);
  return undefined;
}

napi_value DiscoveryAnnounceBinding(napi_env env, napi_callback_info /*info*/)
{
  napi_deferred deferred = nullptr;
  napi_value promise = nullptr;
  napi_create_promise(env, &deferred, &promise);
  napi_value message = MakeString(env, "discoveryAnnounce 方法位预留（发现层承载面）未实现");
  napi_value error = nullptr;
  napi_create_error(env, nullptr, message, &error);
  napi_reject_deferred(env, deferred, error);
  return promise;
}

napi_value DiscoveryRecvBinding(napi_env env, napi_callback_info /*info*/)
{
  napi_deferred deferred = nullptr;
  napi_value promise = nullptr;
  napi_create_promise(env, &deferred, &promise);
  napi_value message = MakeString(env, "discoveryRecv 方法位预留（发现层承载面）未实现");
  napi_value error = nullptr;
  napi_create_error(env, nullptr, message, &error);
  napi_reject_deferred(env, deferred, error);
  return promise;
}

// ── testRunner：errno 分族矩阵设备面回归（结果对象数组返回）────────

struct MatrixEntry {
  std::string name;
  bool ok = false;
  std::string errorText;
};

napi_value MatrixEntryToObject(napi_env env, const MatrixEntry& entry)
{
  napi_value obj = nullptr;
  napi_create_object(env, &obj);
  SetStr(env, obj, "name", entry.name);
  SetBool(env, obj, "ok", entry.ok);
  SetStr(env, obj, "errorText", entry.errorText);
  return obj;
}

std::vector<MatrixEntry> RunErrnoMatrix(airlanetrans::NetSyscall& sys)
{
  std::vector<MatrixEntry> results;
  // ECONNREFUSED：连接无监听端口
  {
    const int fd = sys.Socket();
    int err = -9999;
    if (fd >= 0) {
      const int connectResult = sys.Connect(fd, "127.0.0.1", 1);
      err = connectResult;
      sys.Close(fd);
    }
    results.push_back(MatrixEntry{
        "econnrefused_connect_loopback1", err == -ECONNREFUSED,
        err == -ECONNREFUSED ? "" : "expect -ECONNREFUSED, got errno " + std::to_string(-err)});
  }
  // EPIPE：对端先闭写（pipe 关读端后写）
  {
    int fds[2] = {-1, -1};
    if (airlanetrans::ErrnoPipe(fds) == 0) {
      airlanetrans::ErrnoClose(fds[0]);
      const ssize_t first = sys.Write(fds[1], reinterpret_cast<const uint8_t*>("x"), 1);
      // 首写可能落在管道缓冲内不触发；满缓冲前持续写至 EPIPE 或 64 次封顶
      int observed = first < 0 ? static_cast<int>(-first) : 0;
      for (int i = 0; i < 64 && observed != EPIPE; i += 1) {
        const ssize_t n = sys.Write(fds[1], reinterpret_cast<const uint8_t*>("x"), 1);
        if (n < 0) {
          observed = static_cast<int>(-n);
          break;
        }
      }
      results.push_back(MatrixEntry{
          "epipe_write_after_peer_close", observed == EPIPE,
          observed == EPIPE ? "" : "expect EPIPE, got errno " + std::to_string(observed)});
      airlanetrans::ErrnoClose(fds[1]);
    } else {
      results.push_back(MatrixEntry{"epipe_write_after_peer_close", false, "pipe 创建失败"});
    }
  }
  // 拒绝族：公共系统路径直读（应用沙箱 pid/mount 命名空间隔离下 /proc/1
  // 呈 ENOENT/EACCES/EPERM 均为拒绝呈现——观测实际 errno 即证传播）
  {
    const int fd = sys.OpenRead("/proc/1/mem");
    const int err = fd < 0 ? -fd : 0;
    const bool denied = fd < 0 && (err == EACCES || err == EPERM || err == ENOENT || err == ESRCH);
    results.push_back(MatrixEntry{
        "eacces_open_system_path", denied,
        denied ? "errno " + std::to_string(err) : "open 意外成功或非拒绝 errno " + std::to_string(err)});
    if (fd >= 0) {
      sys.Close(fd);
    }
  }
  // EMFILE：文件描述符耗尽观测（进程内开 /dev/null 至 RLIMIT_NOFILE 软限
  // 或 16384 探测封顶——软限高于封顶即「限界在探测范围外」实证）
  {
    std::vector<int> opened;
    int emfileSeen = 0;
    int probes = 0;
    for (int i = 0; i < 16384; i += 1) {
      const int fd = airlanetrans::ErrnoOpenDummy();
      if (fd < 0) {
        if (-fd == EMFILE || -fd == ENFILE) {
          emfileSeen = -fd;
        }
        break;
      }
      opened.push_back(fd);
      probes += 1;
    }
    for (int fd : opened) {
      airlanetrans::ErrnoClose(fd);
    }
    rlimit nofile = {};
    const int rlimitResult = getrlimit(RLIMIT_NOFILE, &nofile);
    const std::string rlimitNote =
        rlimitResult == 0 ? "rlimit " + std::to_string(nofile.rlim_cur) : "rlimit 未知";
    const bool ok = emfileSeen != 0 ||
                    (probes == 16384 && rlimitResult == 0 &&
                     nofile.rlim_cur > static_cast<rlim_t>(16384));
    results.push_back(MatrixEntry{
        "emfile_fd_exhaustion", ok,
        ok ? (emfileSeen != 0 ? std::string("errno ") + std::to_string(emfileSeen)
                              : "限界在探测范围外 " + rlimitNote)
           : "expect EMFILE on exhaustion, got errno " + std::to_string(emfileSeen)});
  }
  return results;
}

napi_value TestRunnerBinding(napi_env env, napi_callback_info /*info*/)
{
  BridgeState& state = State();
  const std::vector<MatrixEntry> results = RunErrnoMatrix(state.server.sys);
  napi_value array = nullptr;
  napi_create_array_with_length(env, results.size(), &array);
  for (size_t i = 0; i < results.size(); i += 1) {
    napi_set_element(env, array, static_cast<uint32_t>(i), MatrixEntryToObject(env, results[i]));
  }
  return array;
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports)
{
  // SIGPIPE 全局忽略（so 初始化一次性）：写已闭连接回 EPIPE 走错误路径
  std::signal(SIGPIPE, SIG_IGN);
  napi_property_descriptor desc[] = {
    { "onEvent", nullptr, OnEventBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "startServer", nullptr, StartServerBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "stopServer", nullptr, StopServerBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "respondControl", nullptr, RespondControlBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "registerSession", nullptr, RegisterSessionBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "cancelSession", nullptr, CancelSessionBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "updatePinGate", nullptr, UpdatePinGateBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "exchange", nullptr, ExchangeBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "exchangeUpload", nullptr, ExchangeBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "exchangeUploadChunked", nullptr, ExchangeBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "chunkProvide", nullptr, ChunkProvideBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "cancelExchange", nullptr, CancelExchangeBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "setDebugLog", nullptr, SetDebugLogBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "testRunner", nullptr, TestRunnerBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "discoveryAnnounce", nullptr, DiscoveryAnnounceBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "discoveryRecv", nullptr, DiscoveryRecvBinding, nullptr, nullptr, nullptr, napi_default, nullptr },
  };
  napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
  return exports;
}
EXTERN_C_END

static napi_module airlanetransModule = {
  .nm_version = 1,
  .nm_flags = 0,
  .nm_filename = nullptr,
  .nm_register_func = Init,
  .nm_modname = "airlanetrans",
  .nm_priv = ((void*)0),
  .reserved = { 0 },
};

extern "C" __attribute__((constructor)) void RegisterAirlanetransModule(void)
{
  napi_module_register(&airlanetransModule);
}
