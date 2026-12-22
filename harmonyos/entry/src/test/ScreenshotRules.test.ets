import { describe, it, expect } from '@ohos/hypium';
import { SCREENSHOT_FRESH_WINDOW_MS, isScreenshotCandidate, matchesExcludeRules,
  addExcludeRule, removeExcludeRule, screenshotSendTarget } from '../main/ets/runtime/ScreenshotRules';
import { SettingsSnapshot, PeerView } from '../main/ets/runtime/Snapshot';
import { AccessGate } from '../main/ets/core/security/AccessPolicy';

function settingsWith(watch: boolean, target: string): SettingsSnapshot {
  const settings: SettingsSnapshot = {
    gate: AccessGate.ASK,
    notifyRequest: true,
    notifyComplete: true,
    notifyFail: true,
    alias: 'HostAlias',
    language: 'zh_CN',
    screenshotWatch: watch,
    screenshotTarget: target
  };
  return settings;
}

function peerOf(fingerprint: string, trusted: boolean, online: boolean): PeerView {
  const view: PeerView = {
    fingerprint: fingerprint,
    alias: 'PeerAlias',
    noteAlias: null,
    deviceModel: 'PeerModel',
    deviceType: 'mobile',
    address: '192.168.1.3',
    port: 53317,
    online: online,
    trusted: trusted,
    favorite: false,
    lastSeenMs: 0,
    manual: false
  };
  return view;
}

/**
 * 截图候选判定与自动发送目标解析单测（F3 咬人面钉死）：DISPLAY_NAME screenshot
 * 前缀大小写不敏感+新鲜度窗 [0,60000] 闭区间（缺失 date_added 以 0 计不新鲜）；
 * glob 排除矩阵（?? 单字符/* 任意/单条 '*' 事实关停/零规则全发/大小写不敏感）；
 * 规则表增删去重（空串/重复拒绝，不存在 no-op，原数组不动）；自动发送信任
 * 目标门（watch 开+目标非空+在表且 trusted 且 online 全满足才返回 PeerView，
 * broadcast 由必须具体指纹天然排除）。
 */
export default function screenshotRulesTest() {
  describe('ScreenshotRulesTest', () => {
    it('candidate_prefixAndFreshness', 0, () => {
      expect(SCREENSHOT_FRESH_WINDOW_MS).assertEqual(60000);
      const now: number = 100000;
      // 前缀大小写不敏感三正例
      expect(isScreenshotCandidate('Screenshot_123.png', now, now)).assertTrue();
      expect(isScreenshotCandidate('screenshot', now, now)).assertTrue();
      expect(isScreenshotCandidate('SCREENSHOT-x', now, now)).assertTrue();
      // 非 screenshot 前缀不中
      expect(isScreenshotCandidate('photo.png', now, now)).assertFalse();
      expect(isScreenshotCandidate('my_screenshot.png', now, now)).assertFalse();
      // 新鲜度闭区间：距 now 0/60000 true，60001/-1 false
      expect(isScreenshotCandidate('Screenshot_123.png', now, now)).assertTrue();
      expect(isScreenshotCandidate('Screenshot_123.png', now - 60000, now)).assertTrue();
      expect(isScreenshotCandidate('Screenshot_123.png', now - 60001, now)).assertFalse();
      expect(isScreenshotCandidate('Screenshot_123.png', now + 1, now)).assertFalse();
      // date_added 缺失以 0 计=不新鲜
      expect(isScreenshotCandidate('Screenshot_123.png', 0, now)).assertFalse();
    });

    it('excludeRules_globMatrix', 0, () => {
      // ?? 恰两单字符：Scr11nshotA.png 命中，ScrnshotA.png（零字符）不命中
      const doubleQuestion: string[] = ['Scr??nshot*'];
      expect(matchesExcludeRules(doubleQuestion, 'Scr11nshotA.png')).assertTrue();
      expect(matchesExcludeRules(doubleQuestion, 'ScrnshotA.png')).assertFalse();
      // 子串形态 *CleanShot* 命中
      const cleanShot: string[] = ['*CleanShot*'];
      expect(matchesExcludeRules(cleanShot, 'myCleanShotX.png')).assertTrue();
      expect(matchesExcludeRules(cleanShot, 'Screenshot_1.png')).assertFalse();
      // 单条 '*' 命中任意=事实关停
      const starOnly: string[] = ['*'];
      expect(matchesExcludeRules(starOnly, 'anything.png')).assertTrue();
      expect(matchesExcludeRules(starOnly, '')).assertTrue();
      // 零规则=false（全发）
      expect(matchesExcludeRules([], 'Screenshot_1.png')).assertFalse();
      // 大小写不敏感
      const lowered: string[] = ['screenshot*'];
      expect(matchesExcludeRules(lowered, 'SCREENSHOT_1.png')).assertTrue();
      // 任一命中即 true（多规则）
      const multi: string[] = ['*CleanShot*', 'Scr??nshot*'];
      expect(matchesExcludeRules(multi, 'Scr11nshotA.png')).assertTrue();
    });

    it('addRemoveRule_dedupe', 0, () => {
      const base: string[] = ['*CleanShot*'];
      // 空串拒绝（原序新数组，原数组不动）
      const emptyAdded: string[] = addExcludeRule(base, '');
      expect(emptyAdded.length).assertEqual(1);
      expect(emptyAdded[0]).assertEqual('*CleanShot*');
      expect(emptyAdded !== base).assertTrue();
      // 既有重复拒绝
      const dupAdded: string[] = addExcludeRule(base, '*CleanShot*');
      expect(dupAdded.length).assertEqual(1);
      expect(dupAdded !== base).assertTrue();
      // 正常加（追加尾端）
      const added: string[] = addExcludeRule(base, 'Scr??nshot*');
      expect(added.length).assertEqual(2);
      expect(added[0]).assertEqual('*CleanShot*');
      expect(added[1]).assertEqual('Scr??nshot*');
      expect(base.length).assertEqual(1);
      // remove 不存在=no-op 新数组
      const removedMissing: string[] = removeExcludeRule(base, 'nope*');
      expect(removedMissing.length).assertEqual(1);
      expect(removedMissing[0]).assertEqual('*CleanShot*');
      expect(removedMissing !== base).assertTrue();
      // remove 存在→摘除
      const removed: string[] = removeExcludeRule(added, '*CleanShot*');
      expect(removed.length).assertEqual(1);
      expect(removed[0]).assertEqual('Scr??nshot*');
      expect(added.length).assertEqual(2);
    });

    it('sendTarget_gateMatrix', 0, () => {
      const trustedOnline: PeerView = peerOf('fp-target', true, true);
      const peers: PeerView[] = [trustedOnline];
      // 全满足→PeerView 等值（返回在表对位项）
      const hit: PeerView | null = screenshotSendTarget(settingsWith(true, 'fp-target'), peers);
      expect(hit !== null).assertTrue();
      expect(hit as PeerView).assertEqual(trustedOnline);
      // watch 关→null
      expect(screenshotSendTarget(settingsWith(false, 'fp-target'), peers)).assertNull();
      // target 空→null（未选择=自动化不生效）
      expect(screenshotSendTarget(settingsWith(true, ''), peers)).assertNull();
      // 目标在表但 trusted=false→null
      const untrusted: PeerView[] = [peerOf('fp-target', false, true)];
      expect(screenshotSendTarget(settingsWith(true, 'fp-target'), untrusted)).assertNull();
      // offline→null
      const offline: PeerView[] = [peerOf('fp-target', true, false)];
      expect(screenshotSendTarget(settingsWith(true, 'fp-target'), offline)).assertNull();
      // peers 空→null
      expect(screenshotSendTarget(settingsWith(true, 'fp-target'), [])).assertNull();
      // 异指纹在表不匹配→null（broadcast 由必须具体指纹天然排除）
      const other: PeerView[] = [peerOf('fp-other', true, true)];
      expect(screenshotSendTarget(settingsWith(true, 'fp-target'), other)).assertNull();
      // 存量字面量缺省字段（screenshotWatch undefined）→默认关 null
      const legacy: SettingsSnapshot = {
        gate: AccessGate.ASK, notifyRequest: true, notifyComplete: true, notifyFail: true,
        alias: 'HostAlias', language: 'zh_CN'
      };
      expect(screenshotSendTarget(legacy, peers)).assertNull();
    });
  });
}
