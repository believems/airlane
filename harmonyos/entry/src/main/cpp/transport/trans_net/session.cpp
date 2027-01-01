#include "session.h"

#include <algorithm>
#include <cerrno>
#include <chrono>

#include "keepalive.h"
#include "trans_core/limits.h"

namespace airlanetrans {

namespace {

const char* kTextPlain = "text/plain; charset=utf-8";
const char* kV2UploadPrefix = "/api/localsend/v2/upload";
const char* kV2PrepareUploadPrefix = "/api/localsend/v2/prepare-upload";
/** 收口关闭握手的写超时上界（对端停止读取时 close_notify 不致阻塞会话线程）。 */
constexpr int64_t kCloseHandshakeTimeoutMs = 1000;

const char* HttpStatusText(int status) {
  switch (status) {
    case 200: return "OK";
    case 204: return "No Content";
    case 400: return "Bad Request";
    case 401: return "Unauthorized";
    case 403: return "Forbidden";
    case 404: return "Not Found";
    case 409: return "Conflict";
    case 422: return "Unprocessable Entity";
    case 429: return "Too Many Requests";
    case 500: return "Internal Server Error";
    default: return "Unknown";
  }
}

int HexValue(char ch) {
  if (ch >= '0' && ch <= '9') return ch - '0';
  if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
  if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
  return -1;
}

/** 百分号解码（非法转义保留原值——路由层按值匹配不因此崩）。 */
std::string PercentDecode(const std::string& text) {
  std::string out;
  out.reserve(text.size());
  for (size_t i = 0; i < text.size(); i += 1) {
    if (text[i] == '%' && i + 2 < text.size()) {
      const int hi = HexValue(text[i + 1]);
      const int lo = HexValue(text[i + 2]);
      if (hi >= 0 && lo >= 0) {
        out.push_back(static_cast<char>(hi * 16 + lo));
        i += 2;
        continue;
      }
    }
    out.push_back(text[i]);
  }
  return out;
}

/** query 参数提取（大小写敏感键匹配，与路由层键名口径一致）。 */
std::string QueryParam(const std::string& path, const std::string& key) {
  const size_t q = path.find('?');
  if (q == std::string::npos) {
    return std::string();
  }
  const std::string query = path.substr(q + 1);
  size_t pos = 0;
  while (pos <= query.size()) {
    const size_t amp = query.find('&', pos);
    const std::string pair = amp == std::string::npos ? query.substr(pos)
                                                      : query.substr(pos, amp - pos);
    const size_t eq = pair.find('=');
    if (eq != std::string::npos && pair.substr(0, eq) == key) {
      return PercentDecode(pair.substr(eq + 1));
    }
    if (amp == std::string::npos) {
      break;
    }
    pos = amp + 1;
  }
  return std::string();
}

} // namespace

bool NetSyscall::IsTransientError(int err) {
  return err == EINTR;
}

bool NetSyscall::IsTimeoutError(int err) {
  return err == EAGAIN || err == EWOULDBLOCK;
}

// ── SessionTable ───────────────────────────────────────────────

void SessionTable::Register(const std::string& sessionId, const std::vector<RegisteredFile>& files,
                            const std::string& stagingDir, int64_t nowMs) {
  std::lock_guard<std::mutex> lock(mutex_);
  RegisteredSession entry;
  entry.files = files;
  entry.stagingDir = stagingDir;
  entry.lastActivityAtMs = nowMs;
  sessions_[sessionId] = std::move(entry);
}

void SessionTable::Remove(const std::string& sessionId) {
  std::lock_guard<std::mutex> lock(mutex_);
  sessions_.erase(sessionId);
}

bool SessionTable::Has(const std::string& sessionId) const {
  std::lock_guard<std::mutex> lock(mutex_);
  return sessions_.count(sessionId) > 0;
}

bool SessionTable::FindFileByToken(const std::string& sessionId, const std::string& fileId,
                                   const std::string& token, RegisteredFile& out) const {
  std::lock_guard<std::mutex> lock(mutex_);
  const auto found = sessions_.find(sessionId);
  if (found == sessions_.end()) {
    return false;
  }
  for (const RegisteredFile& file : found->second.files) {
    if (file.fileId == fileId && file.token == token) {
      out = file;
      return true;
    }
  }
  return false;
}

bool SessionTable::FindFileMeta(const std::string& sessionId, const std::string& fileId,
                                RegisteredFile& out) const {
  std::lock_guard<std::mutex> lock(mutex_);
  const auto found = sessions_.find(sessionId);
  if (found == sessions_.end()) {
    return false;
  }
  for (const RegisteredFile& file : found->second.files) {
    if (file.fileId == fileId) {
      out = file;
      return true;
    }
  }
  return false;
}

std::string SessionTable::StagingDirOf(const std::string& sessionId) const {
  std::lock_guard<std::mutex> lock(mutex_);
  const auto found = sessions_.find(sessionId);
  return found == sessions_.end() ? std::string() : found->second.stagingDir;
}

void SessionTable::Touch(const std::string& sessionId, int64_t nowMs) {
  std::lock_guard<std::mutex> lock(mutex_);
  const auto found = sessions_.find(sessionId);
  if (found != sessions_.end()) {
    found->second.lastActivityAtMs = nowMs;
  }
}

std::vector<std::string> SessionTable::CollectIdle(int64_t nowMs, int64_t idleTimeoutMs) {
  std::lock_guard<std::mutex> lock(mutex_);
  std::vector<std::string> expired;
  for (auto it = sessions_.begin(); it != sessions_.end();) {
    if (nowMs - it->second.lastActivityAtMs >= idleTimeoutMs) {
      expired.push_back(it->first);
      it = sessions_.erase(it);
    } else {
      ++it;
    }
  }
  return expired;
}

void SessionTable::Clear() {
  std::lock_guard<std::mutex> lock(mutex_);
  sessions_.clear();
}

size_t SessionTable::Size() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return sessions_.size();
}

// ── 终态通知映射 ────────────────────────────────────────────────

UploadNotice UploadNoticeOf(const UploadStreamResult& result) {
  if (result.outcome == UploadStreamResult::Outcome::kCompleted && result.hasStaging &&
      result.staging.sha256Matched) {
    return UploadNotice{204, std::string()};
  }
  if (result.outcome == UploadStreamResult::Outcome::kCompleted) {
    return UploadNotice{422, "sha256_mismatch"};
  }
  if (result.outcome == UploadStreamResult::Outcome::kOversize) {
    return UploadNotice{400, "upload_oversize"};
  }
  return UploadNotice{500, result.errorText.empty() ? "settle_error" : result.errorText};
}

// ── HTTP 响应构造 ────────────────────────────────────────────────

std::string BuildHttpResponseString(int statusCode, const std::string& contentType,
                                    const std::string& body) {
  const std::string statusLine =
      "HTTP/1.1 " + std::to_string(statusCode) + " " + HttpStatusText(statusCode) + "\r\n";
  const std::string headers =
      "Content-Type: " + contentType + "\r\n" +
      "Content-Length: " + std::to_string(body.size()) + "\r\n" +
      "Connection: close\r\n\r\n";
  return statusLine + headers + body;
}

// ── InboundSession ─────────────────────────────────────────────

InboundSession::InboundSession(int fd, std::string remoteIp, uint64_t reqId, Deps deps)
    : fd_(fd), remoteIp_(std::move(remoteIp)), nextReqId_(reqId), deps_(std::move(deps)) {}

InboundSession::~InboundSession() {
  Finish();
}

void InboundSession::Run() {
  // 会话线程顶层兜底：设备面 Run 由 detach 线程承载，逃逸异常即进程终止——
  // 连接处理中的任何异常都按会话失败收口，Run 不向外抛
  try {
    ServeConnection();
  } catch (const std::exception& err) {
    FailSession(err.what());
  } catch (...) {
    FailSession("未知异常");
  }
}

void InboundSession::ServeConnection() {
  sessionStartMs_ = deps_.sys->NowMs();
  tls_ = deps_.tlsFactory();
  if (tls_->ServerHandshake(fd_) != 0) {
    LogHandshakeFailure(*tls_);
    Finish();
    return;
  }
  if (deps_.overConnectionLimit) {
    // 连接限额闸：超限回 429 并关（协议族内状态码）
    WriteResponse(429, kTextPlain, std::string());
    Finish();
    return;
  }
  ApplyKeepalive(*deps_.sys, fd_);
  deps_.sys->SetReadTimeoutMs(fd_, kControlHeaderTimeoutMs);
  ReadLoop();
  Finish();
}

void InboundSession::FailSession(const std::string& detail) {
  // 在途 upload：残件清理＋error 终态（会话在表才发事件——已摘表会话的终态
  // 由摘方面唯一发，与断连终态同闸）
  const bool reportUpload = !uploadSettledWritten_ && !uploadSessionId_.empty() &&
                            deps_.table != nullptr && deps_.table->Has(uploadSessionId_);
  uploadSettledWritten_ = true;
  if (uploadStream_) {
    uploadStream_->Abort();
  }
  if (deps_.queue != nullptr) {
    if (reportUpload) {
      TransportEvent settled;
      settled.kind = EventKind::kUploadSettled;
      settled.sessionId = uploadSessionId_;
      settled.fileId = uploadFileId_;
      settled.outcome = "error";
      settled.statusCode = 500;
      settled.reason = "settle_error";
      deps_.queue->PushMustDeliver(std::move(settled));
    }
    TransportEvent log;
    log.kind = EventKind::kLog;
    log.line = "入站会话异常 " + remoteIp_ + "：" + detail;
    deps_.queue->PushLog(std::move(log));
  }
  if (tls_ != nullptr) {
    WriteResponse(500, kTextPlain, std::string());
  }
  Finish();
}

void InboundSession::AbortUploadStream() {
  if (uploadStream_ && !uploadSettledWritten_) {
    uploadStream_->Abort();
    uploadSettledWritten_ = true;
  }
}

void InboundSession::SetPendingResponse(uint64_t reqId, int statusCode,
                                        const std::string& contentType, const std::string& body) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (finished_) {
      // 迟到回传静默容错（决策已收口/连接已终态）
      return;
    }
    pendingResponse_ = PendingResponse{reqId, statusCode, contentType, body};
    hasPendingResponse_ = true;
  }
  responseCond_.notify_all();
}

void InboundSession::ForceClose() {
  forcedClosed_.store(true);
  {
    std::lock_guard<std::mutex> lock(mutex_);
    responseCond_.notify_all();
  }
  // shutdown 唤醒阻塞读写（对阻塞读/写都即时返回）；fd 不在此处关闭（会话线程
  // 可能仍在 TLS 读写下）：移交会话线程的 Finish 统一收口
  const int fd = fd_.exchange(-1);
  if (fd >= 0) {
    deps_.sys->ShutdownBoth(fd);
    forcedFd_.store(fd);
  }
  if (uploadStream_ && !uploadSettledWritten_) {
    uploadStream_->Abort();
  }
}

void InboundSession::ReadLoop() {
  std::vector<uint8_t> buf(64 * 1024);
  while (!finished_ && !forcedClosed_.load()) {
    const ssize_t n = tls_->TlsRead(buf.data(), buf.size());
    if (n > 0) {
      const RequestFramer::Status status = framer_.Feed(
          buf.data(), static_cast<size_t>(n),
          [this](const uint8_t* data, size_t length) { OnBodyBytes(data, length); });
      if (HandleFramerStatus(status)) {
        return;
      }
      continue;
    }
    if (n == 0) {
      PeerClosedTerminal();
      return;
    }
    const int err = static_cast<int>(-n);
    if (NetSyscall::IsTransientError(err)) {
      continue;
    }
    if (NetSyscall::IsTimeoutError(err)) {
      if (UploadInFlight()) {
        const int64_t now = deps_.sys->NowMs();
        const bool stalled = !uploadSettledWritten_ &&
                             uploadStream_->BytesWritten() < uploadExpectedSize_ &&
                             (now - uploadStream_->LastActivityAt()) >= kUploadStallFailFastMs;
        if (stalled) {
          StallProbeTerminal();
          return;
        }
        // 未停摆（收尾窗/慢速续传）：连接级 300s 空闲界保底——在途流随断连中止
        if (now - sessionStartMs_ >= kSessionIdleTimeoutMs) {
          AbortUploadStream();
          return;
        }
        continue;
      }
      // 控制面超时：头区 30s 未收齐/body 30s 无新数据→断连（防慢速攻击）
      return;
    }
    PeerClosedTerminal();
    return;
  }
}

void InboundSession::OnBodyBytes(const uint8_t* data, size_t length) {
  // 仅缓冲不分流：同包携入的头+body 场景下，路由决断（RouteHead）发生在
  // 帧状态返回之后——先缓冲，FlushPendingBody 统一分流（不丢不串道）。
  bodyPending_.append(reinterpret_cast<const char*>(data), length);
}

void InboundSession::FlushPendingBody() {
  if (bodyPending_.empty()) {
    return;
  }
  if (uploadStream_) {
    deps_.table->Touch(uploadSessionId_, deps_.sys->NowMs());
    uploadStream_->Feed(reinterpret_cast<const uint8_t*>(bodyPending_.data()),
                        bodyPending_.size());
  } else {
    controlBodyTotal_ += bodyPending_.size();
    controlBody_.append(bodyPending_);
  }
  bodyPending_.clear();
}

bool InboundSession::HandleFramerStatus(RequestFramer::Status status) {
  switch (status) {
    case RequestFramer::Status::kNeedMore:
      // 头区已路由后的增量 body：即时分流（upload 流喂入/控制面收拢）
      if (routed_) {
        FlushPendingBody();
      }
      return false;
    case RequestFramer::Status::kHeadReady:
      RouteHead();
      if (finished_) {
        return true;
      }
      FlushPendingBody();
      if (!UploadInFlight()) {
        deps_.sys->SetReadTimeoutMs(fd_, kControlBodyChunkTimeoutMs);
      }
      return false;
    case RequestFramer::Status::kBodyComplete:
      // 头+满包 body 同 Feed 直达形态：先补路由再分流
      RouteHead();
      FlushPendingBody();
      if (finished_) {
        return true;
      }
      if (UploadInFlight()) {
        // 零长 body：无字节可分流——空喂收尾（Feed 空块即完成判定；中途
        // 截断流空喂为 no-op——written < expected 不收尾）
        if (bodyPending_.empty() && !uploadSettledWritten_) {
          uploadStream_->Feed(nullptr, 0);
        }
        // chunked 终结而流未收满（截断上传）：断连同族终态
        if (!uploadSettledWritten_) {
          PeerClosedTerminal();
        }
        return true;
      }
      EmitRequestAndAwaitResponse();
      return true;
    case RequestFramer::Status::kHeadInvalid:
    case RequestFramer::Status::kBodyOverLimit:
      AbortUploadStream();
      WriteResponse(400, kTextPlain, std::string());
      return true;
    case RequestFramer::Status::kMalformed:
      AbortUploadStream();
      WriteResponse(400, kTextPlain, std::string());
      return true;
  }
  return false;
}

void InboundSession::RouteHead() {
  if (routed_) {
    return;
  }
  routed_ = true;
  const FramedRequestHead& head = framer_.Head();
  const bool uploadRoute = head.method == "POST" && head.path.rfind(kV2UploadPrefix, 0) == 0;
  if (!uploadRoute) {
    return;
  }
  const std::string sessionId = QueryParam(head.path, "sessionId");
  const std::string fileId = QueryParam(head.path, "fileId");
  const std::string token = QueryParam(head.path, "token");
  if (sessionId.empty() || fileId.empty() || token.empty()) {
    WriteResponse(400, kTextPlain, std::string());
    finished_ = true;
    return;
  }
  RegisteredFile meta;
  if (!deps_.table->FindFileByToken(sessionId, fileId, token, meta)) {
    WriteResponse(403, kTextPlain, std::string());
    finished_ = true;
    return;
  }
  // fileName 门卫（深防御档：空/点段/分隔符拒——完整单源 isSafeUploadFileName
  // 在 ArkTS 侧 registerSession 前校验，native 表内仅合法名）
  const std::string& name = meta.fileName;
  if (name.empty() || name == "." || name == ".." || name.find('/') != std::string::npos ||
      name.find('\\') != std::string::npos) {
    WriteResponse(400, kTextPlain, std::string());
    finished_ = true;
    return;
  }
  uploadSessionId_ = sessionId;
  uploadFileId_ = fileId;
  uploadExpectedSize_ = head.chunked ? meta.size
                                     : (head.contentLength < 0 ? 0
                                                               : static_cast<uint64_t>(head.contentLength));
  deps_.table->Touch(sessionId, deps_.sys->NowMs());
  const std::string stagingDir = deps_.table->StagingDirOf(sessionId);
  uploadStream_ = std::make_unique<InboundUploadStream>(
      *deps_.fileIo, deps_.digestFactory, stagingDir, name, meta.sha256, uploadExpectedSize_,
      kHttpBodyLimitBytes,
      [this](const UploadStreamResult& result) { OnUploadSettled(result); },
      [this](int percent) {
        TransportEvent event;
        event.kind = EventKind::kUploadProgress;
        event.sessionId = uploadSessionId_;
        event.fileId = uploadFileId_;
        event.percent = percent;
        deps_.queue->PushProgress(std::move(event));
      },
      [sys = deps_.sys]() { return sys->NowMs(); });
  deps_.sys->SetReadTimeoutMs(fd_, kUploadStallFailFastMs);
}

void InboundSession::EmitRequestAndAwaitResponse() {
  const uint64_t reqId = nextReqId_;
  const FramedRequestHead& head = framer_.Head();
  // request 事件（path 原始未脱敏；submittedPin＝raw query 提取）
  TransportEvent event;
  event.kind = EventKind::kRequest;
  event.reqId = reqId;
  event.method = head.method;
  event.path = head.path;
  event.submittedPin = QueryParam(head.path, "pin");
  event.remoteAddress = remoteIp_;
  if (controlBodyTotal_ > kRequestBodyTextLimitBytes) {
    event.bodyTruncated = true;
    event.bodyText.clear();
    // 超限正文留 staging 临时位（控制面临时目录供给面；无供给位时降级仅标记）
    std::string tempDir;
    if (deps_.controlTempDir) {
      tempDir = deps_.controlTempDir();
    }
    if (!tempDir.empty() && deps_.fileIo != nullptr) {
      try {
        if (!deps_.fileIo->PathExists(tempDir)) {
          deps_.fileIo->MakeDir(tempDir);
        }
        const std::string tempPath =
            tempDir + (tempDir.back() == '/' ? "" : "/") + "req-" + std::to_string(reqId) + ".body";
        const int handle = deps_.fileIo->OpenWrite(tempPath);
        try {
          size_t written = 0;
          while (written < controlBody_.size()) {
            written += deps_.fileIo->WriteRaw(
                handle, reinterpret_cast<const uint8_t*>(controlBody_.data()) + written,
                controlBody_.size() - written);
          }
          deps_.fileIo->Sync(handle);
        } catch (...) {
          // 写/fsync 抛错：句柄关闭＋残件删除（尽力而为），失败照常交给外层收口
          try {
            deps_.fileIo->CloseFd(handle);
          } catch (const std::exception&) {
            // 句柄关闭失败继续删残件
          }
          try {
            deps_.fileIo->Unlink(tempPath);
          } catch (const std::exception&) {
            // 残件删除失败不再上抛
          }
          throw;
        }
        deps_.fileIo->CloseFd(handle);
        event.bodyTextFile = tempPath;
        controlBodyTempPath_ = tempPath;
      } catch (const std::exception&) {
        // 临时位写失败：事件仅携 truncated 标记（调用方按 400 处置）
      }
    }
  } else {
    event.bodyText = controlBody_;
    event.bodyTruncated = false;
  }
  if (!deps_.queue->PushRequest(std::move(event))) {
    // request 队列投满丢件（背压已置、acceptor 已暂停 accept）：不留 300s
    // 空等——一条日志（不带 path——raw query 可携 pin，PIN 零日志）＋429
    // 收口本连接；超限临时位一并清理
    TransportEvent log;
    log.kind = EventKind::kLog;
    log.line = "request 队列投满丢弃 reqId " + std::to_string(reqId) + " " + remoteIp_;
    deps_.queue->PushLog(std::move(log));
    CleanupControlBodyTemp();
    WriteResponse(429, kTextPlain, std::string());
    finished_ = true;
    return;
  }
  controlBody_.clear();
  controlBody_.shrink_to_fit();

  // 等待响应写回：prepare-upload 决策 60s C++ 单源；其余端点 300s 空闲界；
  // 陈旧 reqId 回传（非本请求）丢弃继续等
  const bool decisionBound = head.method == "POST" &&
                             head.path.rfind(kV2PrepareUploadPrefix, 0) == 0;
  const int64_t deadline = deps_.sys->NowMs() +
                           (decisionBound ? kDecisionTimeoutMs : kSessionIdleTimeoutMs);
  std::unique_lock<std::mutex> lock(mutex_);
  while (!forcedClosed_.load() && deps_.sys->NowMs() < deadline) {
    if (hasPendingResponse_ && pendingResponse_.reqId != reqId) {
      hasPendingResponse_ = false;
    }
    if (hasPendingResponse_) {
      break;
    }
    responseCond_.wait_for(lock, std::chrono::milliseconds(50));
  }
  if (hasPendingResponse_ && pendingResponse_.reqId == reqId) {
    PendingResponse response = pendingResponse_;
    hasPendingResponse_ = false;
    lock.unlock();
    WriteResponse(response.statusCode, response.contentType, response.body);
    CleanupControlBodyTemp();
    return;
  }
  if (decisionBound && !forcedClosed_.load()) {
    // 决策超时收口：403＋decisionTimeout 事件。finished 持锁置位——迟到回传
    // 在 SetPendingResponse 入口即拒（静默容错）
    finished_ = true;
    lock.unlock();
    WriteResponse(403, kTextPlain, std::string());
    TransportEvent timeoutEvent;
    timeoutEvent.kind = EventKind::kDecisionTimeout;
    timeoutEvent.reqId = reqId;
    deps_.queue->PushMustDeliver(std::move(timeoutEvent));
    return;
  }
}

void InboundSession::OnUploadSettled(const UploadStreamResult& result) {
  if (uploadSettledWritten_) {
    return;
  }
  uploadSettledWritten_ = true;
  const UploadNotice notice = UploadNoticeOf(result);
  TransportEvent event;
  event.kind = EventKind::kUploadSettled;
  event.sessionId = uploadSessionId_;
  event.fileId = uploadFileId_;
  if (result.outcome == UploadStreamResult::Outcome::kCompleted) {
    event.outcome = "completed";
    event.statusCode = notice.statusCode;
    event.reason = result.hasStaging && result.staging.sha256Matched ? std::string()
                                                                     : "sha256_mismatch";
    if (result.hasStaging) {
      event.finalPath = result.staging.finalPath;
      event.renamed = result.staging.renamed;
      event.sha256Hex = result.staging.sha256Hex;
      event.sha256Matched = result.staging.sha256Matched;
    }
    event.size = uploadExpectedSize_;
  } else if (result.outcome == UploadStreamResult::Outcome::kOversize) {
    event.outcome = "oversize";
    event.statusCode = notice.statusCode;
    event.reason = notice.reason;
  } else {
    event.outcome = "error";
    event.statusCode = notice.statusCode;
    event.reason = notice.reason;
  }
  deps_.queue->PushMustDeliver(std::move(event));
  WriteResponse(notice.statusCode, kTextPlain, std::string());
  finished_ = true;
}

void InboundSession::StallProbeTerminal() {
  uploadSettledWritten_ = true;
  if (uploadStream_) {
    uploadStream_->Abort();
  }
  // 写回即探测：写成功＝upload_stalled；写失败＝connection_lost
  const bool written = WriteResponse(500, kTextPlain, std::string());
  TransportEvent event;
  event.kind = EventKind::kUploadSettled;
  event.sessionId = uploadSessionId_;
  event.fileId = uploadFileId_;
  event.outcome = "error";
  event.statusCode = 500;
  event.reason = written ? "upload_stalled" : "connection_lost";
  deps_.queue->PushMustDeliver(std::move(event));
  finished_ = true;
}

void InboundSession::PeerClosedTerminal() {
  // 断连终态三条件：未收尾＋upload 会话在途＋会话在表（幂等防二次）
  if (uploadSettledWritten_ || uploadSessionId_.empty()) {
    return;
  }
  if (!deps_.table->Has(uploadSessionId_)) {
    // 会话已摘表（cancel/idle 回收先决）：终态由摘方面唯一发，在途流仍中止清残件
    AbortUploadStream();
    return;
  }
  uploadSettledWritten_ = true;
  if (uploadStream_) {
    uploadStream_->Abort();
  }
  TransportEvent event;
  event.kind = EventKind::kUploadSettled;
  event.sessionId = uploadSessionId_;
  event.fileId = uploadFileId_;
  event.outcome = "error";
  event.statusCode = 500;
  event.reason = "connection_lost";
  deps_.queue->PushMustDeliver(std::move(event));
}

bool InboundSession::WriteResponse(int statusCode, const std::string& contentType,
                                   const std::string& body) {
  const std::string response = BuildHttpResponseString(statusCode, contentType, body);
  size_t offset = 0;
  while (offset < response.size()) {
    const ssize_t n = tls_->TlsWrite(reinterpret_cast<const uint8_t*>(response.data()) + offset,
                                     response.size() - offset);
    if (n < 0) {
      const int err = static_cast<int>(-n);
      if (err == EPIPE || err == ECONNRESET) {
        // 对端先闭守卫：静默容错（响应无意义跳过）
        return false;
      }
      if (NetSyscall::IsTransientError(err)) {
        continue;
      }
      return false;
    }
    offset += static_cast<size_t>(n);
  }
  return true;
}

void InboundSession::LogHandshakeFailure(const TlsEngine& tls) {
  if (deps_.queue == nullptr) {
    return;
  }
  // 入站握手失败只留一条日志（库错误文本＋来源地址）：不进协议事件流、不判引擎致命
  const std::string libraryText = tls.HandshakeErrorText();
  TransportEvent event;
  event.kind = EventKind::kLog;
  event.line = "入站 TLS 握手失败 " + remoteIp_ + (libraryText.empty() ? std::string() : "：" + libraryText);
  deps_.queue->PushLog(std::move(event));
}

void InboundSession::CleanupControlBodyTemp() {
  // 超限正文临时位清理（消费面不读该文件——响应写回/收口即删；幂等尽力而为）
  if (controlBodyTempPath_.empty() || deps_.fileIo == nullptr) {
    controlBodyTempPath_.clear();
    return;
  }
  try {
    if (deps_.fileIo->PathExists(controlBodyTempPath_)) {
      deps_.fileIo->Unlink(controlBodyTempPath_);
    }
  } catch (const std::exception&) {
    // 残件删除失败不再上抛（清理尽力而为）
  }
  controlBodyTempPath_.clear();
}

void InboundSession::Finish() {
  // 收口幂等（exchange -1；各终态路径与析构共用）：重复调用空操作
  finished_ = true;
  CleanupControlBodyTemp();
  const int fd = fd_.exchange(-1);
  const int forcedFd = forcedFd_.exchange(-1);
  if (fd < 0 && forcedFd < 0) {
    return;
  }
  const int owned = forcedFd >= 0 ? forcedFd : fd;
  // TLS 关闭握手在前（close_notify 写在本连接仍持有的 socket 上；强制关闭的 socket
  // 已 shutdown，写入即失败、无字节发出），socket 关闭在后——此后不再对 TLS 对象做任何写
  if (tls_) {
    if (forcedFd < 0) {
      deps_.sys->SetWriteTimeoutMs(owned, kCloseHandshakeTimeoutMs);
    }
    tls_->Shutdown();
  }
  if (forcedFd < 0) {
    deps_.sys->ShutdownBoth(owned);
  }
  deps_.sys->Close(owned);
}

} // namespace airlanetrans
