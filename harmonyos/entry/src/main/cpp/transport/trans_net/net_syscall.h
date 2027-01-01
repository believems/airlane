#ifndef AIRLANETRANS_TRANS_NET_NET_SYSCALL_H
#define AIRLANETRANS_TRANS_NET_NET_SYSCALL_H

#include <cstddef>
#include <cstdint>
#include <string>

// host MSVC 工具链无 POSIX ssize_t（设备面由 <sys/types.h> 供给）
#if defined(_MSC_VER)
using ssize_t = long long;
#endif

namespace airlanetrans {

/**
 * POSIX syscall 注入契约（host mock 与设备真实现两态）：socket/connect/
 * read/write/close/keepalive/读超时面；错误码统一 -errno 形态（0/正值为
 * 成功，Read 0＝EOF）。时钟经 NowMs 注入（停摆/空闲/决策边界 host 可验）。
 * 出站上传的源文件直读（open/pread）归本契约（fd 直读数据面，host 假件
 * 可脚本化）。
 */
class NetSyscall {
public:
  virtual ~NetSyscall() = default;

  /** TCP/IPv4 socket 创建；≥0 fd / -errno。 */
  virtual int Socket() = 0;

  /** SO_REUSEADDR（监听 fd 于 bind 前设置——服务重启时 server 侧 TIME_WAIT
   * 残留不阻塞 bind 的重启语义）；0 / -errno。 */
  virtual int SetReuseAddress(int fd) = 0;

  /** 0.0.0.0:port 绑定（IPv4-only 现状口径）；0 / -errno。 */
  virtual int Bind(int fd, uint16_t port) = 0;

  /** 监听；0 / -errno。 */
  virtual int Listen(int fd, int backlog) = 0;

  /** 接受连接（remoteIp 出参）；≥0 conn fd / -errno（accept 三分类面）。 */
  virtual int Accept(int listenFd, std::string& remoteIp) = 0;

  /** 连接对端；0 / -errno（ECONNREFUSED 等分族面）。 */
  virtual int Connect(int fd, const std::string& ip, uint16_t port) = 0;

  /** 读；>0 字节 / 0＝EOF / <0＝-errno（-EAGAIN＝超时）。 */
  virtual ssize_t Read(int fd, uint8_t* buf, size_t len) = 0;

  /** 写；>0 字节 / <0＝-errno（-EPIPE＝对端先闭）。 */
  virtual ssize_t Write(int fd, const uint8_t* buf, size_t len) = 0;

  /** 关 fd（五步停止的关活跃连接面：阻塞读即刻 unblock）；0 / -errno。 */
  virtual int Close(int fd) = 0;

  /** 双向停机（shutdown SHUT_RDWR 语义：唤醒阻塞读——close 不保证唤醒）。 */
  virtual int ShutdownBoth(int fd) = 0;

  /** SO_KEEPALIVE 参数组（keepalive.h 钉值）。 */
  virtual int SetKeepalive(int fd, int idleSecs, int intervalSecs, int count) = 0;

  /** 读超时（SO_RCVTIMEO 语义；0＝阻塞无限）。 */
  virtual int SetReadTimeoutMs(int fd, int64_t ms) = 0;

  /** 写超时（SO_SNDTIMEO 语义）。 */
  virtual int SetWriteTimeoutMs(int fd, int64_t ms) = 0;

  /** 单调时钟（毫秒；停摆/空闲/决策/退避计算单源）。 */
  virtual int64_t NowMs() = 0;

  /** 源文件只读打开（出站 fd 直读主档）；≥0 fd / -errno（-EACCES 分族）。 */
  virtual int OpenRead(const std::string& path) = 0;

  /** 定位读（pread 语义；短读＝EOF 界内，调用方守卫）；>0 / 0=EOF / -errno。 */
  virtual ssize_t Pread(int fd, uint8_t* buf, size_t len, int64_t offset) = 0;

  /** 读错误分类：瞬态（EINTR 类，重试）。 */
  static bool IsTransientError(int err);
  /** 读错误分类：超时（EAGAIN/EWOULDBLOCK 语义）。 */
  static bool IsTimeoutError(int err);
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_NET_NET_SYSCALL_H
