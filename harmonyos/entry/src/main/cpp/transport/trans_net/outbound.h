#ifndef AIRLANETRANS_TRANS_NET_OUTBOUND_H
#define AIRLANETRANS_TRANS_NET_OUTBOUND_H

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <string>

#include "net_syscall.h"
#include "tls_engine.h"
#include "trans_core/event_queue.h"
#include "trans_core/http_framer.h"

namespace airlanetrans {

/** 出站 exchange 请求（三档：文本/fd 直读上传/桥喂上传）。 */
struct ExchangeRequest {
  uint64_t reqId = 0;
  std::string address;
  uint16_t port = 0;
  std::string expectedFingerprint;
  /** 文本档：完整请求文本（请求行＋headers＋body）。 */
  std::string requestText;
  /** 上传档（upload=true）：定长头文本（含 Content-Length）。 */
  bool upload = false;
  std::string headerText;
  /** fd 直读主档路径（空＋upload＝桥喂档）。 */
  std::string sourcePath;
  uint64_t size = 0;
  /** 桥喂档标记（chunkProvide 供块）。 */
  bool chunked = false;
  /** 响应收拢超时（0＝kPrepareResponseTimeoutMs 缺省）。 */
  int64_t timeoutMs = 0;
};

/** 出站 upload 整数百分比（与 ArkTS 桥喂档同式：四舍五入、100 钳；size 0 → 0）。 */
int OutboundUploadPercent(uint64_t written, uint64_t size);

/**
 * 出站 exchange（设备＝exchange 线程池单元；host＝测试线程直驱 Run）：
 * connect（8s）→TLS 客户端握手（出示本机证书）→握手后 peer 指纹自比
 * （E2 单档：失配即终态不发送）→请求发送（文本一次性/upload 定长头＋
 * 源 fd pread 精确尺寸读/桥喂信用窗 2×1MiB）→响应收拢（ResponseFramer
 * CL/chunked 双框＋malformed fail-closed）→outboundOutcome 事件→关连接。
 * fd 直读档逐块写出后每跨一个整数百分点发 outboundProgress 事件（reqId
 * 键合并快照；终了 100）——出站进度与桥喂档同回调呈现。
 * 取消（Cancel）：关连接，outcome 按取消收尾；对端先闭 EPIPE 静默容错。
 */
class OutboundExchange {
public:
  struct Deps {
    NetSyscall* sys = nullptr;
    TlsEngineFactory tlsFactory;
    EventQueue* queue = nullptr;
  };

  OutboundExchange(ExchangeRequest request, Deps deps);
  ~OutboundExchange();

  OutboundExchange(const OutboundExchange&) = delete;
  OutboundExchange& operator=(const OutboundExchange&) = delete;

  /** exchange 生命周期（阻塞驱动至 outcome 事件后返回）。 */
  void Run();

  /** 桥喂档数据供给（JS 线程调）：true＝受理入窗／false＝信用窗满拒收。 */
  bool ProvideChunk(const uint8_t* data, size_t length);

  /** 出站取消（JS 线程调）：关连接，Run 按 cancelled 收尾。 */
  void Cancel();

  bool Done() const { return done_.load(); }

  /** 请求载荷访问（出站注册表路由消费）。 */
  const ExchangeRequest* request() const { return &request_; }

private:
  void EmitTransportFailure(const std::string& errorText, bool timedOut);
  void EmitOutcome(bool ok, int statusCode, const std::string& responseText,
                   const std::string& bodyText, const std::string& errorText, bool timedOut);
  bool WriteAll(const std::string& text);
  bool WriteAllRaw(const uint8_t* data, size_t length);
  /** 上传 body 发送（fd 直读档；精确尺寸读短读即错；逐整数百分点报进度）。 */
  bool SendUploadBodyFromFile();
  /** 出站进度事件（可合并快照类；percent/bytesWritten/size 三字段）。 */
  void EmitUploadProgress(uint64_t written, int percent);
  /** 上站桥喂档：信用窗消费＋空出通知。 */
  bool SendUploadBodyChunked();
  /**
   * 连接收口（Run 线程与析构共用，重复调用空操作）：成功路径先 TLS 关闭握手
   * （close_notify 写在本连接仍持有的 socket 上）再关 socket；中止路径（传输
   * 失败/取消）不发关闭握手。socket 关闭后不再对 TLS 对象做任何写。
   */
  void CloseConnection();

  ExchangeRequest request_;
  Deps deps_;
  std::unique_ptr<TlsEngine> tls_;
  std::atomic<int> fd_{-1};
  /** 取消时移交的 fd（Cancel 只 shutdown 唤醒阻塞读写，关闭归 CloseConnection）。 */
  std::atomic<int> cancelledFd_{-1};
  std::atomic<bool> aborted_{false};
  std::atomic<bool> cancelled_{false};
  std::atomic<bool> done_{false};

  std::mutex chunkMutex_;
  std::condition_variable chunkCond_;
  std::deque<std::string> chunkWindow_;
  uint64_t chunkedWritten_ = 0;
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_NET_OUTBOUND_H
