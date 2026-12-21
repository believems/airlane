/**
 * 发送侧按对端指纹 PIN 记忆（B 稿 §8.1 母本四 API 语义）：
 * loadPin/savePin/deletePin/listPinnedFingerprints 薄委托注入存储；
 * 401 自动作废记忆（对端改 PIN 场景），返回值供编排层决定是否重弹。
 * 存储经 PinStore 注入（设备侧 asset 按指纹键实现后置）；
 * PIN 值永不入日志/事件/错误消息。
 */

export interface PinStore {
  load(fingerprint: string): string | null;
  save(fingerprint: string, pin: string): void;
  delete(fingerprint: string): void;
  listFingerprints(): string[];
}

export class PeerPinMemory {
  private store: PinStore;

  constructor(store: PinStore) {
    this.store = store;
  }

  loadPin(fingerprint: string): string | null {
    return this.store.load(fingerprint);
  }

  savePin(fingerprint: string, pin: string): void {
    this.store.save(fingerprint, pin);
  }

  deletePin(fingerprint: string): void {
    this.store.delete(fingerprint);
  }

  listPinnedFingerprints(): string[] {
    return this.store.listFingerprints();
  }

  /**
   * 401 自动作废：删记忆并返回删除前是否存在记忆——true 表示对端改 PIN
   * 后旧记忆失效（编排层重弹），false 表示本就无记忆。
   */
  invalidateOnUnauthorized(fingerprint: string): boolean {
    const hadMemory: boolean = this.store.load(fingerprint) !== null;
    this.store.delete(fingerprint);
    return hadMemory;
  }
}
