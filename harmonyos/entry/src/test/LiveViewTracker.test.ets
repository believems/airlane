import { describe, it, expect } from '@ohos/hypium';
import { LIVE_VIEW_ERROR_ALREADY_EXISTS, LIVE_VIEW_ERROR_SEQUENCE_INCORRECT,
  LIVE_VIEW_SEQUENCE_MAX, LIVE_VIEW_START_MAX_ATTEMPTS, LIVE_VIEW_ID_BASE,
  LIVE_VIEW_KEEP_TIME_S, isLiveViewAlreadyExists, isLiveViewSequenceIncorrect,
  startRecoveryPlan, sequenceAnchorAt, LiveViewStartRecovery } from '../main/ets/netstack/LiveViewTracker';

export default function liveViewTrackerTest() {
  describe('liveViewTrackerTest', () => {
    it('isLiveViewAlreadyExists_codeMatch', 0, () => {
      // SDK 错误码单源：1003500006 即同 id 在册（代际递增恢复面）
      expect(isLiveViewAlreadyExists(LIVE_VIEW_ERROR_ALREADY_EXISTS, '')).assertTrue();
      expect(isLiveViewAlreadyExists(LIVE_VIEW_ERROR_ALREADY_EXISTS, '任意文案')).assertTrue();
    });

    it('isLiveViewAlreadyExists_messageFallback', 0, () => {
      // 错误码缺席（undefined/异码）按系统文案兜底识别同一失败
      expect(isLiveViewAlreadyExists(undefined, 'The liveView already exists.')).assertTrue();
      expect(isLiveViewAlreadyExists(0, 'start failed: The liveView already exists')).assertTrue();
    });

    it('isLiveViewSequenceIncorrect_codeMatch', 0, () => {
      // SDK 错误码单源：1003500011 即版本号低于系统记忆（时锚重建恢复面）
      expect(isLiveViewSequenceIncorrect(LIVE_VIEW_ERROR_SEQUENCE_INCORRECT, '')).assertTrue();
      expect(isLiveViewSequenceIncorrect(undefined, 'The liveView sequence is incorrect.')).assertTrue();
    });

    it('startRecoveryPlan_branches', 0, () => {
      // 恢复面单源三分支：同 id 在册→代际递增；版本回退→时锚重建；其余→上抛
      expect(startRecoveryPlan(LIVE_VIEW_ERROR_ALREADY_EXISTS, '')).assertEqual('bump_id');
      expect(startRecoveryPlan(LIVE_VIEW_ERROR_SEQUENCE_INCORRECT, 'The liveView sequence is incorrect.'))
        .assertEqual('reanchor_sequence');
      expect(startRecoveryPlan(undefined, 'The liveView already exists.')).assertEqual('bump_id');
      expect(startRecoveryPlan(undefined, 'The liveView sequence is incorrect.')).assertEqual('reanchor_sequence');
      const none: LiveViewStartRecovery = startRecoveryPlan(1003500004, 'LiveView is not enabled');
      expect(none).assertEqual('none');
      expect(startRecoveryPlan(1003500001, 'Internal error')).assertEqual('none');
      expect(startRecoveryPlan(401, 'Parameter error')).assertEqual('none');
      expect(startRecoveryPlan(undefined, '')).assertEqual('none');
    });

    it('sequenceAnchorAt_epochSecondsInt32', 0, () => {
      // epoch 秒锚定（int32 值域内）：现值远大于历史小序号；越界 clamp 上界
      const anchor: number = sequenceAnchorAt(1798305000000);
      expect(anchor).assertEqual(1798305000);
      expect(anchor > 0 && anchor <= LIVE_VIEW_SEQUENCE_MAX).assertTrue();
      expect(sequenceAnchorAt(99999999999999)).assertEqual(LIVE_VIEW_SEQUENCE_MAX);
      expect(sequenceAnchorAt(0)).assertEqual(0);
    });

    it('liveViewConstants_pinned', 0, () => {
      // id 代际基值与 keepTime 归档窗/恢复界钉值（冲突消解面的参数源）
      expect(LIVE_VIEW_ID_BASE).assertEqual(9001);
      expect(LIVE_VIEW_KEEP_TIME_S).assertEqual(60);
      expect(LIVE_VIEW_SEQUENCE_MAX).assertEqual(2147483647);
      expect(LIVE_VIEW_START_MAX_ATTEMPTS).assertEqual(8);
    });
  });
}
