import { describe, it, expect } from '@ohos/hypium';
import { ConfirmCandidate, matchConfirmCandidate, receiveNavAction, NavIntent, ComposePreset, ShareHandoff,
  AIRLANE_SHARE_TEXT, AIRLANE_SHARE_URIS } from '../main/ets/ui/viewmodel/NavParams';

/**
 * 回链路由参数契约纯函数单测：通知动作钮决策确认卡匹配（sessionId 精确优先、
 * 指纹回退）——同设备并发多 Ask 不串；接收回链导航去重（栈顶已在 S06 替换不叠 push）。
 */
export default function navParamsTest() {
  describe('NavParamsTest', () => {
    it('concurrentAsk_sameFingerprint_matchesBySessionId', 0, () => {
      const candidates: ConfirmCandidate[] = [
        { sessionId: 's-1', fingerprint: 'fp-a' },
        { sessionId: 's-2', fingerprint: 'fp-a' }
      ];
      // sessionId 精确命中各自确认卡（同指纹并发两 Ask 不串）
      expect(matchConfirmCandidate(candidates, 's-1', 'fp-a')).assertEqual(0);
      expect(matchConfirmCandidate(candidates, 's-2', 'fp-a')).assertEqual(1);
      // sessionId 精确优先于指纹（即便指纹不同也按 sessionId 命中）
      expect(matchConfirmCandidate(candidates, 's-2', 'fp-z')).assertEqual(1);
      // 无 sessionId→指纹回退首个挂起确认卡
      expect(matchConfirmCandidate(candidates, '', 'fp-a')).assertEqual(0);
      // sessionId 无命中→指纹回退
      expect(matchConfirmCandidate(candidates, 's-unknown', 'fp-a')).assertEqual(0);
      // 指纹亦无匹配→-1；空候选→-1
      expect(matchConfirmCandidate(candidates, '', 'fp-z')).assertEqual(-1);
      expect(matchConfirmCandidate(candidates, 's-unknown', 'fp-z')).assertEqual(-1);
      expect(matchConfirmCandidate([], 's-1', 'fp-a')).assertEqual(-1);
    });

    it('receiveNavigation_noDuplicateStack', 0, () => {
      // 空栈→push；栈顶已 S06→replace 去重（通知体已推 S06 再点接受不叠第二页）
      expect(receiveNavAction([])).assertEqual('push');
      expect(receiveNavAction(['ReceiveProgressPage'])).assertEqual('replace');
      // 栈顶非 S06→push（S06 在更深层不触发去重，新会话正常入栈）
      expect(receiveNavAction(['BatchPage'])).assertEqual('push');
      expect(receiveNavAction(['ReceiveProgressPage', 'DonePage'])).assertEqual('push');
      // S06 位于栈顶（其上有他页已 pop 回）→replace
      expect(receiveNavAction(['BatchPage', 'ReceiveProgressPage'])).assertEqual('replace');
    });

    it('navIntentComposeRouteCarriesPreset', 0, () => {
      // 分享回链 compose 路由携 preset 等值（targets 空+share 载荷全等）
      const preset: ComposePreset = { targets: [], share: { text: 'hello', uris: ['file://a.txt'] } };
      const intent: NavIntent = { route: 'compose', sessionId: '', compose: preset };
      expect(intent.route).assertEqual('compose');
      expect(intent.sessionId).assertEqual('');
      const carried: ComposePreset | null = intent.compose ?? null;
      expect(carried !== null).assertTrue();
      expect((carried as ComposePreset).targets.length).assertEqual(0);
      expect((carried as ComposePreset).share !== null).assertTrue();
      expect(((carried as ComposePreset).share as ShareHandoff).text).assertEqual('hello');
      expect(((carried as ComposePreset).share as ShareHandoff).uris[0]).assertEqual('file://a.txt');
      // 卡片速发同构单源：targets 预选+share null
      const quick: NavIntent = { route: 'compose', sessionId: '', compose: { targets: ['fp-a'], share: null } };
      expect((quick.compose as ComposePreset).targets[0]).assertEqual('fp-a');
      expect((quick.compose as ComposePreset).share).assertNull();
      // 既有三 route 构造零破裂：compose 缺省消费 ?? null 兜底
      const legacy: NavIntent = { route: 'history', sessionId: '' };
      expect(legacy.compose ?? null).assertNull();
      // want.parameters 消费键与 ShareReceiveAbility 写入键同源常量
      expect(AIRLANE_SHARE_TEXT).assertEqual('airlaneShareText');
      expect(AIRLANE_SHARE_URIS).assertEqual('airlaneShareUris');
    });
  });
}