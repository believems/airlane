#ifndef AIRLANETRANS_TRANS_NET_POSIX_SYSCALLS_H
#define AIRLANETRANS_TRANS_NET_POSIX_SYSCALLS_H

#include "net_syscall.h"

namespace airlanetrans {

/** POSIX syscall 设备真实现（不进 host 测试目标）。 */
class PosixNetSyscall : public NetSyscall {
public:
  int Socket() override;
  int SetReuseAddress(int fd) override;
  int Bind(int fd, uint16_t port) override;
  int Listen(int fd, int backlog) override;
  int Accept(int listenFd, std::string& remoteIp) override;
  int Connect(int fd, const std::string& ip, uint16_t port) override;
  ssize_t Read(int fd, uint8_t* buf, size_t len) override;
  ssize_t Write(int fd, const uint8_t* buf, size_t len) override;
  int Close(int fd) override;
  int ShutdownBoth(int fd) override;
  int SetKeepalive(int fd, int idleSecs, int intervalSecs, int count) override;
  int SetReadTimeoutMs(int fd, int64_t ms) override;
  int SetWriteTimeoutMs(int fd, int64_t ms) override;
  int64_t NowMs() override;
  int OpenRead(const std::string& path) override;
  ssize_t Pread(int fd, uint8_t* buf, size_t len, int64_t offset) override;
};

// errno 分族矩阵探针（test_runner 设备面回归消费；不进 host 测试目标）
/** pipe 创建（EPIPE 探测载体）；0 / -errno。 */
int ErrnoPipe(int fds[2]);
/** fd 关闭（探针收口）；0 / -errno。 */
int ErrnoClose(int fd);
/** 空置 fd 开启（EMFILE 耗尽探测载体：/dev/null）；≥0 / -errno。 */
int ErrnoOpenDummy();

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_NET_POSIX_SYSCALLS_H
