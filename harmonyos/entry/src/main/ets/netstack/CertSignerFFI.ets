/**
 * 证书签发 FFI 壳（全仓唯一 libairlanecert.so import 落点）：implements
 * CertSigner——issueRaw 调 napi issueIdentity（C++ worker 线程 OpenSSL 签发，
 * ArkTS 线程 resolve {certPem, keyPem} / reject Error）。异常映射 Error 透传
 * 上抛（消息仅含错误描述，零 PEM 内容——私钥零日志纪律）。
 * 设备壳不入 host 测试 import 图（host 注入假签发器）；运行验收归模拟器
 * 冒烟与真机挂起项。
 */
import airlanecert from 'libairlanecert.so';
import { BusinessError } from '@kit.BasicServicesKit';
import { CertSigner, IssuedPemPair } from '../core/identity/IdentityIssuance';

export class CertSignerFFI implements CertSigner {
  async issueRaw(alias: string): Promise<IssuedPemPair> {
    try {
      const pair: IssuedPemPair = await airlanecert.issueIdentity(alias);
      return pair;
    } catch (err) {
      const message: string = (err as BusinessError).message;
      throw new Error(`证书签发失败（NDK）: ${message}`);
    }
  }
}
