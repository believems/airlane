#ifndef AIRLANETRANS_TESTS_NET_MOCKS_H
#define AIRLANETRANS_TESTS_NET_MOCKS_H

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include "../trans_core/digest_if.h"
#include "../trans_core/event_queue.h"
#include "../trans_core/file_io_if.h"
#include "../trans_net/net_syscall.h"
#include "../trans_net/tls_engine.h"

// trans_net host 假件（共享单源）：脚本化 syscall/TLS/文件面＋FNV 假摘要
// ＋事件排空助手。所有假件线程安全（出站用例在独立线程驱动 Run）。

namespace atl_net {

using airlanetrans::EventKind;
using airlanetrans::EventQueue;
using airlanetrans::NetSyscall;
using airlanetrans::Sha256Digest;
using airlanetrans::StagingFileIO;
using airlanetrans::TlsEngine;
using airlanetrans::TlsEngineFactory;
using airlanetrans::TransportEvent;

// ── syscall 假件（fd 簿记＋脚本化 socket/connect/accept/pread＋时钟）─

class FakeNetSyscall : public NetSyscall {
public:
  // 簿记（Close/ShutdownBoth 调用序——收口恰一次断言面）
  std::vector<int> closed;
  std::vector<int> shutdowns;
  std::vector<int> reuseAddressFds;
  std::map<int, int64_t> readTimeouts;
  std::map<int, int64_t> writeTimeouts;
  int keepaliveCalls = 0;
  // fd 开闭簿记（关闭顺序用例）：写向已关闭 fd → -EBADF；写向已 shutdown 的 fd →
  // -EPIPE；OpenReallocated 模拟系统把已关闭的 fd 号分配给新 socket
  std::set<int> openFds;
  std::set<int> shutDown;
  std::set<int> reallocated;
  int writesOnClosedFd = 0;  // 写向已关闭 fd 的尝试数
  int staleWrites = 0;       // 写进「已关闭且号已被复用」的 fd 的字节数（残留写）
  std::vector<int> rawWriteFds;

  // socket/connect 脚本
  int socketResult = 3;
  int connectErrno = 0;
  std::string connectAddress;
  uint16_t connectPort = 0;
  int connectCalls = 0;

  // accept 脚本（每项：≥0 fd＋remoteIp / 负 errno）
  std::deque<std::pair<int, std::string>> acceptQueue;
  int acceptCalls = 0;

  // 出站源文件直读面（path→内容；openReadErrno 非零＝拒绝窗）
  std::map<std::string, std::string> sourceFiles;
  std::map<std::string, int> openReadErrnos;
  std::map<int, int> preadErrnos;
  int openReadCalls = 0;

  // 时钟：nowMs 手动值；autoStepMs 每次读钟自进（决策/空闲边界驱动）
  int64_t nowMs = 1000000;
  int64_t autoStepMs = 0;

  int Socket() override {
    std::lock_guard<std::mutex> lock(mutex_);
    const int fd = socketResult++;
    openFds.insert(fd);
    return fd;
  }

  /** 直接给出 fd 的来源（accept 队列/会话用例）登记为打开。 */
  void MarkOpen(int fd) {
    std::lock_guard<std::mutex> lock(mutex_);
    openFds.insert(fd);
  }

  /** 模拟系统把已关闭的 fd 号分配给新 socket。 */
  int OpenReallocated(int fd) {
    std::lock_guard<std::mutex> lock(mutex_);
    openFds.insert(fd);
    shutDown.erase(fd);
    reallocated.insert(fd);
    return fd;
  }

  int SetReuseAddress(int fd) override {
    std::lock_guard<std::mutex> lock(mutex_);
    reuseAddressFds.push_back(fd);
    return 0;
  }

  int Bind(int fd, uint16_t port) override {
    std::lock_guard<std::mutex> lock(mutex_);
    boundPorts[fd] = port;
    return 0;
  }

  int Listen(int fd, int) override {
    std::lock_guard<std::mutex> lock(mutex_);
    listenFds.insert(fd);
    return 0;
  }

  int Accept(int, std::string& remoteIp) override {
    std::lock_guard<std::mutex> lock(mutex_);
    acceptCalls += 1;
    if (acceptQueue.empty()) {
      return -EAGAIN;
    }
    const auto entry = acceptQueue.front();
    acceptQueue.pop_front();
    if (entry.first < 0) {
      return entry.first;
    }
    remoteIp = entry.second;
    return entry.first;
  }

  int Connect(int fd, const std::string& ip, uint16_t port) override {
    std::lock_guard<std::mutex> lock(mutex_);
    connectCalls += 1;
    connectAddress = ip;
    connectPort = port;
    return connectErrno == 0 ? 0 : -connectErrno;
  }

  ssize_t Read(int, uint8_t*, size_t) override { return 0; }

  /** 原始写（关闭握手 close_notify 的落点）：已关闭 -EBADF／已 shutdown -EPIPE／
   *  号已被复用则计入残留写。 */
  ssize_t Write(int fd, const uint8_t*, size_t len) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (openFds.count(fd) == 0) {
      writesOnClosedFd += 1;
      return -EBADF;
    }
    if (shutDown.count(fd) != 0) {
      return -EPIPE;
    }
    if (reallocated.count(fd) != 0) {
      staleWrites += static_cast<int>(len);
    }
    rawWriteFds.push_back(fd);
    return static_cast<ssize_t>(len);
  }

  int Close(int fd) override {
    std::lock_guard<std::mutex> lock(mutex_);
    closed.push_back(fd);
    openFds.erase(fd);
    shutDown.erase(fd);
    return 0;
  }

  int ShutdownBoth(int fd) override {
    std::lock_guard<std::mutex> lock(mutex_);
    shutdowns.push_back(fd);
    shutDown.insert(fd);
    return 0;
  }

  int SetKeepalive(int, int, int, int) override {
    std::lock_guard<std::mutex> lock(mutex_);
    keepaliveCalls += 1;
    return 0;
  }

  int SetReadTimeoutMs(int fd, int64_t ms) override {
    std::lock_guard<std::mutex> lock(mutex_);
    readTimeouts[fd] = ms;
    return 0;
  }

  int SetWriteTimeoutMs(int fd, int64_t ms) override {
    std::lock_guard<std::mutex> lock(mutex_);
    writeTimeouts[fd] = ms;
    return 0;
  }

  int64_t NowMs() override {
    std::lock_guard<std::mutex> lock(mutex_);
    const int64_t value = nowMs;
    nowMs += autoStepMs;
    return value;
  }

  int OpenRead(const std::string& path) override {
    std::lock_guard<std::mutex> lock(mutex_);
    openReadCalls += 1;
    const auto refused = openReadErrnos.find(path);
    if (refused != openReadErrnos.end() && refused->second != 0) {
      return -refused->second;
    }
    if (sourceFiles.count(path) == 0) {
      return -ENOENT;
    }
    const int handle = nextHandle_++;
    openHandles_[handle] = path;
    return handle;
  }

  ssize_t Pread(int handle, uint8_t* buf, size_t len, int64_t offset) override {
    std::lock_guard<std::mutex> lock(mutex_);
    const auto failed = preadErrnos.find(handle);
    if (failed != preadErrnos.end()) {
      return -failed->second;
    }
    const auto found = openHandles_.find(handle);
    if (found == openHandles_.end()) {
      return -EBADF;
    }
    const std::string& content = sourceFiles[found->second];
    if (offset < 0 || static_cast<uint64_t>(offset) >= content.size()) {
      return 0;
    }
    const size_t take = std::min(len, content.size() - static_cast<size_t>(offset));
    std::memcpy(buf, content.data() + offset, take);
    return static_cast<ssize_t>(take);
  }

  int CloseCount(int fd) const {
    int count = 0;
    for (int closedFd : closed) {
      if (closedFd == fd) {
        count += 1;
      }
    }
    return count;
  }

private:
  mutable std::mutex mutex_;
  std::map<int, uint16_t> boundPorts;
  std::set<int> listenFds;
  std::map<int, std::string> openHandles_;
  int nextHandle_ = 500;
};

// ── TLS 脚本假件（多实例共享一份脚本——工厂逐连接取件）────────────

struct TlsReadStep {
  enum class Kind { kData, kEof, kTimeout, kError, kBlock };
  Kind kind = Kind::kEof;
  std::string data;
  int err = 0;
};

struct TlsScript {
  int serverHandshakeResult = 0;
  int clientHandshakeResult = 0;
  std::string handshakeErrorText;  // 握手失败时引擎回报的库错误文本（空＝仅 errno 形）
  std::string peerFingerprint;
  int writeErrno = 0;             // 0＝全收；非 0＝每次写返回 -errno
  std::deque<TlsReadStep> reads;  // 空列＝EOF（0）
  std::string written;            // 全实例累积写出
  /** 每次成功写出后的观察钩子（出站进度逐拍取证：钩子内排空事件队列——
   *  队列同键合并快照，不排空则只见终了快照）。 */
  std::function<void()> onWrite;
  int shutdowns = 0;
  int serverHandshakes = 0;
  int clientHandshakes = 0;
  /** 关闭握手模型（OpenSSL 语义）：握手成功记下连接 fd；Shutdown 经 rawWrite 向该
   *  fd 写 close_notify，写失败则留待下次 Shutdown 重试。rawWrite 缺省＝不写。 */
  std::function<ssize_t(int fd, const uint8_t* data, size_t len)> rawWrite;
  std::function<void()> onShutdown;  // Shutdown 入口观察钩子（相对 socket 关闭的次序断言）
  int handshakeFd = -1;
  bool closeNotifySent = false;
  int closeNotifyWrites = 0;

  void QueueData(const std::string& data) {
    TlsReadStep step;
    step.kind = TlsReadStep::Kind::kData;
    step.data = data;
    reads.push_back(std::move(step));
  }

  void QueueEof() {
    TlsReadStep step;
    step.kind = TlsReadStep::Kind::kEof;
    reads.push_back(std::move(step));
  }

  void QueueTimeout() {
    TlsReadStep step;
    step.kind = TlsReadStep::Kind::kTimeout;
    reads.push_back(std::move(step));
  }

  void QueueError(int err) {
    TlsReadStep step;
    step.kind = TlsReadStep::Kind::kError;
    step.err = err;
    reads.push_back(std::move(step));
  }

  /** 无限阻塞读步（自回队：20ms 睡眠＋-EAGAIN——停止序列强制关 unblock 用）。 */
  void QueueBlock() {
    TlsReadStep step;
    step.kind = TlsReadStep::Kind::kBlock;
    reads.push_back(std::move(step));
  }
};

class ScriptedTlsEngine : public TlsEngine {
public:
  explicit ScriptedTlsEngine(TlsScript& script) : script_(script) {}

  int ServerHandshake(int fd) override {
    script_.serverHandshakes += 1;
    if (script_.serverHandshakeResult == 0) {
      script_.handshakeFd = fd;
    }
    return script_.serverHandshakeResult;
  }

  int ClientHandshake(int fd) override {
    script_.clientHandshakes += 1;
    if (script_.clientHandshakeResult == 0) {
      script_.handshakeFd = fd;
    }
    return script_.clientHandshakeResult;
  }

  std::string HandshakeErrorText() const override { return script_.handshakeErrorText; }

  std::string PeerFingerprintHex() override { return script_.peerFingerprint; }

  ssize_t TlsRead(uint8_t* buf, size_t len) override {
    if (script_.reads.empty()) {
      return 0; // 脚本耗尽＝EOF 收口
    }
    TlsReadStep step = std::move(script_.reads.front());
    script_.reads.pop_front();
    switch (step.kind) {
      case TlsReadStep::Kind::kData: {
        const size_t take = std::min(len, step.data.size());
        std::memcpy(buf, step.data.data(), take);
        if (take < step.data.size()) {
          // 长段截断：余量回压队首（跨读续喂）
          TlsReadStep rest;
          rest.kind = TlsReadStep::Kind::kData;
          rest.data = step.data.substr(take);
          script_.reads.push_front(std::move(rest));
        }
        return static_cast<ssize_t>(take);
      }
      case TlsReadStep::Kind::kEof:
        return 0;
      case TlsReadStep::Kind::kTimeout:
        return -EAGAIN;
      case TlsReadStep::Kind::kError:
        return -step.err;
      case TlsReadStep::Kind::kBlock:
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
        script_.reads.push_back(step); // 自回队：无限阻塞读
        return -EAGAIN;
    }
    return 0;
  }

  ssize_t TlsWrite(const uint8_t* buf, size_t len) override {
    if (script_.writeErrno != 0) {
      return -script_.writeErrno;
    }
    script_.written.append(reinterpret_cast<const char*>(buf), len);
    if (script_.onWrite) {
      script_.onWrite();
    }
    return static_cast<ssize_t>(len);
  }

  void Shutdown() override {
    script_.shutdowns += 1;
    if (script_.onShutdown) {
      script_.onShutdown();
    }
    // 握手未成的连接不发 close_notify；已发出则不重发；写失败留待下次 Shutdown 重试
    if (!script_.rawWrite || script_.closeNotifySent || script_.handshakeFd < 0) {
      return;
    }
    static const uint8_t kCloseNotify[2] = {0x15, 0x00};
    if (script_.rawWrite(script_.handshakeFd, kCloseNotify, 2) == 2) {
      script_.closeNotifySent = true;
      script_.closeNotifyWrites += 1;
    }
  }

private:
  TlsScript& script_;
};

inline TlsEngineFactory TlsFactoryFor(TlsScript& script) {
  return [&script]() { return std::unique_ptr<TlsEngine>(new ScriptedTlsEngine(script)); };
}

// ── 内存文件面假件（staging/请求正文溢写消费）────────────────────

class MemoryFileIO : public StagingFileIO {
public:
  std::map<std::string, std::string> files;
  std::set<std::string> dirs;
  std::map<int, std::string> openHandles;
  int nextHandle = 100;
  int renameCalls = 0;
  int unlinkCalls = 0;

  bool PathExists(const std::string& path) override {
    return files.count(path) > 0 || dirs.count(path) > 0;
  }

  void MakeDir(const std::string& path) override { dirs.insert(path); }

  std::vector<std::string> ListNames(const std::string& dir) override {
    std::vector<std::string> names;
    const std::string prefix = dir + "/";
    for (const auto& entry : files) {
      if (entry.first.rfind(prefix, 0) == 0) {
        names.push_back(entry.first.substr(prefix.size()));
      }
    }
    return names;
  }

  int OpenWrite(const std::string& path) override {
    files[path] = std::string();
    const int handle = nextHandle++;
    openHandles[handle] = path;
    return handle;
  }

  size_t WriteRaw(int handle, const uint8_t* data, size_t length) override {
    const std::string path = openHandles.at(handle);
    files[path].append(reinterpret_cast<const char*>(data), length);
    return length;
  }

  void Sync(int) override {}

  void CloseFd(int handle) override { openHandles.erase(handle); }

  int Rename(const std::string& from, const std::string& to) override {
    renameCalls += 1;
    const auto found = files.find(from);
    if (found == files.end()) {
      return -ENOENT;
    }
    files[to] = found->second;
    files.erase(found);
    return 0;
  }

  void CopyFile(const std::string& from, const std::string& to) override {
    const auto found = files.find(from);
    files[to] = found == files.end() ? std::string() : found->second;
  }

  void Unlink(const std::string& path) override {
    unlinkCalls += 1;
    files.erase(path);
  }
};

// ── FNV-1a 假摘要（期望值可由 FnvHex 复算——host 零真 OpenSSL）────

class FnvDigest : public Sha256Digest {
public:
  void Update(const uint8_t* data, size_t length) override {
    for (size_t i = 0; i < length; i += 1) {
      hash_ = (hash_ ^ data[i]) * 0x100000001b3ull;
    }
  }

  std::vector<uint8_t> Digest() override {
    std::vector<uint8_t> out(8);
    for (int i = 0; i < 8; i += 1) {
      out[static_cast<size_t>(i)] = static_cast<uint8_t>(hash_ >> (56 - i * 8));
    }
    return out;
  }

private:
  uint64_t hash_ = 0xcbf29ce484222325ull;
};

inline std::string FnvHex(const std::string& data) {
  FnvDigest digest;
  digest.Update(reinterpret_cast<const uint8_t*>(data.data()), data.size());
  const std::vector<uint8_t> bytes = digest.Digest();
  return airlanetrans::BytesToHex(bytes.data(), bytes.size());
}

// ── 事件排空/检索助手 ────────────────────────────────────────────

inline std::vector<TransportEvent> DrainEvents(EventQueue& queue) {
  std::vector<TransportEvent> events;
  TransportEvent event;
  while (queue.Pop(event)) {
    events.push_back(event);
  }
  return events;
}

inline int CountKind(const std::vector<TransportEvent>& events, EventKind kind) {
  int count = 0;
  for (const TransportEvent& event : events) {
    if (event.kind == kind) {
      count += 1;
    }
  }
  return count;
}

inline const TransportEvent* FindEvent(const std::vector<TransportEvent>& events,
                                       EventKind kind) {
  for (const TransportEvent& event : events) {
    if (event.kind == kind) {
      return &event;
    }
  }
  return nullptr;
}

} // namespace atl_net

#endif // AIRLANETRANS_TESTS_NET_MOCKS_H
