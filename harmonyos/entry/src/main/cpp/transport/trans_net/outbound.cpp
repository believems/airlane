#include "outbound.h"

#include <algorithm>
#include <cerrno>

#include "trans_core/limits.h"

namespace airlanetrans {

namespace {

const char* kTransportOkText = "";

/** 握手失败文本：errno 形错误码＋TLS 库错误文本（库文本为空＝仅 errno 形）。 */
std::string HandshakeFailureText(const std::string& prefix, const TlsEngine& tls) {
  const std::string libraryText = tls.HandshakeErrorText();
  return libraryText.empty() ? prefix : prefix + "（" + libraryText + "）";
}

/** 指纹自比容错（双侧 trim+lowercase；空期望不可判匹配——fail-closed）。 */
bool FingerprintsMatch(const std::string& actual, const std::string& expected) {
  if (actual.empty() || expected.empty()) {
    return false;
  }
  std::string left = actual;
  std::string right = expected;
  auto trimLower = [](std::string& text) {
    size_t begin = text.find_first_not_of(" \t\r\n");
    if (begin == std::string::npos) {
      text.clear();
      return;
    }
    size_t end = text.find_last_not_of(" \t\r\n");
    text = text.substr(begin, end - begin + 1);
    std::transform(text.begin(), text.end(), text.begin(), [](unsigned char ch) {
      return static_cast<char>(ch >= 'A' && ch <= 'Z' ? ch - 'A' + 'a' : ch);
    });
  };
  trimLower(left);
  trimLower(right);
  return left == right;
}

} // namespace

int OutboundUploadPercent(uint64_t written, uint64_t size) {
  if (size == 0) {
    return 0;
  }
  if (written >= size) {
    return 100;
  }
  // 四舍五入（整数域：加半个 size 再整除）；written < size·100 无溢出面
  return static_cast<int>((written * 100 + size / 2) / size);
}

OutboundExchange::OutboundExchange(ExchangeRequest request, Deps deps)
    : request_(std::move(request)), deps_(std::move(deps)) {}

OutboundExchange::~OutboundExchange() {
  CloseConnection();
}

void OutboundExchange::Run() {
  const int fd = deps_.sys->Socket();
  if (fd < 0) {
    EmitTransportFailure("socket 创建失败: errno " + std::to_string(-fd), false);
    return;
  }
  fd_.store(fd);
  if (cancelled_.load()) {
    EmitTransportFailure("cancelled", false);
    return;
  }
  // connect 8s（阻塞 connect 受写超时钳制）
  deps_.sys->SetWriteTimeoutMs(fd, kConnectTimeoutMs);
  const int connectError = deps_.sys->Connect(fd, request_.address, request_.port);
  if (connectError != 0) {
    EmitTransportFailure("connect 失败: errno " + std::to_string(-connectError), false);
    return;
  }
  // connect 定时器即复位：写面归无限阻塞（0＝无 SO_SNDTIMEO）——连接生命周期
  // 内不残留 connect 超时（大文件上传对端读慢（窗口满）超 8s 即假失败
  // write_error）；死端检测归 keepalive 60/10/3 与应用层停摆判定
  deps_.sys->SetWriteTimeoutMs(fd, 0);
  // TLS 客户端握手（出示本机证书）
  tls_ = deps_.tlsFactory();
  const int handshakeError = tls_->ClientHandshake(fd);
  if (handshakeError != 0) {
    EmitTransportFailure(
        HandshakeFailureText("TLS 握手失败: errno " + std::to_string(-handshakeError), *tls_), false);
    return;
  }
  // E2 单档：握手后 peer 指纹自比（失配即终态不发送）
  const std::string peerFingerprint = tls_->PeerFingerprintHex();
  const bool fingerprintMatches = FingerprintsMatch(peerFingerprint, request_.expectedFingerprint);
  if (!fingerprintMatches) {
    TransportEvent event;
    event.kind = EventKind::kOutboundOutcome;
    event.reqId = request_.reqId;
    event.ok = false;
    event.fingerprintHex = peerFingerprint;
    event.fingerprintMatches = false;
    event.errorText = "fingerprint_mismatch";
    deps_.queue->PushMustDeliver(std::move(event));
    done_.store(true);
    CloseConnection();
    return;
  }
  // 请求发送
  if (!request_.upload) {
    if (!WriteAll(request_.requestText)) {
      return;
    }
  } else {
    if (!WriteAll(request_.headerText)) {
      return;
    }
    if (request_.chunked || request_.sourcePath.empty()) {
      if (!SendUploadBodyChunked()) {
        return;
      }
    } else {
      if (!SendUploadBodyFromFile()) {
        return;
      }
    }
  }
  if (cancelled_.load()) {
    EmitTransportFailure("cancelled", false);
    return;
  }
  // 响应收拢（CL/chunked 双框＋malformed fail-closed）
  const int64_t timeoutMs = request_.timeoutMs > 0 ? request_.timeoutMs : kPrepareResponseTimeoutMs;
  deps_.sys->SetReadTimeoutMs(fd, timeoutMs);
  ResponseFramer framer;
  std::vector<uint8_t> buf(64 * 1024);
  while (!framer.IsComplete()) {
    const ssize_t n = tls_->TlsRead(buf.data(), buf.size());
    if (n > 0) {
      framer.Append(buf.data(), static_cast<size_t>(n));
      continue;
    }
    if (n == 0) {
      // 连接关闭定界：无框头齐/CL 未满→不完整失败；complete 判定在外层
      if (!framer.IsComplete()) {
        EmitTransportFailure("response_incomplete", false);
      }
      break;
    }
    const int err = static_cast<int>(-n);
    if (NetSyscall::IsTransientError(err)) {
      continue;
    }
    if (NetSyscall::IsTimeoutError(err)) {
      EmitTransportFailure("response_timeout", true);
      return;
    }
    EmitTransportFailure("response_read_error: errno " + std::to_string(err), false);
    return;
  }
  if (framer.IsComplete()) {
    if (framer.IsMalformed()) {
      EmitTransportFailure("response_malformed", false);
    } else {
      EmitOutcome(true, framer.StatusCode(), framer.RawText(), framer.BodyText(),
                  kTransportOkText, false);
    }
  }
}

bool OutboundExchange::ProvideChunk(const uint8_t* data, size_t length) {
  std::lock_guard<std::mutex> lock(chunkMutex_);
  uint64_t windowed = 0;
  for (const std::string& chunk : chunkWindow_) {
    windowed += chunk.size();
  }
  if (windowed + length > static_cast<uint64_t>(kBridgeFeedCreditChunks) * kOutboundUploadChunkBytes) {
    // 信用窗满拒收（ArkTS 停推，待 exchangeFlowCredit 续推）
    return false;
  }
  chunkWindow_.emplace_back(reinterpret_cast<const char*>(data), length);
  chunkCond_.notify_all();
  return true;
}

void OutboundExchange::Cancel() {
  cancelled_.store(true);
  aborted_.store(true);
  {
    std::lock_guard<std::mutex> lock(chunkMutex_);
    chunkCond_.notify_all();
  }
  // shutdown 唤醒阻塞读写；fd 不在此处关闭（Run 线程可能仍在 TLS 读写下）：
  // 移交 CloseConnection 统一收口
  const int fd = fd_.exchange(-1);
  if (fd >= 0) {
    deps_.sys->ShutdownBoth(fd);
    cancelledFd_.store(fd);
  }
}

void OutboundExchange::EmitTransportFailure(const std::string& errorText, bool timedOut) {
  aborted_.store(true);
  TransportEvent event;
  event.kind = EventKind::kOutboundOutcome;
  event.reqId = request_.reqId;
  event.ok = false;
  event.errorText = errorText;
  event.timedOut = timedOut;
  deps_.queue->PushMustDeliver(std::move(event));
  done_.store(true);
  CloseConnection();
}

void OutboundExchange::EmitOutcome(bool ok, int statusCode, const std::string& responseText,
                                   const std::string& bodyText, const std::string& errorText,
                                   bool timedOut) {
  TransportEvent event;
  event.kind = EventKind::kOutboundOutcome;
  event.reqId = request_.reqId;
  event.ok = ok;
  event.statusCode = statusCode;
  event.responseText = responseText;
  event.outboundBodyText = bodyText;
  event.errorText = errorText;
  event.timedOut = timedOut;
  event.fingerprintMatches = true;
  deps_.queue->PushMustDeliver(std::move(event));
  done_.store(true);
  CloseConnection();
}

bool OutboundExchange::WriteAll(const std::string& text) {
  return WriteAllRaw(reinterpret_cast<const uint8_t*>(text.data()), text.size());
}

bool OutboundExchange::WriteAllRaw(const uint8_t* data, size_t length) {
  size_t offset = 0;
  while (offset < length) {
    const ssize_t n = tls_->TlsWrite(data + offset, length - offset);
    if (n < 0) {
      const int err = static_cast<int>(-n);
      if (err == EPIPE || err == ECONNRESET) {
        EmitTransportFailure("connection_lost", false);
        return false;
      }
      if (NetSyscall::IsTransientError(err)) {
        continue;
      }
      EmitTransportFailure("write_error: errno " + std::to_string(err), false);
      return false;
    }
    offset += static_cast<size_t>(n);
  }
  return true;
}

bool OutboundExchange::SendUploadBodyFromFile() {
  const int sourceFd = deps_.sys->OpenRead(request_.sourcePath);
  if (sourceFd < 0) {
    EmitTransportFailure("upload_source_open_failed: errno " + std::to_string(-sourceFd), false);
    return false;
  }
  std::vector<uint8_t> buf(256 * 1024);
  uint64_t offset = 0;
  int lastPercent = -1;
  while (offset < request_.size) {
    const size_t want =
        static_cast<size_t>(std::min<uint64_t>(request_.size - offset, buf.size()));
    const ssize_t n = deps_.sys->Pread(sourceFd, buf.data(), want, static_cast<int64_t>(offset));
    if (n < 0) {
      deps_.sys->Close(sourceFd);
      EmitTransportFailure("upload_source_read_failed: errno " + std::to_string(-static_cast<int>(n)),
                           false);
      return false;
    }
    if (n == 0) {
      // 精确尺寸读短读即错（pread 循环读满定长，EOF 早到＝源不足即终态失败）
      deps_.sys->Close(sourceFd);
      EmitTransportFailure("upload_source_short_read", false);
      return false;
    }
    if (!WriteAllRaw(buf.data(), static_cast<size_t>(n))) {
      deps_.sys->Close(sourceFd);
      return false;
    }
    offset += static_cast<uint64_t>(n);
    // 进度按已写出字节计（写出成功才计——读出未写出不计）；每跨一个整数
    // 百分点呈报一次，终块恒至 100
    const int percent = OutboundUploadPercent(offset, request_.size);
    if (percent != lastPercent) {
      lastPercent = percent;
      EmitUploadProgress(offset, percent);
    }
  }
  deps_.sys->Close(sourceFd);
  return true;
}

void OutboundExchange::EmitUploadProgress(uint64_t written, int percent) {
  TransportEvent event;
  event.kind = EventKind::kOutboundProgress;
  event.reqId = request_.reqId;
  event.percent = percent;
  event.bytesWritten = written;
  event.size = request_.size;
  deps_.queue->PushProgress(std::move(event));
}

bool OutboundExchange::SendUploadBodyChunked() {
  while (chunkedWritten_ < request_.size) {
    if (cancelled_.load()) {
      EmitTransportFailure("cancelled", false);
      return false;
    }
    std::string chunk;
    {
      std::unique_lock<std::mutex> lock(chunkMutex_);
      while (chunkWindow_.empty() && !cancelled_.load() && chunkedWritten_ < request_.size) {
        chunkCond_.wait_for(lock, std::chrono::milliseconds(10));
      }
      if (chunkWindow_.empty()) {
        break;
      }
      chunk = std::move(chunkWindow_.front());
      chunkWindow_.pop_front();
    }
    if (chunk.empty()) {
      continue;
    }
    if (!WriteAllRaw(reinterpret_cast<const uint8_t*>(chunk.data()), chunk.size())) {
      return false;
    }
    chunkedWritten_ += chunk.size();
    // 信用窗空出通知（ArkTS 收到即续推 chunkProvide）
    TransportEvent credit;
    credit.kind = EventKind::kExchangeFlowCredit;
    credit.reqId = request_.reqId;
    deps_.queue->PushMustDeliver(std::move(credit));
  }
  if (chunkedWritten_ < request_.size) {
    EmitTransportFailure("upload_chunk_starved", false);
    return false;
  }
  return true;
}

void OutboundExchange::CloseConnection() {
  const int fd = fd_.exchange(-1);
  const int cancelledFd = cancelledFd_.exchange(-1);
  if (fd < 0 && cancelledFd < 0) {
    return; // 重复收口：空操作（不再触碰 TLS 对象）
  }
  const int owned = cancelledFd >= 0 ? cancelledFd : fd;
  // 成功路径：TLS 关闭握手在前（close_notify 写在本连接仍持有的 socket 上）；
  // 中止路径（传输失败/取消）不发关闭握手。socket 关闭在后，此后不再对 TLS 对象做任何写
  if (!aborted_.load() && tls_) {
    tls_->Shutdown();
  }
  if (cancelledFd < 0) {
    deps_.sys->ShutdownBoth(owned);
  }
  deps_.sys->Close(owned);
}

} // namespace airlanetrans
