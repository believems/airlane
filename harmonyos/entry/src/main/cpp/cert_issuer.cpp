// 证书身份签发单点实现：OpenSSL X509 构造，参数全部直钉常量
// （参数域归证书层，不经 ArkTS 传参）。私钥材料零日志零 UI——
// 仅经输出参数交付；失败路径 err 只含 OpenSSL error 串，不含 PEM。
#include "cert_issuer.h"

#include <openssl/bio.h>
#include <openssl/bn.h>
#include <openssl/crypto.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/rand.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>

#include <memory>

namespace airlane {
namespace {

// 证书参数单源（D-D+P9 参数表，零运行时可配项）。
constexpr int kRsaKeyBits = 2048;
constexpr long kNotBeforeBackdateSeconds = 86400;      // now-1d，防设备时钟偏差
constexpr long kValiditySeconds = 3650L * 86400L;      // 3650 天
constexpr int kSerialBytes = 16;                       // 128bit 随机正整数
constexpr const char* kBasicConstraints = "CA:FALSE";  // 非关键，TLS 端证书惯例
constexpr const char* kKeyUsage = "critical,digitalSignature,keyEncipherment";
constexpr const char* kExtKeyUsage = "serverAuth,clientAuth";
// SAN 不设（E2 指纹校验不消费 SAN）；SubjectKeyIdentifier 不设。

struct PkeyCtxFree {
    void operator()(EVP_PKEY_CTX* p) const { EVP_PKEY_CTX_free(p); }
};
struct PkeyFree {
    void operator()(EVP_PKEY* p) const { EVP_PKEY_free(p); }
};
struct X509Free {
    void operator()(X509* p) const { X509_free(p); }
};
struct BioFree {
    void operator()(BIO* p) const { BIO_free(p); }
};
struct BnFree {
    void operator()(BIGNUM* p) const { BN_free(p); }
};
struct Asn1IntegerFree {
    void operator()(ASN1_INTEGER* p) const { ASN1_INTEGER_free(p); }
};

// OpenSSL error 链拼串（仅错误串，不含任何 PEM 材料）。
void AppendOpenSslErrors(std::string& err)
{
    char buf[256];
    unsigned long code = 0;
    while ((code = ERR_get_error()) != 0) {
        ERR_error_string_n(code, buf, sizeof(buf));
        if (!err.empty()) {
            err += "; ";
        }
        err += buf;
    }
}

// BIO_s_mem 内容导出为 std::string；导出后清零 BIO 缓冲（私钥材料卫生）。
bool ExportBioToString(BIO* bio, std::string& out)
{
    char* data = nullptr;
    long len = BIO_get_mem_data(bio, &data);
    if (len <= 0 || data == nullptr) {
        return false;
    }
    out.assign(data, static_cast<size_t>(len));
    OPENSSL_cleanse(data, static_cast<size_t>(len));
    return true;
}

} // namespace

bool IssueIdentity(const std::string& alias, std::string& certPem,
                   std::string& keyPem, std::string& err)
{
    certPem.clear();
    keyPem.clear();
    err.clear();
    ERR_clear_error();

    // 失败统一出口：清空产物（私钥缓冲清零），err 拼 OpenSSL error 链。
    auto fail = [&](const char* step) -> bool {
        if (!keyPem.empty()) {
            OPENSSL_cleanse(&keyPem[0], keyPem.size());
        }
        certPem.clear();
        keyPem.clear();
        err = step;
        AppendOpenSslErrors(err);
        return false;
    };

    // RSA-2048 密钥生成（EVP_PKEY keygen）。
    std::unique_ptr<EVP_PKEY_CTX, PkeyCtxFree> kctx(
        EVP_PKEY_CTX_new_id(EVP_PKEY_RSA, nullptr));
    if (!kctx) {
        return fail("RSA 密钥上下文创建失败");
    }
    if (EVP_PKEY_keygen_init(kctx.get()) != 1) {
        return fail("RSA keygen 初始化失败");
    }
    if (EVP_PKEY_CTX_set_rsa_keygen_bits(kctx.get(), kRsaKeyBits) <= 0) {
        return fail("RSA 位长设置失败");
    }
    EVP_PKEY* rawKey = nullptr;
    if (EVP_PKEY_keygen(kctx.get(), &rawKey) != 1 || rawKey == nullptr) {
        return fail("RSA-2048 密钥生成失败");
    }
    std::unique_ptr<EVP_PKEY, PkeyFree> pkey(rawKey);

    // X509 v3 骨架。
    std::unique_ptr<X509, X509Free> cert(X509_new());
    if (!cert) {
        return fail("X509 创建失败");
    }
    if (X509_set_version(cert.get(), 2) != 1) {  // 2 = v3
        return fail("X509 版本设置失败");
    }

    // serial：128bit 随机正整数（首字节高位清零保正号）。
    unsigned char serialBytes[kSerialBytes] = {0};
    if (RAND_bytes(serialBytes, kSerialBytes) != 1) {
        return fail("serial 随机数生成失败");
    }
    serialBytes[0] &= 0x7F;
    std::unique_ptr<BIGNUM, BnFree> serialBn(
        BN_bin2bn(serialBytes, kSerialBytes, nullptr));
    OPENSSL_cleanse(serialBytes, sizeof(serialBytes));
    if (!serialBn || BN_is_zero(serialBn.get())) {
        return fail("serial 构造失败");
    }
    std::unique_ptr<ASN1_INTEGER, Asn1IntegerFree> serial(
        BN_to_ASN1_INTEGER(serialBn.get(), nullptr));
    if (!serial || X509_set_serialNumber(cert.get(), serial.get()) != 1) {
        return fail("serial 设置失败");
    }

    // subject=issuer=CN=alias（自签同名；alias=设备别名，调用方供给）。
    X509_NAME* name = X509_get_subject_name(cert.get());
    if (X509_NAME_add_entry_by_txt(
            name, "CN", MBSTRING_UTF8,
            reinterpret_cast<const unsigned char*>(alias.c_str()),
            static_cast<int>(alias.size()), -1, 0) != 1) {
        return fail("subject CN 设置失败");
    }
    if (X509_set_issuer_name(cert.get(), name) != 1) {
        return fail("issuer 设置失败");
    }

    // 有效期：notBefore=now-86400s、notAfter=now+3650d。
    if (X509_gmtime_adj(X509_getm_notBefore(cert.get()),
                        -kNotBeforeBackdateSeconds) == nullptr) {
        return fail("notBefore 设置失败");
    }
    if (X509_gmtime_adj(X509_getm_notAfter(cert.get()),
                        kValiditySeconds) == nullptr) {
        return fail("notAfter 设置失败");
    }

    // X509 v3 扩展（string 形态构造；自签上下文 issuer=subject=cert）。
    X509V3_CTX v3ctx;
    X509V3_set_ctx_nodb(&v3ctx);
    X509V3_set_ctx(&v3ctx, cert.get(), cert.get(), nullptr, nullptr, 0);
    const struct {
        int nid;
        const char* value;
    } extensions[] = {
        { NID_basic_constraints, kBasicConstraints },
        { NID_key_usage, kKeyUsage },
        { NID_ext_key_usage, kExtKeyUsage },
    };
    for (const auto& spec : extensions) {
        X509_EXTENSION* ext =
            X509V3_EXT_conf_nid(nullptr, &v3ctx, spec.nid, spec.value);
        if (ext == nullptr) {
            return fail("X509 扩展构造失败");
        }
        int added = X509_add_ext(cert.get(), ext, -1);
        X509_EXTENSION_free(ext);
        if (added != 1) {
            return fail("X509 扩展添加失败");
        }
    }

    // 公钥绑定 + SHA-256 自签。
    if (X509_set_pubkey(cert.get(), pkey.get()) != 1) {
        return fail("公钥设置失败");
    }
    if (X509_sign(cert.get(), pkey.get(), EVP_sha256()) == 0) {
        return fail("X509 SHA-256 签名失败");
    }

    // PEM 双串导出：证书 BEGIN CERTIFICATE；私钥 PKCS#8 BEGIN PRIVATE KEY
    // （PEM_write_bio_PrivateKey 无加密参数即 PKCS#8 形态，
    // TLSSecureOptions 兼容实证）。
    std::unique_ptr<BIO, BioFree> certBio(BIO_new(BIO_s_mem()));
    if (!certBio || PEM_write_bio_X509(certBio.get(), cert.get()) != 1) {
        return fail("证书 PEM 导出失败");
    }
    if (!ExportBioToString(certBio.get(), certPem)) {
        return fail("证书 PEM 读取失败");
    }

    std::unique_ptr<BIO, BioFree> keyBio(BIO_new(BIO_s_mem()));
    if (!keyBio ||
        PEM_write_bio_PrivateKey(keyBio.get(), pkey.get(), nullptr, nullptr,
                                 0, nullptr, nullptr) != 1) {
        return fail("私钥 PEM 导出失败");
    }
    if (!ExportBioToString(keyBio.get(), keyPem)) {
        return fail("私钥 PEM 读取失败");
    }
    return true;
}

} // namespace airlane
