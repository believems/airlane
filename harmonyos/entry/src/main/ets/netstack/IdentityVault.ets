/**
 * 身份保险库（netstack 设备 API 薄壳，implements IdentitySource）：私钥+证书
 * 入 @ohos.security.asset 持久化，身份恒定防指纹漂移；首启动经注入 CertIssuer
 * 签发（D1 甲：本批落注入接口+预置证书联调，NDK OpenSSL FFI 真机批前补齐）。
 * 加载失败显式呈报不静默重建（防重启后指纹漂移被对端当伪装）；出站需明文 key
 * 文件时 asset 取出落沙箱临时文件+用后即删（B 稿 §7.3 工程权衡）。
 * 设备 API 运行验收挂真机，host 侧只保编译。
 */
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { cert } from '@kit.DeviceCertificateKit';
import { asset } from '@kit.AssetStoreKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { IdentitySource } from '../core/identity/IdentitySource';
import { encodeUtf8, decodeUtf8 } from '../core/Text';
import { CryptoDigestSource, fingerprintOfEncodingBlob } from './CertDigest';

const IDENTITY_ASSET_ALIAS = 'airlane-identity';
const ASSET_NOT_FOUND = 24000002;
const OUTBOUND_KEY_FILENAME = 'airlane-outbound-key.pem';

/**
 * 证书签发注入面（D1 甲）：issue 返回身份三元组（与 IdentitySource 同契约）。
 * 预置证书联调实现挂 poc/ 侧接线；NDK OpenSSL FFI 单点真机批前补齐。
 */
export interface CertIssuer {
  issue(alias: string): Promise<IdentitySource>;
}

interface StoredIdentity {
  certPem: string;
  keyPem: string;
}

export class IdentityVault implements IdentitySource {
  private issuer: CertIssuer;
  private context: common.UIAbilityContext | null = null;
  private certPemValue: string = '';
  private keyPemValue: string = '';
  private fingerprintHexValue: string = '';

  constructor(issuer: CertIssuer) {
    this.issuer = issuer;
  }

  get certPem(): string {
    return this.certPemValue;
  }

  get keyPem(): string {
    return this.keyPemValue;
  }

  get fingerprintHex(): string {
    return this.fingerprintHexValue;
  }

  /**
   * 加载身份：asset 命中→取既有证书/密钥（恒定）；未找到（24000002）→首启动
   * 经 CertIssuer 签发入 asset；其余查询错误显式上抛不静默重建。指纹以证书
   * 实际 DER SHA-256 为准（防签发返回值与证书不一致）。
   */
  async load(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    const existing: StoredIdentity | null = await this.queryAsset();
    if (existing !== null) {
      this.certPemValue = existing.certPem;
      this.keyPemValue = existing.keyPem;
    } else {
      const issued: IdentitySource = await this.issuer.issue(IDENTITY_ASSET_ALIAS);
      this.certPemValue = issued.certPem;
      this.keyPemValue = issued.keyPem;
      await this.storeAsset(issued.certPem, issued.keyPem);
    }
    const blob: cert.EncodingBlob = {
      data: encodeUtf8(this.certPemValue),
      encodingFormat: cert.EncodingFormat.FORMAT_PEM
    };
    this.fingerprintHexValue = await fingerprintOfEncodingBlob(blob, new CryptoDigestSource());
  }

  /**
   * 出站明文 key 落沙箱临时文件（http 模块 clientCert 需文件路径形态）：
   * 返回路径，调用方用后即调 cleanupKeyFile 删除。
   */
  async materializeKeyFile(): Promise<string> {
    const context = this.context;
    if (context === null) {
      throw new Error('身份未加载，无法落 key 文件');
    }
    const path: string = `${context.cacheDir}/${OUTBOUND_KEY_FILENAME}`;
    const file: fs.File = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, this.keyPemValue);
    } finally {
      fs.closeSync(file);
    }
    return path;
  }

  /** 用后即删：清理沙箱明文 key 残件（尽力而为，失败不阻断）。 */
  cleanupKeyFile(path: string): void {
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (err) {
      // 残件删除失败不再上抛（清理尽力而为）
    }
  }

  private async queryAsset(): Promise<StoredIdentity | null> {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, encodeUtf8(IDENTITY_ASSET_ALIAS));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    let results: asset.AssetMap[];
    try {
      results = await asset.query(query);
    } catch (err) {
      const code: number = (err as BusinessError).code;
      if (code === ASSET_NOT_FOUND) {
        return null;
      }
      throw new Error(`身份加载失败（asset 查询 code=${code}），不静默重建: ${(err as Error).message}`);
    }
    if (results.length === 0) {
      return null;
    }
    const item: asset.AssetMap = results[0];
    const keyBytes = item.get(asset.Tag.SECRET);
    const certBytes = item.get(asset.Tag.DATA_LABEL_NORMAL_1);
    if (keyBytes === undefined || certBytes === undefined) {
      throw new Error('身份记录不完整（缺密钥/证书），不静默重建');
    }
    const stored: StoredIdentity = {
      certPem: decodeUtf8(certBytes as Uint8Array),
      keyPem: decodeUtf8(keyBytes as Uint8Array)
    };
    return stored;
  }

  private async storeAsset(certPem: string, keyPem: string): Promise<void> {
    const attrs: asset.AssetMap = new Map();
    attrs.set(asset.Tag.ALIAS, encodeUtf8(IDENTITY_ASSET_ALIAS));
    attrs.set(asset.Tag.SECRET, encodeUtf8(keyPem));
    attrs.set(asset.Tag.DATA_LABEL_NORMAL_1, encodeUtf8(certPem));
    attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    attrs.set(asset.Tag.AUTH_TYPE, asset.AuthType.NONE);
    attrs.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    await asset.add(attrs);
  }
}
