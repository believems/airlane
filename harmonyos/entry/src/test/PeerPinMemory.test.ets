import { describe, it, expect } from '@ohos/hypium';
import { PinStore, PeerPinMemory } from '../main/ets/core/security/PeerPinMemory';

/**
 * 内存 fake PinStore：host 单测存储注入形态（设备侧 asset 实现后置），
 * 按指纹键控存取。
 */
class MemoryPinStore implements PinStore {
  private pins: Map<string, string> = new Map();

  load(fingerprint: string): string | null {
    const value: string | undefined = this.pins.get(fingerprint);
    return value === undefined ? null : value;
  }

  save(fingerprint: string, pin: string): void {
    this.pins.set(fingerprint, pin);
  }

  delete(fingerprint: string): void {
    this.pins.delete(fingerprint);
  }

  listFingerprints(): string[] {
    return Array.from(this.pins.keys());
  }
}

/**
 * PeerPinMemory 单测：四 API roundtrip、401 自动作废语义
 * （有记忆→true 并删除；无记忆→false）、按指纹隔离互不串扰。
 * PIN 值一律以占位串表达，不入断言文本。
 */
export default function peerPinMemoryTest() {
  describe('PeerPinMemoryTest', () => {
    it('fourApi_roundtrip', 0, () => {
      const memory: PeerPinMemory = new PeerPinMemory(new MemoryPinStore());
      // save→load 全等→list 含指纹
      memory.savePin('fp-a', 'pin-stub');
      expect(memory.loadPin('fp-a')).assertEqual('pin-stub');
      expect(memory.listPinnedFingerprints().indexOf('fp-a') >= 0).assertTrue();
      // delete→load null→list 空
      memory.deletePin('fp-a');
      expect(memory.loadPin('fp-a')).assertNull();
      expect(memory.listPinnedFingerprints().length).assertEqual(0);
    });

    it('invalidateOnUnauthorized_dropsMemory', 0, () => {
      const memory: PeerPinMemory = new PeerPinMemory(new MemoryPinStore());
      // 有记忆：401 作废→true 且记忆删除（编排层据此决定重弹）
      memory.savePin('fp-a', 'pin-stub');
      expect(memory.invalidateOnUnauthorized('fp-a')).assertTrue();
      expect(memory.loadPin('fp-a')).assertNull();
      // 无记忆：作废→false
      expect(memory.invalidateOnUnauthorized('fp-a')).assertFalse();
      expect(memory.invalidateOnUnauthorized('fp-never')).assertFalse();
    });

    it('independentByFingerprint', 0, () => {
      const memory: PeerPinMemory = new PeerPinMemory(new MemoryPinStore());
      memory.savePin('fp-a', 'pin-stub');
      memory.savePin('fp-b', 'pin-stub-b');
      // 两指纹各自存取互不串扰
      expect(memory.loadPin('fp-a')).assertEqual('pin-stub');
      expect(memory.loadPin('fp-b')).assertEqual('pin-stub-b');
      expect(memory.listPinnedFingerprints().length).assertEqual(2);
      // 作废其一不伤其二
      expect(memory.invalidateOnUnauthorized('fp-a')).assertTrue();
      expect(memory.loadPin('fp-a')).assertNull();
      expect(memory.loadPin('fp-b')).assertEqual('pin-stub-b');
      // 删除其一不伤其二
      memory.deletePin('fp-b');
      expect(memory.loadPin('fp-b')).assertNull();
      expect(memory.listPinnedFingerprints().length).assertEqual(0);
    });
  });
}
