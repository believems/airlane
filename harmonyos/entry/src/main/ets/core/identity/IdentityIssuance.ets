/**
 * 证书签发供给契约与产物形态校验（core 纯逻辑，零 kit import，host 可验）：
 * CertSigner 抽象 napi 调用形态（设备真实现=netstack/CertSignerFFI，host 单测
 * 注入假签发器）；validateIssuedPemPair 拦截 FFI 输出损坏——头尾标记成对在位、
 * 双串非空非纯空白、头尾间有内容，任一不满足显式抛错，防坏身份静默入 asset
 * 持久化。深度合法性（DER 结构/签名）归 certFramework 解析链路既有闸。
 * 错误消息只述损坏形态，不含 PEM 内容（私钥零日志纪律）。
 */

/** 签发供给契约：napi 调用形态抽象（alias=证书 CN 值）。 */
export interface CertSigner {
  issueRaw(alias: string): Promise<IssuedPemPair>;
}

/** 签发产物对：证书+私钥 PEM 原文（PKCS#8 形态，TLSSecureOptions 兼容）。 */
export interface IssuedPemPair {
  readonly certPem: string;
  readonly keyPem: string;
}

const CERT_BEGIN = '-----BEGIN CERTIFICATE-----';
const CERT_END = '-----END CERTIFICATE-----';
const KEY_BEGIN = '-----BEGIN PRIVATE KEY-----';
const KEY_END = '-----END PRIVATE KEY-----';

/**
 * 单槽 PEM 块形态校验：整串非纯空白、BEGIN/END 标记成对且顺序正确、
 * 头尾间内容非纯空白——任一不满足抛错（消息只述形态不含 PEM）。
 */
function requirePemBlock(label: string, pem: string, beginMarker: string, endMarker: string): void {
  if (pem.trim() === '') {
    throw new Error(`签发产物损坏：${label} PEM 为空或纯空白`);
  }
  const beginAt: number = pem.indexOf(beginMarker);
  const endAt: number = pem.indexOf(endMarker);
  if (beginAt < 0 || endAt < 0 || endAt < beginAt) {
    throw new Error(`签发产物损坏：${label} PEM 头尾标记缺失或不配对`);
  }
  const body: string = pem.substring(beginAt + beginMarker.length, endAt).trim();
  if (body === '') {
    throw new Error(`签发产物损坏：${label} PEM 头尾间无内容`);
  }
}

/**
 * 签发产物形态校验：证书头尾（BEGIN/END CERTIFICATE）与私钥头尾
 * （BEGIN/END PRIVATE KEY）成对在位、双串非空非纯空白——任一不满足抛错
 * （FFI 输出损坏显式拦截，防静默入 asset 持久化为坏身份）。
 */
export function validateIssuedPemPair(pair: IssuedPemPair): void {
  requirePemBlock('证书', pair.certPem, CERT_BEGIN, CERT_END);
  requirePemBlock('私钥', pair.keyPem, KEY_BEGIN, KEY_END);
}
