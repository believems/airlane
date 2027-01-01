#ifndef AIRLANETRANS_TRANS_NET_LISTENER_H
#define AIRLANETRANS_TRANS_NET_LISTENER_H

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include "net_syscall.h"
#include "trans_core/event_queue.h"

namespace airlanetrans {

/**
 * acceptor（单步驱动：设备＝专用线程循环 Step；host＝测试线程直驱脚本
 * 序列）。三分类容错：瞬态（EINTR/EAGAIN/ECONNABORTED）→立即重试；资源
 * （EMFILE/ENFILE/ENOBUFS/ENOMEM）→指数退避 100ms 起封顶 10s 保监听；
 * 致命（EBADF/EINVAL 等）→判死停 acceptor＋serverFatal 事件。连接限额
 * 64：超限连接交由会话握手后回 429 并关（TLS 监听不可明文回写）。
 * request 背压：EventQueue 投满即暂停 accept（摘就绪位，OS backlog 自
 * 限后续连接排队不丢已收）；出队腾槽即恢复。
 */
class Acceptor {
public:
  /** 新连接分发面（fd＋remoteIp；设备＝会话线程池 spawn）。 */
  using NewConnection = std::function<void(int fd, const std::string& remoteIp)>;

  Acceptor(int listenFd, NetSyscall& sys, EventQueue& queue, NewConnection onNew);

  /** 停止标记（五步停止①：摘三分类循环——后续 Accept 错误不判死不发事件）。 */
  void Stop() { stopping_.store(true); }

  /** 单步 accept（返回是否继续循环：停止/致命判死＝false）。 */
  bool Step();

  /** accept 资源类退避计算（纯函数：第 n 次连续资源错后等待时长）。 */
  static int64_t ResourceBackoffMs(int consecutiveResourceErrors);

  /** accept 错误三分类（纯函数：0=瞬态 1=资源 2=致命）。 */
  static int ClassifyAcceptError(int err);

private:
  int listenFd_;
  NetSyscall& sys_;
  EventQueue& queue_;
  NewConnection onNew_;
  std::atomic<bool> stopping_{false};
  int64_t backoffUntilMs_ = 0;
  int consecutiveResourceErrors_ = 0;
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_NET_LISTENER_H
