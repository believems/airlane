#include "posix_syscalls.h"

#include <arpa/inet.h>
#include <cerrno>
#include <chrono>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

namespace airlanetrans {

int PosixNetSyscall::Socket() {
  const int fd = ::socket(AF_INET, SOCK_STREAM, 0);
  return fd >= 0 ? fd : -errno;
}

int PosixNetSyscall::SetReuseAddress(int fd) {
  int enabled = 1;
  if (::setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &enabled, sizeof(enabled)) != 0) {
    return -errno;
  }
  return 0;
}

int PosixNetSyscall::Bind(int fd, uint16_t port) {
  sockaddr_in address;
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_ANY);
  address.sin_port = htons(port);
  if (::bind(fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) != 0) {
    return -errno;
  }
  return 0;
}

int PosixNetSyscall::Listen(int fd, int backlog) {
  if (::listen(fd, backlog) != 0) {
    return -errno;
  }
  return 0;
}

int PosixNetSyscall::Accept(int listenFd, std::string& remoteIp) {
  sockaddr_in peer;
  socklen_t peerLen = sizeof(peer);
  const int connFd = ::accept(listenFd, reinterpret_cast<sockaddr*>(&peer), &peerLen);
  if (connFd < 0) {
    return -errno;
  }
  char ip[INET_ADDRSTRLEN] = {0};
  if (::inet_ntop(AF_INET, &peer.sin_addr, ip, sizeof(ip)) == nullptr) {
    ::close(connFd);
    return -errno;
  }
  remoteIp = ip;
  return connFd;
}

int PosixNetSyscall::Connect(int fd, const std::string& ip, uint16_t port) {
  sockaddr_in peer;
  peer.sin_family = AF_INET;
  peer.sin_port = htons(port);
  if (::inet_pton(AF_INET, ip.c_str(), &peer.sin_addr) != 1) {
    return -EINVAL;
  }
  if (::connect(fd, reinterpret_cast<sockaddr*>(&peer), sizeof(peer)) != 0) {
    return -errno;
  }
  return 0;
}

ssize_t PosixNetSyscall::Read(int fd, uint8_t* buf, size_t len) {
  const ssize_t n = ::read(fd, buf, len);
  return n >= 0 ? n : -errno;
}

ssize_t PosixNetSyscall::Write(int fd, const uint8_t* buf, size_t len) {
  const ssize_t n = ::write(fd, buf, len);
  return n >= 0 ? n : -errno;
}

int PosixNetSyscall::Close(int fd) {
  if (::close(fd) != 0) {
    return -errno;
  }
  return 0;
}

int PosixNetSyscall::ShutdownBoth(int fd) {
  if (::shutdown(fd, SHUT_RDWR) != 0) {
    return -errno;
  }
  return 0;
}

int PosixNetSyscall::SetKeepalive(int fd, int idleSecs, int intervalSecs, int count) {
  int enabled = 1;
  if (::setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &enabled, sizeof(enabled)) != 0) {
    return -errno;
  }
  if (::setsockopt(fd, IPPROTO_TCP, TCP_KEEPIDLE, &idleSecs, sizeof(idleSecs)) != 0) {
    return -errno;
  }
  if (::setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &intervalSecs, sizeof(intervalSecs)) != 0) {
    return -errno;
  }
  if (::setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT, &count, sizeof(count)) != 0) {
    return -errno;
  }
  return 0;
}

int PosixNetSyscall::SetReadTimeoutMs(int fd, int64_t ms) {
  timeval tv;
  tv.tv_sec = static_cast<time_t>(ms / 1000);
  tv.tv_usec = static_cast<suseconds_t>((ms % 1000) * 1000);
  if (::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv)) != 0) {
    return -errno;
  }
  return 0;
}

int PosixNetSyscall::SetWriteTimeoutMs(int fd, int64_t ms) {
  timeval tv;
  tv.tv_sec = static_cast<time_t>(ms / 1000);
  tv.tv_usec = static_cast<suseconds_t>((ms % 1000) * 1000);
  if (::setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv)) != 0) {
    return -errno;
  }
  return 0;
}

int64_t PosixNetSyscall::NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

int PosixNetSyscall::OpenRead(const std::string& path) {
  const int fd = ::open(path.c_str(), O_RDONLY);
  return fd >= 0 ? fd : -errno;
}

ssize_t PosixNetSyscall::Pread(int fd, uint8_t* buf, size_t len, int64_t offset) {
  const ssize_t n = ::pread(fd, buf, len, static_cast<off_t>(offset));
  return n >= 0 ? n : -errno;
}

int ErrnoPipe(int fds[2]) {
  if (::pipe(fds) != 0) {
    return -errno;
  }
  return 0;
}

int ErrnoClose(int fd) {
  if (::close(fd) != 0) {
    return -errno;
  }
  return 0;
}

int ErrnoOpenDummy() {
  const int fd = ::open("/dev/null", O_RDONLY);
  return fd >= 0 ? fd : -errno;
}

} // namespace airlanetrans
