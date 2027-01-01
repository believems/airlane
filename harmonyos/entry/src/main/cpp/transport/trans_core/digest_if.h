#ifndef AIRLANETRANS_TRANS_CORE_DIGEST_IF_H
#define AIRLANETRANS_TRANS_CORE_DIGEST_IF_H

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace airlanetrans {

/**
 * SHA-256 增量摘要注入契约：host 单测假件与设备 OpenSSL EVP 真实现两态
 * 同构（trans_core 零真 OpenSSL 依赖，摘要面经本接口注入）。
 */
class Sha256Digest {
public:
  virtual ~Sha256Digest() = default;

  /** 增量喂入（可多次；零长度喂入为 no-op——空块跳写语义由调用方承载）。 */
  virtual void Update(const uint8_t* data, size_t length) = 0;

  /** 终值一次性（32 字节；调用后实例不可再用）。 */
  virtual std::vector<uint8_t> Digest() = 0;
};

/** 摘要器工厂（每次落盘一份；host 注入假件，设备注入 EVP 实现）。 */
using DigestFactory = std::function<std::unique_ptr<Sha256Digest>()>;

/** 字节序列→小写十六进制（摘要呈现单源，无分隔符）。 */
std::string BytesToHex(const uint8_t* data, size_t length);

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_CORE_DIGEST_IF_H
