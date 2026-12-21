import { PocDeviceInfo } from './PocDeviceInfo';

export interface PocPeerRecord {
  info: PocDeviceInfo;
  address: string;
  lastSeenMs: number;
}

/**
 * 对端注册表：指纹键控、lastSeen 更新、变更回调直推 UI。
 */
export class PocPeerRegistry {
  private peers: Map<string, PocPeerRecord> = new Map();
  private listener: (() => void) | null = null;

  setListener(listener: (() => void) | null): void {
    this.listener = listener;
  }

  upsert(info: PocDeviceInfo, address: string): void {
    this.peers.set(info.fingerprint, {
      info: info,
      address: address,
      lastSeenMs: Date.now()
    });
    const listener = this.listener;
    if (listener !== null) {
      listener();
    }
  }

  snapshot(): PocPeerRecord[] {
    return Array.from(this.peers.values());
  }

  size(): number {
    return this.peers.size;
  }
}
