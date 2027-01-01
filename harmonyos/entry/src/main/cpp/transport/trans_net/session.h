#ifndef AIRLANETRANS_TRANS_NET_SESSION_H
#define AIRLANETRANS_TRANS_NET_SESSION_H

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

#include "net_syscall.h"
#include "tls_engine.h"
#include "trans_core/event_queue.h"
#include "trans_core/http_framer.h"
#include "trans_core/staging.h"

namespace airlanetrans {

/** registerSession 登记文件项（prepare 200 后回传）。 */
struct RegisteredFile {
  std::string fileId;
  std::string fileName;
  std::string sha256;
  uint64_t size = 0;
  std::string token;
};

/** 会话/令牌表登记项（stagingDir＝引擎 stagingRoot 现势；lastActivityAtMs＝空闲锚）。 */
struct RegisteredSession {
  std::vector<RegisteredFile> files;
  std::string stagingDir;
  int64_t lastActivityAtMs = 0;
};

/**
 * 会话/令牌表（native 单源：registerSession 写、upload token 闸读、
 * cancelSession/终态摘表、idle 回收扫描）。线程安全。
 */
class SessionTable {
public:
  void Register(const std::string& sessionId, const std::vector<RegisteredFile>& files,
                const std::string& stagingDir, int64_t nowMs);
  /** 摘表（幂等：缺席 no-op）。 */
  void Remove(const std::string& sessionId);
  bool Has(const std::string& sessionId) const;
  /** token 闸（会话在＋文件在＋token 匹配；出席完整文件元数据）。 */
  bool FindFileByToken(const std::string& sessionId, const std::string& fileId,
                       const std::string& token, RegisteredFile& out) const;
  /** 文件元数据检索（fileName 门卫面，不校验 token）。 */
  bool FindFileMeta(const std::string& sessionId, const std::string& fileId,
                    RegisteredFile& out) const;
  std::string StagingDirOf(const std::string& sessionId) const;
  /** 空闲锚刷新（upload 喂入即活）。 */
  void Touch(const std::string& sessionId, int64_t nowMs);
  /** 过期会话摘表并返回其 id（idle 回收扫描消费）。 */
  std::vector<std::string> CollectIdle(int64_t nowMs, int64_t idleTimeoutMs);
  void Clear();
  size_t Size() const;

private:
  mutable std::mutex mutex_;
  std::unordered_map<std::string, RegisteredSession> sessions_;
};

/** upload 终态通知映射单源（uploadFailureNotice 语义平移）。 */
struct UploadNotice {
  int statusCode = 500;
  std::string reason;
};
UploadNotice UploadNoticeOf(const UploadStreamResult& result);

/** HTTP/1.1 响应构造（Content-Length＋Connection: close 逐请求即关）。 */
std::string BuildHttpResponseString(int statusCode, const std::string& contentType,
                                    const std::string& body);

/**
 * 入站连接会话（设备＝会话线程承载 Run；host＝测试线程直驱）：
 * TLS 握手→帧循环（RequestFramer）→upload 流式落盘（InboundUploadStream，
 * fd 直写数据面）/控制面收拢（64KB bodyText 限幅，超限正文留 staging
 * 临时文件——消费面不读，响应写回/连接收口即删）→request 事件上抛→
 * respondControl 响应写回（决策 60s 超时 C++ 单源；陈旧 reqId 回传丢弃
 * 继续等）→终态事件。15s 停摆 fail-fast（读超时＋定长未收满→写回 500
 * upload_stalled；写失败→connection_lost 同族）；300s 空闲锚（喂入刷新）；
 * 控制面头区 30s/body 逐块 30s；对端先闭 EPIPE 静默容错；断连终态三条件
 * 判定（!settled && sessionId 非空 && 会话在表）。Run 不向外抛异常：连接
 * 处理中的逃逸异常按会话失败收口（在途 upload error 终态＋对端 500＋一条
 * 日志＋关连接）——会话线程为 detach 线程，异常逃出即进程终止。
 */
class InboundSession {
public:
  struct Deps {
    NetSyscall* sys = nullptr;
    TlsEngineFactory tlsFactory;
    EventQueue* queue = nullptr;
    StagingFileIO* fileIo = nullptr;
    DigestFactory digestFactory;
    SessionTable* table = nullptr;
    /** request 事件超限正文临时位供给（staging 根现势；空＝降级仅标记）。 */
    std::function<std::string()> controlTempDir;
    /** 连接限额闸（超限连接：握手后回 429 并关——TLS 监听不可明文回写）。 */
    bool overConnectionLimit = false;
  };

  InboundSession(int fd, std::string remoteIp, uint64_t reqId, Deps deps);
  ~InboundSession();

  InboundSession(const InboundSession&) = delete;
  InboundSession& operator=(const InboundSession&) = delete;

  /** 连接生命周期（阻塞驱动：握手/读循环/等待响应/终态写回；不抛异常）。 */
  void Run();

  /** respondControl 路由面（JS 线程调）：设置待写响应并唤醒等待。 */
  void SetPendingResponse(uint64_t reqId, int statusCode, const std::string& contentType,
                          const std::string& body);

  /** 五步停止②/idle 回收/cancel 的强制关（关 fd 令阻塞读 unblock；终态零二次）。 */
  void ForceClose();

  bool UploadInFlight() const { return uploadStream_ != nullptr; }
  std::string UploadSessionId() const { return uploadSessionId_; }
  int Fd() const { return fd_; }

private:
  struct PendingResponse {
    uint64_t reqId = 0;
    int statusCode = 200;
    std::string contentType;
    std::string body;
  };

  /** 连接处理主体（握手→帧循环→收口；异常上抛归 Run 的会话级兜底）。 */
  void ServeConnection();
  /**
   * 会话级异常收口（Run 顶层兜底）：在途 upload 残件清理并以 error 终态收口
   * （会话在表才发事件，断连终态同闸）、留一条含异常文本的日志、对端 500、
   * 关连接。
   */
  void FailSession(const std::string& detail);
  /** 在途 upload 流中止（残件清理；终态幂等闸置位——不发终态事件）。 */
  void AbortUploadStream();
  void ReadLoop();
  /** 帧喂入 body 字节落点（仅缓冲——路由决断后 FlushPendingBody 分流）。 */
  void OnBodyBytes(const uint8_t* data, size_t length);
  /** 缓冲 body 分流（upload 流喂入/控制面收拢；路由已决后调用）。 */
  void FlushPendingBody();
  /** 帧状态路由（头就绪/体完成/畸形/超限/无效——返回 true＝会话终态）。 */
  bool HandleFramerStatus(RequestFramer::Status status);
  /** 头区就绪路由（幂等）：upload 流启动闸（token/会话/元数据/fileName 门卫）或控制面切换。 */
  void RouteHead();
  /** 控制面 body 收拢完成：request 事件上抛＋等待响应写回。 */
  void EmitRequestAndAwaitResponse();
  /** upload settle 回调（流线程＝本会话线程同线程直驱）。 */
  void OnUploadSettled(const UploadStreamResult& result);
  /** 停摆写回探测（fail-fast 核心：写成功＝upload_stalled；写失败＝connection_lost）。 */
  void StallProbeTerminal();
  /** 断连终态（三条件判定：未收尾＋会话在途＋表内存在）。 */
  void PeerClosedTerminal();
  bool WriteResponse(int statusCode, const std::string& contentType, const std::string& body);
  /** 入站握手失败留一条日志事件（库错误文本＋来源地址；不进协议事件流）。 */
  void LogHandshakeFailure(const TlsEngine& tls);
  /** 超限正文临时位清理（响应写回/连接收口即删——消费面不读该文件；尽力而为幂等）。 */
  void CleanupControlBodyTemp();
  void Finish();

  std::atomic<int> fd_{-1};
  std::string remoteIp_;
  uint64_t nextReqId_;
  Deps deps_;
  std::unique_ptr<TlsEngine> tls_;
  RequestFramer framer_;
  std::string controlBody_;
  std::string bodyPending_;
  bool routed_ = false;
  uint64_t controlBodyTotal_ = 0;
  std::unique_ptr<InboundUploadStream> uploadStream_;
  std::string uploadSessionId_;
  std::string uploadFileId_;
  uint64_t uploadExpectedSize_ = 0;
  bool uploadSettledWritten_ = false;
  /** 超限正文临时位路径（空＝无落盘位；响应写回/收口即删）。 */
  std::string controlBodyTempPath_;
  bool finished_ = false;
  std::atomic<bool> forcedClosed_{false};
  /** 强制关闭时移交的 fd（ForceClose 只 shutdown 唤醒，关闭归会话线程的 Finish）。 */
  std::atomic<int> forcedFd_{-1};
  int64_t sessionStartMs_ = 0;

  mutable std::mutex mutex_;
  std::condition_variable responseCond_;
  bool hasPendingResponse_ = false;
  PendingResponse pendingResponse_;
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_NET_SESSION_H
