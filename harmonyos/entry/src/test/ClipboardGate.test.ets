import { describe, it, expect } from '@ohos/hypium';
import { ClipboardDedupGate, CLIPBOARD_SUPPRESS_WINDOW_MS,
  CLIPBOARD_DEDUP_WINDOW_MS } from '../main/ets/runtime/ClipboardGate';

/**
 * 剪贴板抑制门与双向去重窗单测：写回开始即记抑制窗（now+500ms）与
 * 内容键去重窗（now+3000ms）；时间边界闭区间钉值；同键二次写回覆盖窗起点。
 * 注入时钟纯逻辑，本地单测直跑。
 */
export default function clipboardGateTest() {
  describe('ClipboardGateTest', () => {
    it('suppressWindowConstants', 0, () => {
      expect(CLIPBOARD_SUPPRESS_WINDOW_MS).assertEqual(500);
      expect(CLIPBOARD_DEDUP_WINDOW_MS).assertEqual(3000);
    });

    it('suppressionActive_duringAndAfterWrite', 0, () => {
      const gate: ClipboardDedupGate = new ClipboardDedupGate(null);
      // 写回前无抑制
      expect(gate.suppressionActive(999)).assertFalse();
      gate.recordWrite('content-key', 1000);
      // 写回开始即抑制：[1000, 1500) 窗内 true，1500 起 false（500ms 钉值）
      expect(gate.suppressionActive(1000)).assertTrue();
      expect(gate.suppressionActive(1499)).assertTrue();
      expect(gate.suppressionActive(1500)).assertFalse();
      expect(gate.suppressionActive(2000)).assertFalse();
    });

    it('duplicateOfRecentWrite_threeSecondWindow', 0, () => {
      const gate: ClipboardDedupGate = new ClipboardDedupGate(null);
      gate.recordWrite('content-key', 1000);
      // 同内容键 [1000, 4000) 窗内判重，4000 起放行（3000ms 钉值）
      expect(gate.duplicateOfRecentWrite('content-key', 1000)).assertTrue();
      expect(gate.duplicateOfRecentWrite('content-key', 3999)).assertTrue();
      expect(gate.duplicateOfRecentWrite('content-key', 4000)).assertFalse();
    });

    it('duplicateOfRecentWrite_differentKeyPasses', 0, () => {
      const gate: ClipboardDedupGate = new ClipboardDedupGate(null);
      gate.recordWrite('content-key', 1000);
      // 异内容键即放行（不同内容立即写回，去重仅针对同内容回环）
      expect(gate.duplicateOfRecentWrite('other-key', 1000)).assertFalse();
      expect(gate.duplicateOfRecentWrite('other-key', 2000)).assertFalse();
    });

    it('gate_writeReentryOverwrites', 0, () => {
      const gate: ClipboardDedupGate = new ClipboardDedupGate(null);
      gate.recordWrite('content-key', 1000);
      // 同键二次写回：两窗起点覆盖为二次时刻
      gate.recordWrite('content-key', 2000);
      expect(gate.suppressionActive(2499)).assertTrue();
      expect(gate.suppressionActive(2500)).assertFalse();
      expect(gate.duplicateOfRecentWrite('content-key', 4999)).assertTrue();
      expect(gate.duplicateOfRecentWrite('content-key', 5000)).assertFalse();
    });
  });
}
