/**
 * 对端注册表（发现域设备表）：指纹键控（trim+lowercase 归一键，与
 * isOwnAnnouncement/fingerprintsMatch 容错口径一致），upsert 更新 lastSeen
 * 并保留信任/收藏位；自滤——本机 announce 不入表（防自我发现，B 稿 §2）；
 * 信任与 PIN 记忆相互独立（B 稿 §10 设备表口径：取消信任不清 PIN）。
 * 时钟可注入（host 单测假时钟钉 lastSeen）。
 */
import { DeviceInfo, isOwnAnnouncement } from './DeviceInfo';

export interface PeerRecord {
  info: DeviceInfo;
  address: string;
  lastSeenMs: number;
  trusted: boolean;
  favorite: boolean;
}

export function normalizeKey(fingerprint: string): string {
  return fingerprint.trim().toLowerCase();
}

/** 「从未见到」的 lastSeen 哨兵：任意时钟值下均判离线并进入离线重探。 */
export const NEVER_SEEN_MS: number = Number.NEGATIVE_INFINITY;

export class PeerRegistry {
  private peers: Map<string, PeerRecord> = new Map();
  private clock: () => number;
  private ownFingerprint: string;

  constructor(clock: (() => number) | null, ownFingerprint: string) {
    this.clock = clock !== null ? clock : (): number => Date.now();
    this.ownFingerprint = ownFingerprint;
  }

  /**
   * 指纹键控 upsert：自滤命中返回 false 不入表；新记录信任/收藏默认 false；
   * 既有记录刷新 info/address/lastSeen，信任/收藏位保留。
   */
  upsert(info: DeviceInfo, address: string): boolean {
    if (isOwnAnnouncement(info, this.ownFingerprint)) {
      return false;
    }
    const key: string = normalizeKey(info.fingerprint);
    const existing: PeerRecord | undefined = this.peers.get(key);
    if (existing === undefined) {
      const record: PeerRecord = {
        info: info,
        address: address,
        lastSeenMs: this.clock(),
        trusted: false,
        favorite: false
      };
      this.peers.set(key, record);
    } else {
      existing.info = info;
      existing.address = address;
      existing.lastSeenMs = this.clock();
    }
    return true;
  }

  /**
   * 离线回填：表中无记录时以「从未见到」形态入表（lastSeenMs＝负无穷→恒离线、
   * 必入离线重探），信任/收藏默认 false；已有记录（在线或重探已回填）不动。
   * 手动添加对端的重启重建用——连接参数取自备注落库值，名称由重探实报信息替换。
   */
  seedOffline(info: DeviceInfo, address: string): boolean {
    if (isOwnAnnouncement(info, this.ownFingerprint)) {
      return false;
    }
    const key: string = normalizeKey(info.fingerprint);
    if (this.peers.has(key)) {
      return false;
    }
    const record: PeerRecord = {
      info: info,
      address: address,
      lastSeenMs: NEVER_SEEN_MS,
      trusted: false,
      favorite: false
    };
    this.peers.set(key, record);
    return true;
  }

  /** 信任位设置（未知指纹无记录可置，静默忽略）。 */
  setTrusted(fingerprint: string, trusted: boolean): void {
    const record: PeerRecord | undefined = this.peers.get(normalizeKey(fingerprint));
    if (record !== undefined) {
      record.trusted = trusted;
    }
  }

  /** 收藏位设置（未知指纹无记录可置，静默忽略）。 */
  setFavorite(fingerprint: string, favorite: boolean): void {
    const record: PeerRecord | undefined = this.peers.get(normalizeKey(fingerprint));
    if (record !== undefined) {
      record.favorite = favorite;
    }
  }

  /**
   * 彻底忘记：归一键删除整条记录（信任/收藏内联于记录，删除即三清）；
   * 不存在返回 false；本机指纹自滤保证永不在表，删除自然 false。
   */
  remove(fingerprint: string): boolean {
    return this.peers.delete(normalizeKey(fingerprint));
  }

  isTrusted(fingerprint: string): boolean {
    const record: PeerRecord | undefined = this.peers.get(normalizeKey(fingerprint));
    return record !== undefined && record.trusted;
  }

  get(fingerprint: string): PeerRecord | null {
    const record: PeerRecord | undefined = this.peers.get(normalizeKey(fingerprint));
    return record === undefined ? null : record;
  }

  snapshot(): PeerRecord[] {
    return Array.from(this.peers.values());
  }

  size(): number {
    return this.peers.size;
  }
}