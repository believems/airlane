/**
 * asset PIN 存储（双域：对端记忆+本机接收 PIN）：PinStore 四 API 为同步契约，
 * 以内存缓存承载同步面——缓存为消费真值面，save/delete 同步更新缓存+异步落
 * asset（持久面）；构造后 preload() 启动预载对端 PIN 全量入缓存。本机 PIN
 * 独立键，写后即时同步刷新缓存（引擎 pinGate 桥经 ownPin() 同步消费本缓存，
 * 统一缓存架构不设第二缓存）。对端记忆按指纹键（asset 别名=前缀+指纹，索引
 * 条目承载指纹全集供预载枚举）。PIN 值永不入日志/事件/UI 状态。asset 设备
 * API 运行挂模拟器/真机，host 单测经注入 fake asset 面钉缓存同步语义；
 * backend=null 纯内存形态（host/emulator 兜底）。
 * 对端域指纹键口径统一（对齐 registry 归一）：save/load/delete 与预载缓存键
 * 同走 normalizeKey——任意大小写指纹形态的写入/删除互达（asset 别名携归一键，
 * 预载对存量条目同归一入缓存）。
 */
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PinStore } from '../core/security/PeerPinMemory';
import { encodeUtf8, decodeUtf8 } from '../core/Text';
import { normalizeKey } from '../core/discovery/PeerRegistry';

/**
 * asset 持久面注入契约（设备侧 assetPinBackend() 工厂承载真实 asset API，
 * host 注入 fake 钉缓存语义）。对端域按指纹键存取+指纹全集枚举；本机域独立键。
 */
export interface PinAssetBackend {
  loadFingerprints(): Promise<string[]>;
  loadPin(fingerprint: string): Promise<string | null>;
  savePin(fingerprint: string, pin: string): Promise<void>;
  removePin(fingerprint: string): Promise<void>;
  loadOwnPin(): Promise<string | null>;
  saveOwnPin(pin: string): Promise<void>;
  removeOwnPin(): Promise<void>;
}

export class AssetPinStore implements PinStore {
  private backend: PinAssetBackend | null;
  private peerCache: Map<string, string> = new Map();
  private ownPinCache: string | null = null;

  constructor(backend: PinAssetBackend | null) {
    this.backend = backend;
  }

  /** 启动预载：对端 PIN 全量+本机 PIN 入缓存；asset 不可得按未配置容错（fail-open 口径）。 */
  async preload(): Promise<void> {
    const backend: PinAssetBackend | null = this.backend;
    if (backend === null) {
      return;
    }
    try {
      const fingerprints: string[] = await backend.loadFingerprints();
      for (const fingerprint of fingerprints) {
        const pin: string | null = await backend.loadPin(fingerprint);
        if (pin !== null) {
          // 预载条目统一归一键入缓存（原样键别名条目同归一命中后续 load/delete）
          this.peerCache.set(normalizeKey(fingerprint), pin);
        }
      }
      this.ownPinCache = await backend.loadOwnPin();
    } catch (err) {
      // 预载失败缓存留空（读取失败按未配置处理，与接收 PIN 门 fail-open 同口径）
    }
  }

  load(fingerprint: string): string | null {
    const value: string | undefined = this.peerCache.get(normalizeKey(fingerprint));
    return value === undefined ? null : value;
  }

  save(fingerprint: string, pin: string): void {
    const key: string = normalizeKey(fingerprint);
    this.peerCache.set(key, pin);
    const backend: PinAssetBackend | null = this.backend;
    if (backend !== null) {
      backend.savePin(key, pin).catch((): void => {
        // 落库异常静默兜底（缓存真值面已生效，不炸同步调用路径）
      });
    }
  }

  delete(fingerprint: string): void {
    const key: string = normalizeKey(fingerprint);
    this.peerCache.delete(key);
    const backend: PinAssetBackend | null = this.backend;
    if (backend !== null) {
      backend.removePin(key).catch((): void => {
        // 落库异常静默兜底（缓存真值面已失效）
      });
    }
  }

  listFingerprints(): string[] {
    return Array.from(this.peerCache.keys());
  }

  /** 本机 PIN 缓存同步读面（pinGate 桥消费，与 storeOwnPin 写同一缓存）。 */
  ownPin(): string | null {
    return this.ownPinCache;
  }

  async storeOwnPin(pin: string): Promise<void> {
    this.ownPinCache = pin;
    const backend: PinAssetBackend | null = this.backend;
    if (backend !== null) {
      await backend.saveOwnPin(pin);
    }
  }

  async loadOwnPin(): Promise<string | null> {
    return this.ownPinCache;
  }

  async deleteOwnPin(): Promise<void> {
    this.ownPinCache = null;
    const backend: PinAssetBackend | null = this.backend;
    if (backend !== null) {
      await backend.removeOwnPin();
    }
  }
}

const PEER_PIN_ALIAS_PREFIX = 'airlane_peer_pin_';
const PEER_PIN_INDEX_ALIAS = 'airlane_peer_pin_index';
const OWN_PIN_ALIAS = 'airlane_own_pin';

async function readSecret(alias: string): Promise<string | null> {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, encodeUtf8(alias));
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  let results: asset.AssetMap[];
  try {
    results = await asset.query(query);
  } catch (err) {
    if ((err as BusinessError).code === asset.ErrorCode.NOT_FOUND) {
      return null;
    }
    throw err as Error;
  }
  if (results.length === 0) {
    return null;
  }
  const secret: asset.Value | undefined = results[0].get(asset.Tag.SECRET);
  return secret === undefined ? null : decodeUtf8(secret as Uint8Array);
}

async function writeSecret(alias: string, secret: string): Promise<void> {
  const attrs: asset.AssetMap = new Map();
  attrs.set(asset.Tag.ALIAS, encodeUtf8(alias));
  attrs.set(asset.Tag.SECRET, encodeUtf8(secret));
  attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
  attrs.set(asset.Tag.AUTH_TYPE, asset.AuthType.NONE);
  attrs.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
  attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  await asset.add(attrs);
}

async function removeSecret(alias: string): Promise<void> {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, encodeUtf8(alias));
  try {
    await asset.remove(query);
  } catch (err) {
    if ((err as BusinessError).code === asset.ErrorCode.NOT_FOUND) {
      return;
    }
    throw err as Error;
  }
}

/**
 * 设备侧 asset 持久面：对端 PIN 按指纹键条目+索引条目（指纹全集 JSON）承载
 * 预载枚举；写操作经串行链定序（索引读改写不交叠）。PIN 值只入 SECRET 字节域。
 */
class AssetPinBackend implements PinAssetBackend {
  private writeChain: Promise<void> = Promise.resolve();

  async loadFingerprints(): Promise<string[]> {
    const json: string | null = await readSecret(PEER_PIN_INDEX_ALIAS);
    if (json === null) {
      return [];
    }
    let parsed: Object;
    try {
      parsed = JSON.parse(json) as Object;
    } catch (err) {
      return [];
    }
    if (!Array.isArray(parsed)) {
      return [];
    }
    const fingerprints: string[] = [];
    for (const item of (parsed as Object[])) {
      if (typeof item === 'string') {
        fingerprints.push(item as string);
      }
    }
    return fingerprints;
  }

  async loadPin(fingerprint: string): Promise<string | null> {
    return await readSecret(PEER_PIN_ALIAS_PREFIX + fingerprint);
  }

  async savePin(fingerprint: string, pin: string): Promise<void> {
    await this.enqueue(async (): Promise<void> => {
      await writeSecret(PEER_PIN_ALIAS_PREFIX + fingerprint, pin);
      const fingerprints: string[] = await this.loadFingerprints();
      if (fingerprints.indexOf(fingerprint) < 0) {
        fingerprints.push(fingerprint);
        await writeSecret(PEER_PIN_INDEX_ALIAS, JSON.stringify(fingerprints));
      }
    });
  }

  async removePin(fingerprint: string): Promise<void> {
    await this.enqueue(async (): Promise<void> => {
      await removeSecret(PEER_PIN_ALIAS_PREFIX + fingerprint);
      const fingerprints: string[] = (await this.loadFingerprints()).filter(
        (candidate: string): boolean => candidate !== fingerprint);
      await writeSecret(PEER_PIN_INDEX_ALIAS, JSON.stringify(fingerprints));
    });
  }

  async loadOwnPin(): Promise<string | null> {
    return await readSecret(OWN_PIN_ALIAS);
  }

  async saveOwnPin(pin: string): Promise<void> {
    await this.enqueue(async (): Promise<void> => {
      await writeSecret(OWN_PIN_ALIAS, pin);
    });
  }

  async removeOwnPin(): Promise<void> {
    await this.enqueue(async (): Promise<void> => {
      await removeSecret(OWN_PIN_ALIAS);
    });
  }

  /** 写串行链：前序落定（成败均）后执行本次，索引读改写不交叠。 */
  private enqueue(operation: () => Promise<void>): Promise<void> {
    const next: Promise<void> = this.writeChain.then(operation, operation);
    this.writeChain = next.catch((): void => {
      // 链上异常不阻断后续写（本次异常经 next 上抛给调用方）
    });
    return next;
  }
}

/** 设备侧 asset 持久面工厂（EntryAbility/AppHost 装配消费）。 */
export function assetPinBackend(): PinAssetBackend {
  return new AssetPinBackend();
}