import { describe, it, expect } from '@ohos/hypium';
import { liveViewManager } from '@kit.LiveViewKit';
import { wantAgent, WantAgent } from '@kit.AbilityKit';
import { LIVE_VIEW_ERROR_ALREADY_EXISTS, LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED,
  LIVE_VIEW_ERROR_SEQUENCE_INCORRECT, LIVE_VIEW_SEQUENCE_MAX, LIVE_VIEW_START_MAX_ATTEMPTS,
  LIVE_VIEW_ID_BASE, LIVE_VIEW_KEEP_TIME_S, isLiveViewAlreadyExists, isLiveViewSequenceIncorrect,
  isLiveViewRightNotEnabled, startRecoveryPlan, sequenceAnchorAt, LiveViewStartRecovery,
  LiveViewKitFace, LiveViewTextFace, LiveViewTracker } from '../main/ets/netstack/LiveViewTracker';

const RIGHT_NOT_ENABLED_MESSAGE = 'The right of liveView is not enabled.';

/** WantAgent 替身（跟踪器仅透传入 clickAction，不解读）。 */
class AgentStub {
}

/** BusinessError 兼容测试形（code 携行——启动失败识别注入用）。 */
class CodedStubError extends Error {
  code: number;

  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

/**
 * kit 假件：isEnabled 按开关应答；start 按预设失败队列逐次拒绝（队列耗尽即
 * 成功）；各调用面计数供断言。
 */
class FakeLiveViewKit implements LiveViewKitFace {
  enabled: boolean = true;
  enabledCalls: number = 0;
  clickCalls: number = 0;
  startCalls: number = 0;
  updateCalls: number = 0;
  stopCalls: number = 0;
  private startFailures: CodedStubError[] = [];

  failStartsWith(code: number, message: string, times: number = 1): void {
    for (let index: number = 0; index < times; index += 1) {
      this.startFailures.push(new CodedStubError(code, message));
    }
  }

  isEnabled(): Promise<boolean> {
    this.enabledCalls += 1;
    return Promise.resolve(this.enabled);
  }

  start(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult> {
    this.startCalls += 1;
    const failure: CodedStubError | undefined = this.startFailures.shift();
    if (failure !== undefined) {
      return Promise.reject(failure);
    }
    const result: liveViewManager.LiveViewResult = { resultCode: 0, message: '' };
    return Promise.resolve(result);
  }

  update(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult> {
    this.updateCalls += 1;
    const result: liveViewManager.LiveViewResult = { resultCode: 0, message: '' };
    return Promise.resolve(result);
  }

  stop(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult> {
    this.stopCalls += 1;
    const result: liveViewManager.LiveViewResult = { resultCode: 0, message: '' };
    return Promise.resolve(result);
  }

  clickAgent(route: string): Promise<WantAgent> {
    this.clickCalls += 1;
    return Promise.resolve(new AgentStub());
  }
}

/** 文案假件：定串应答（标题调用计数——落闸后零文案解析的断言源）。 */
class FakeLiveViewText implements LiveViewTextFace {
  titleCalls: number = 0;

  progressTitle(direction: 'incoming' | 'outgoing'): string {
    this.titleCalls += 1;
    return direction === 'incoming' ? '接收中' : '发送中';
  }

  progressSubtitle(peerAlias: string, fileCount: number): string {
    return `${peerAlias}·${fileCount}`;
  }

  finishTitle(kind: 'completed' | 'failed'): string {
    return kind === 'completed' ? '已完成' : '已失败';
  }
}

/** 日志收集器（条数与片段计数断言源）。 */
class LogSink {
  lines: string[] = [];

  write(line: string): void {
    this.lines.push(line);
  }

  countContaining(fragment: string): number {
    let count: number = 0;
    for (const line of this.lines) {
      if (line.includes(fragment)) {
        count += 1;
      }
    }
    return count;
  }
}

/** 假件装配（kit/文案/日志三件随取——断言读数源）。 */
class Harness {
  kit: FakeLiveViewKit = new FakeLiveViewKit();
  texts: FakeLiveViewText = new FakeLiveViewText();
  sink: LogSink = new LogSink();
  tracker: LiveViewTracker = new LiveViewTracker(this.kit, this.texts, (line: string): void => {
    this.sink.write(line);
  });
}

/** 微任务链冲刷（宏任务边界让全部 pending 微任务先行——启动/更新/收尾链落定）。 */
async function flush(): Promise<void> {
  await new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, 0);
  });
}

/** 装配侧一次快照驱动（startProgress）并等在途链落定。 */
async function driveStart(tracker: LiveViewTracker): Promise<void> {
  tracker.startProgress('outgoing', 'Mac', 2);
  await flush();
}

/**
 * 实况窗跟踪器单测：启动失败识别纯函数（错误码单源+文案兜底三分支）、恢复面
 * 决策、时锚序号与常量钉值；kit/文案假件驱动真实跟踪器的启动编排全链——权益
 * 未开通首报落闸（之后每次快照驱动零 kit 调用零日志），其余失败不落闸
 * （装配侧随快照重试：同 id 在册代际递增/版本回退时锚重建后起窗，其他错误
 * 每次驱动重试并逐次记日志，系统开关关闭不起窗不落闸），起窗后更新/收尾链
 * 经 kit 面透传。
 */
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

    it('isLiveViewRightNotEnabled_codeMatch', 0, () => {
      // SDK 错误码单源：1003500005 即权益未开通（进程内落闸）
      expect(LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED).assertEqual(1003500005);
      expect(isLiveViewRightNotEnabled(LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED, '')).assertTrue();
      expect(isLiveViewRightNotEnabled(LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED, '任意文案')).assertTrue();
    });

    it('isLiveViewRightNotEnabled_messageFallbackAndDistinct', 0, () => {
      // 错误码缺席按系统文案兜底；系统实况窗开关关闭（1003500004）是另一失败，不落闸
      expect(isLiveViewRightNotEnabled(0, RIGHT_NOT_ENABLED_MESSAGE)).assertTrue();
      expect(isLiveViewRightNotEnabled(1003500004, 'LiveView is not enabled.')).assertFalse();
      expect(isLiveViewRightNotEnabled(undefined, '')).assertFalse();
    });

    it('startRecoveryPlan_branches', 0, () => {
      // 恢复面单源四分支：同 id 在册→代际递增；版本回退→时锚重建；权益未开通→落闸；其余→上抛
      expect(startRecoveryPlan(LIVE_VIEW_ERROR_ALREADY_EXISTS, '')).assertEqual('bump_id');
      expect(startRecoveryPlan(LIVE_VIEW_ERROR_SEQUENCE_INCORRECT, 'The liveView sequence is incorrect.'))
        .assertEqual('reanchor_sequence');
      const latch: LiveViewStartRecovery = startRecoveryPlan(LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED, '');
      expect(latch).assertEqual('latch_right_denied');
      const latchByMessage: LiveViewStartRecovery = startRecoveryPlan(undefined, RIGHT_NOT_ENABLED_MESSAGE);
      expect(latchByMessage).assertEqual('latch_right_denied');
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

    it('liveViewTracker_rightDeniedLatchesAfterFirstFailure', 0, async () => {
      // 权益未开通（错误码到达）：首驱拒绝→落闸记一条日志；之后每次快照驱动
      // 零 kit 调用零文案解析零日志，恒不运行
      const harness: Harness = new Harness();
      harness.kit.failStartsWith(LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED, RIGHT_NOT_ENABLED_MESSAGE);
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(1);
      expect(harness.tracker.isRunning()).assertFalse();
      await driveStart(harness.tracker);
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(1);
      expect(harness.kit.enabledCalls).assertEqual(1);
      expect(harness.kit.clickCalls).assertEqual(1);
      expect(harness.texts.titleCalls).assertEqual(1);
      expect(harness.sink.lines.length).assertEqual(1);
      expect(harness.sink.lines[0].includes('实况窗权益未开通')).assertTrue();
      expect(harness.sink.lines[0].includes(RIGHT_NOT_ENABLED_MESSAGE)).assertTrue();
      expect(harness.sink.countContaining('实况窗启动失败')).assertEqual(0);
      expect(harness.tracker.isRunning()).assertFalse();
    });

    it('liveViewTracker_rightDeniedRecognizedByMessage', 0, async () => {
      // 错误码缺席：系统文案兜底识别，同样落闸（二次驱动零启动零日志）
      const harness: Harness = new Harness();
      harness.kit.failStartsWith(0, RIGHT_NOT_ENABLED_MESSAGE);
      await driveStart(harness.tracker);
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(1);
      expect(harness.sink.countContaining('实况窗权益未开通')).assertEqual(1);
      expect(harness.sink.lines.length).assertEqual(1);
    });

    it('liveViewTracker_rightDeniedLatchedInsideRecoveryLoop', 0, async () => {
      // 恢复循环内遇到：同 id 在册代际递增后重试撞权益未开通→落闸收场，之后不再启动
      const harness: Harness = new Harness();
      harness.kit.failStartsWith(LIVE_VIEW_ERROR_ALREADY_EXISTS, 'The liveView already exists.');
      harness.kit.failStartsWith(LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED, RIGHT_NOT_ENABLED_MESSAGE);
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(2);
      expect(harness.sink.countContaining('代际递增')).assertEqual(1);
      expect(harness.sink.countContaining('实况窗权益未开通')).assertEqual(1);
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(2);
      expect(harness.sink.lines.length).assertEqual(2);
      expect(harness.tracker.isRunning()).assertFalse();
    });

    it('liveViewTracker_otherFailureRetriesEveryDrive', 0, async () => {
      // 其他错误不落闸：每次快照驱动都重新启动并逐次记失败日志，恢复后照常起窗
      const harness: Harness = new Harness();
      harness.kit.failStartsWith(1003500001, 'Internal error.', 2);
      await driveStart(harness.tracker);
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(2);
      expect(harness.sink.countContaining('实况窗启动失败: Internal error.')).assertEqual(2);
      expect(harness.sink.countContaining('实况窗权益未开通')).assertEqual(0);
      expect(harness.tracker.isRunning()).assertFalse();
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(3);
      expect(harness.tracker.isRunning()).assertTrue();
      expect(harness.sink.countContaining('实况窗已启动')).assertEqual(1);
    });

    it('liveViewTracker_switchOffSkipsStartEveryDrive', 0, async () => {
      // 系统实况窗开关关闭：每次驱动止于预检（零 start）并记日志，不落闸——开关打开即起窗
      const harness: Harness = new Harness();
      harness.kit.enabled = false;
      await driveStart(harness.tracker);
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(0);
      expect(harness.kit.enabledCalls).assertEqual(2);
      expect(harness.sink.countContaining('实况窗未启用')).assertEqual(2);
      harness.kit.enabled = true;
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(1);
      expect(harness.tracker.isRunning()).assertTrue();
    });

    it('liveViewTracker_recoveryThenRunningUpdateFinish', 0, async () => {
      // 同 id 在册→代际递增重试起窗；更新（传满立即发）/收尾经 kit 面透传（update/stop 各一次）
      const harness: Harness = new Harness();
      harness.kit.failStartsWith(LIVE_VIEW_ERROR_ALREADY_EXISTS, 'The liveView already exists.');
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(2);
      expect(harness.tracker.isRunning()).assertTrue();
      expect(harness.sink.countContaining('代际递增')).assertEqual(1);
      expect(harness.sink.countContaining('实况窗已启动')).assertEqual(1);
      harness.tracker.updateProgress(100);
      await flush();
      expect(harness.kit.updateCalls).assertEqual(1);
      harness.tracker.finish('completed');
      await flush();
      expect(harness.kit.stopCalls).assertEqual(1);
      expect(harness.tracker.isRunning()).assertFalse();
      expect(harness.sink.countContaining('实况窗收尾失败')).assertEqual(0);
    });

    it('liveViewTracker_reanchorRecoveryStillStarts', 0, async () => {
      // 版本号低于系统记忆→时锚重建后起窗
      const harness: Harness = new Harness();
      harness.kit.failStartsWith(LIVE_VIEW_ERROR_SEQUENCE_INCORRECT,
        'The liveView sequence is incorrect.');
      await driveStart(harness.tracker);
      expect(harness.kit.startCalls).assertEqual(2);
      expect(harness.tracker.isRunning()).assertTrue();
      expect(harness.sink.countContaining('时锚重建')).assertEqual(1);
    });
  });
}
