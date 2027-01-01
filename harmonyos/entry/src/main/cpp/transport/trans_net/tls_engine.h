#ifndef AIRLANETRANS_TRANS_NET_TLS_ENGINE_H
#define AIRLANETRANS_TRANS_NET_TLS_ENGINE_H

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "trans_core/digest_if.h"

// host MSVC 工具链无 POSIX ssize_t（设备面由 <sys/types.h> 供给）
#if defined(_MSC_VER)
using ssize_t = long long;
#endif

struct evp_md_ctx_st;

namespace airlanetrans {

/**
 * TLS 会话注入契约（SSL 调用面：每连接一份；host mock 驱动逻辑分支，
 * 设备真实现＝vendored OpenSSL——SSL_CTX 构造/握手/读写/peer 证书 DER
 * SHA-256 摘要）。E2 单档语义：SSL_VERIFY_NONE（握手不验链）＋握手后
 * getRemoteCertificate 指纹自比（失配即终态不发送，判定归消费方）。
 * 读写超时由 socket SO_RCVTIMEO/SO_SNDTIMEO 承载（超时读归 -EAGAIN）。
 */
class TlsEngine {
public:
  virtual ~TlsEngine() = default;

  /** 服务端方向握手（证书/key 在工厂构造时注入）；0 / -errno 形错误码。 */
  virtual int ServerHandshake(int fd) = 0;

  /** 客户端方向握手（出示本机证书）；0 / -errno 形错误码。 */
  virtual int ClientHandshake(int fd) = 0;

  /**
   * 最近一次握手失败的 TLS 库错误文本（OpenSSL 错误队列串＋SSL_get_error 码，
   * 或握手前期失败的阶段名）；无失败或尚未握手＝空串。只含库返回的错误信息
   * ——不含证书、密钥或会话内容。
   */
  virtual std::string HandshakeErrorText() const = 0;

  /** 握手后 peer 证书 DER SHA-256 hex（无证书呈现＝空串——E2 自比判失配）。 */
  virtual std::string PeerFingerprintHex() = 0;

  /** TLS 读；>0 / 0＝EOF / <0＝-errno（-EAGAIN＝超时）。 */
  virtual ssize_t TlsRead(uint8_t* buf, size_t len) = 0;

  /** TLS 写；>0 / <0＝-errno（-EPIPE＝对端先闭静默容错族）。 */
  virtual ssize_t TlsWrite(const uint8_t* buf, size_t len) = 0;

  /** TLS 会话关闭（fd 关闭归 NetSyscall，本调用仅收 SSL 会话态）。 */
  virtual void Shutdown() = 0;
};

/** TLS 引擎工厂（连接级；certPem/keyPem 在工厂闭包内携带）。 */
using TlsEngineFactory = std::function<std::unique_ptr<TlsEngine>()>;

/** vendored OpenSSL 设备真实现工厂（tls_engine.cpp 承载，不进 host 测试目标）。 */
TlsEngineFactory MakeOpenSslTlsEngineFactory(bool serverSide, std::string certPem,
                                             std::string keyPem);

/**
 * SHA-256 摘要 OpenSSL EVP 设备真实现（tls_engine.cpp 承载，不进 host
 * 测试目标）。Digest 后实例终结（EVP 上下文释放），失败归空向量——消费方
 * 空摘要与期望比对即失配（fail-closed）。
 */
class OpenSslSha256Digest : public Sha256Digest {
public:
  OpenSslSha256Digest();
  ~OpenSslSha256Digest() override;

  void Update(const uint8_t* data, size_t length) override;
  std::vector<uint8_t> Digest() override;

private:
  evp_md_ctx_st* ctx_;
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_NET_TLS_ENGINE_H
