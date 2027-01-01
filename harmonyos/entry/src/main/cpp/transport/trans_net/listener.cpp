#include "listener.h"

#include <cerrno>

#include "trans_core/limits.h"

namespace airlanetrans {

namespace {
const int kAcceptClassTransient = 0;
const int kAcceptClassResource = 1;
const int kAcceptClassFatal = 2;
} // namespace

Acceptor::Acceptor(int listenFd, NetSyscall& sys, EventQueue& queue, NewConnection onNew)
    : listenFd_(listenFd), sys_(sys), queue_(queue), onNew_(std::move(onNew)) {}

int Acceptor::ClassifyAcceptError(int err) {
  if (err == EINTR || err == EAGAIN || err == EWOULDBLOCK || err == ECONNABORTED) {
    return kAcceptClassTransient;
  }
  if (err == EMFILE || err == ENFILE || err == ENOBUFS || err == ENOMEM) {
    return kAcceptClassResource;
  }
  return kAcceptClassFatal;
}

int64_t Acceptor::ResourceBackoffMs(int consecutiveResourceErrors) {
  if (consecutiveResourceErrors <= 0) {
    return kAcceptResourceBackoffInitialMs;
  }
  int64_t backoff = kAcceptResourceBackoffInitialMs;
  for (int i = 1; i < consecutiveResourceErrors; i += 1) {
    backoff *= 2;
    if (backoff >= kAcceptResourceBackoffMaxMs) {
      return kAcceptResourceBackoffMaxMs;
    }
  }
  return backoff > kAcceptResourceBackoffMaxMs ? kAcceptResourceBackoffMaxMs : backoff;
}

bool Acceptor::Step() {
  if (stopping_.load()) {
    return false;
  }
  // 资源类退避窗：窗内不 accept（设备线程空转步进；host 以时钟断言）
  if (backoffUntilMs_ > 0 && sys_.NowMs() < backoffUntilMs_) {
    return true;
  }
  // request 背压：队列投满即暂停 accept（OS backlog 承接后续连接）
  if (queue_.RequestBackpressure()) {
    return true;
  }
  std::string remoteIp;
  const int connFd = sys_.Accept(listenFd_, remoteIp);
  if (connFd >= 0) {
    consecutiveResourceErrors_ = 0;
    if (onNew_) {
      onNew_(connFd, remoteIp);
    } else {
      sys_.Close(connFd);
    }
    return true;
  }
  // 停止期唤醒（五步停止①关监听 fd 令阻塞 accept 返回）：静默退出不判死
  if (stopping_.load()) {
    return false;
  }
  const int err = -connFd;
  const int cls = ClassifyAcceptError(err);
  if (cls == kAcceptClassTransient) {
    return true;
  }
  if (cls == kAcceptClassResource) {
    // 指数退避（100ms 起封顶 10s 保监听）
    consecutiveResourceErrors_ += 1;
    backoffUntilMs_ = sys_.NowMs() + ResourceBackoffMs(consecutiveResourceErrors_);
    return true;
  }
  // 致命判死：serverFatal 事件（引擎 error 态呈现，可走重启路径）
  TransportEvent event;
  event.kind = EventKind::kServerFatal;
  event.errorText = "acceptor 致命判死: errno " + std::to_string(err);
  queue_.PushMustDeliver(std::move(event));
  return false;
}

} // namespace airlanetrans
