#include "tls_engine.h"

#include <cerrno>

#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>

#include "trans_core/digest_if.h"

namespace airlanetrans {

namespace {

/** OpenSSL 错误串化（SSL_get_error＋ERR_error_string_n；诊断零吞错）。 */
std::string SslErrorText(int sslError) {
  unsigned long code = ERR_get_error();
  char buffer[256] = {0};
  if (code != 0) {
    ERR_error_string_n(code, buffer, sizeof(buffer));
    return std::string(buffer) + " (ssl_error " + std::to_string(sslError) + ")";
  }
  switch (sslError) {
    case SSL_ERROR_ZERO_RETURN:
      return "ssl zero return";
    case SSL_ERROR_SYSCALL:
      return "ssl syscall (errno " + std::to_string(errno) + ")";
    case SSL_ERROR_WANT_READ:
    case SSL_ERROR_WANT_WRITE:
      return "ssl timeout";
    default:
      return "ssl error " + std::to_string(sslError);
  }
}

/** 握手前期失败的阶段文本：阶段名＋OpenSSL 错误队列首项（无则 unknown）。 */
std::string StageErrorText(const char* stage) {
  const unsigned long code = ERR_get_error();
  char buffer[256] = {0};
  if (code != 0) {
    ERR_error_string_n(code, buffer, sizeof(buffer));
  }
  return std::string(stage) + ": " + (code != 0 ? buffer : "unknown");
}

int SslIoResult(int sslError, int sysErrno) {
  switch (sslError) {
    case SSL_ERROR_ZERO_RETURN:
      return 0; // EOF
    case SSL_ERROR_WANT_READ:
    case SSL_ERROR_WANT_WRITE:
      // socket 超时（SO_RCVTIMEO/SO_SNDTIMEO）映射为 -EAGAIN（停摆判定单源）
      return -EAGAIN;
    case SSL_ERROR_SYSCALL:
      if (sysErrno == EINTR) {
        return -EINTR;
      }
      if (sysErrno == EPIPE || sysErrno == ECONNRESET) {
        return -sysErrno;
      }
      return sysErrno != 0 ? -sysErrno : -EIO;
    default:
      return -EIO;
  }
}

} // namespace

/** vendored OpenSSL 设备真实现（不进 host 测试目标）。 */
class OpenSslTlsEngine : public TlsEngine {
public:
  OpenSslTlsEngine(bool serverSide, std::string certPem, std::string keyPem)
      : serverSide_(serverSide), certPem_(std::move(certPem)), keyPem_(std::move(keyPem)) {}

  ~OpenSslTlsEngine() override {
    if (ssl_ != nullptr) {
      SSL_free(ssl_);
    }
    if (ctx_ != nullptr) {
      SSL_CTX_free(ctx_);
    }
  }

  int ServerHandshake(int fd) override {
    return HandshakeWith(TLS_server_method(), fd);
  }

  int ClientHandshake(int fd) override {
    return HandshakeWith(TLS_client_method(), fd);
  }

  std::string HandshakeErrorText() const override {
    return handshakeErrorText_;
  }

  std::string PeerFingerprintHex() override {
    if (ssl_ == nullptr) {
      return std::string();
    }
    X509* peer = SSL_get1_peer_certificate(ssl_);
    if (peer == nullptr) {
      return std::string();
    }
    unsigned char digest[EVP_MAX_MD_SIZE] = {0};
    unsigned int digestLen = 0;
    const bool ok = X509_digest(peer, EVP_sha256(), digest, &digestLen) == 1;
    X509_free(peer);
    if (!ok) {
      return std::string();
    }
    return BytesToHex(digest, digestLen);
  }

  ssize_t TlsRead(uint8_t* buf, size_t len) override {
    if (ssl_ == nullptr) {
      return -EBADF;
    }
    ERR_clear_error();
    const int n = SSL_read(ssl_, buf, static_cast<int>(len));
    if (n > 0) {
      return n;
    }
    const int sslError = SSL_get_error(ssl_, n);
    if (sslError == SSL_ERROR_ZERO_RETURN) {
      return 0;
    }
    return SslIoResult(sslError, errno);
  }

  ssize_t TlsWrite(const uint8_t* buf, size_t len) override {
    if (ssl_ == nullptr) {
      return -EBADF;
    }
    ERR_clear_error();
    const int n = SSL_write(ssl_, buf, static_cast<int>(len));
    if (n > 0) {
      return n;
    }
    const int sslError = SSL_get_error(ssl_, n);
    return SslIoResult(sslError, errno);
  }

  void Shutdown() override {
    if (ssl_ != nullptr) {
      SSL_shutdown(ssl_);
    }
  }

private:
  /** 握手全程：上下文构造→证书装载→公共配置→握手；每一步失败留阶段/库错误文本。 */
  int HandshakeWith(const SSL_METHOD* method, int fd) {
    handshakeErrorText_.clear();
    ctx_ = SSL_CTX_new(method);
    if (ctx_ == nullptr) {
      handshakeErrorText_ = StageErrorText("SSL_CTX_new");
      return -EIO;
    }
    if (!LoadCertificate()) {
      handshakeErrorText_ = StageErrorText("certificate load");
      return -EIO;
    }
    if (!ConfigureCommon()) {
      handshakeErrorText_ = StageErrorText("configure");
      return -EIO;
    }
    // E2 单档：握手不验链（SSL_VERIFY_NONE）＋握手后自比（PeerFingerprintHex）
    SSL_CTX_set_verify(ctx_, SSL_VERIFY_NONE, nullptr);
    return Handshake(fd);
  }

  bool LoadCertificate() {
    BIO* certBio = BIO_new_mem_buf(certPem_.data(), static_cast<int>(certPem_.size()));
    BIO* keyBio = BIO_new_mem_buf(keyPem_.data(), static_cast<int>(keyPem_.size()));
    if (certBio == nullptr || keyBio == nullptr) {
      if (certBio != nullptr) BIO_free(certBio);
      if (keyBio != nullptr) BIO_free(keyBio);
      return false;
    }
    X509* cert = PEM_read_bio_X509(certBio, nullptr, nullptr, nullptr);
    EVP_PKEY* key = PEM_read_bio_PrivateKey(keyBio, nullptr, nullptr, nullptr);
    BIO_free(certBio);
    BIO_free(keyBio);
    if (cert == nullptr || key == nullptr) {
      if (cert != nullptr) X509_free(cert);
      if (key != nullptr) EVP_PKEY_free(key);
      return false;
    }
    const bool ok = SSL_CTX_use_certificate(ctx_, cert) == 1 &&
                    SSL_CTX_use_PrivateKey(ctx_, key) == 1;
    X509_free(cert);
    EVP_PKEY_free(key);
    return ok;
  }

  bool ConfigureCommon() {
    SSL_CTX_set_min_proto_version(ctx_, TLS1_2_VERSION);
    return true;
  }

  int Handshake(int fd) {
    ssl_ = SSL_new(ctx_);
    if (ssl_ == nullptr) {
      return -EIO;
    }
    SSL_set_fd(ssl_, fd);
    ERR_clear_error();
    const int result = SSL_connect_or_accept();
    if (result != 1) {
      handshakeErrorText_ = SslErrorText(SSL_get_error(ssl_, result));
      SSL_free(ssl_);
      ssl_ = nullptr;
      return -EIO;
    }
    return 0;
  }

  int SSL_connect_or_accept() {
    return serverSide_ ? SSL_accept(ssl_) : SSL_connect(ssl_);
  }

  bool serverSide_;
  std::string certPem_;
  std::string keyPem_;
  SSL_CTX* ctx_ = nullptr;
  SSL* ssl_ = nullptr;
  std::string handshakeErrorText_;
};

TlsEngineFactory MakeOpenSslTlsEngineFactory(bool serverSide, std::string certPem,
                                             std::string keyPem) {
  return [serverSide, certPem = std::move(certPem), keyPem = std::move(keyPem)]() mutable {
    return std::unique_ptr<TlsEngine>(
        new OpenSslTlsEngine(serverSide, certPem, keyPem));
  };
}

OpenSslSha256Digest::OpenSslSha256Digest() : ctx_(EVP_MD_CTX_new()) {
  if (ctx_ != nullptr && EVP_DigestInit_ex(ctx_, EVP_sha256(), nullptr) != 1) {
    EVP_MD_CTX_free(ctx_);
    ctx_ = nullptr;
  }
}

OpenSslSha256Digest::~OpenSslSha256Digest() {
  if (ctx_ != nullptr) {
    EVP_MD_CTX_free(ctx_);
  }
}

void OpenSslSha256Digest::Update(const uint8_t* data, size_t length) {
  if (ctx_ == nullptr || length == 0) {
    return;
  }
  EVP_DigestUpdate(ctx_, data, length);
}

std::vector<uint8_t> OpenSslSha256Digest::Digest() {
  if (ctx_ == nullptr) {
    return std::vector<uint8_t>();
  }
  std::vector<uint8_t> out(SHA256_DIGEST_LENGTH, 0);
  unsigned int outLen = 0;
  const bool ok = EVP_DigestFinal_ex(ctx_, out.data(), &outLen) == 1;
  EVP_MD_CTX_free(ctx_);
  ctx_ = nullptr;
  if (!ok || outLen != SHA256_DIGEST_LENGTH) {
    return std::vector<uint8_t>();
  }
  return out;
}

} // namespace airlanetrans
