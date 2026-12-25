#ifndef AIRLANE_CERT_ISSUER_H
#define AIRLANE_CERT_ISSUER_H

#include <string>

namespace airlane {

/**
 * 证书身份签发单点：RSA-2048 密钥生成 + X509 v3 自签构造。
 *
 * 证书参数全部直钉于实现常量（参数域归证书层，不经 ArkTS 传参）：
 * SHA-256 签名 / CN=alias / EKU serverAuth+clientAuth /
 * keyUsage critical,digitalSignature,keyEncipherment /
 * notBefore=now-86400s、notAfter=now+3650d / 128bit 随机正 serial /
 * BasicConstraints CA:false 非关键 / SAN 不设。
 *
 * 输出 certPem（BEGIN CERTIFICATE）与 keyPem（PKCS#8 BEGIN PRIVATE
 * KEY，TLSSecureOptions 兼容形态）。私钥材料仅经输出参数交付调用方，
 * 零日志零 UI。
 *
 * 任一步失败返回 false，OpenSSL error 串拼入 err（不含 PEM 材料），
 * 调用方显式上抛——零静默降级。
 */
bool IssueIdentity(const std::string& alias, std::string& certPem,
                   std::string& keyPem, std::string& err);

} // namespace airlane

#endif // AIRLANE_CERT_ISSUER_H
