/**
 * S05 批次传输：nav-head（返回+标题+汇总 chip 四态）→队列说明 note（并行上限 3）
 * →逐台批次卡（设备图标+别名+状态行四分支+行内进度三色+动作钮取消/重试）→
 * batch-foot（全部取消／完成回 S01+查看结果进 S07）。逐台取消分档回显 Toast
 * （本地撤销/已发取消请求）；失败重试新会话承接。返回不中断传输。
 * 「完成」钮全成终态承载 10s 倒计时归零自动回 S01（DoneCountdown reducer 复用，
 * arming seam：已在屏页面经快照到达终态无新 ON_SHOWN——可见立即开计/不可见候
 * ON_SHOWN，重入入场即终态同覆盖）；任何触摸/覆盖层弹出/页面不可见即取消不恢复，
 * 部分成功/失败保留重试与查看结果斟酌时间不计。
 */
import { common } from '@kit.AbilityKit';
import { uiObserver } from '@kit.ArkUI';
import { Callback } from '@kit.BasicServicesKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { BatchViewModel, BatchRow, BatchSummary } from '../ui/viewmodel/BatchViewModel';
import { BatchNavParam, DoneNavParam, DoneRetrySeed } from '../ui/viewmodel/NavParams';
import { PeerView, TransferView } from '../runtime/Snapshot';
import { CancelOutcome, SendBatchOutcomeKind } from '../core/transfer/OutboundQueue';
import { DoneCountdownState, DoneCountdownDecision, DoneCountdownEvent, BatchArmingDecision,
  initialDoneCountdownState, reduceDoneCountdown, armBatchCountdown,
  DONE_COUNTDOWN_TICK_MS } from '../ui/viewmodel/DoneCountdown';
import { isRetryableFailure } from '../core/session/RetrySpec';
import { ProgressTrack } from '../ui/components/ProgressTrack';
import { TransferBadge } from '../ui/components/TransferBadge';
import { TokenColorMode, tokenColor, deviceTypeTint,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, RADIUS_BADGE, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, MATERIAL_TAB_BAR } from '../ui/theme/Token';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';

@ComponentV2
export struct BatchPage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  @Param param: BatchNavParam | null = null;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  @Local vm: BatchViewModel = new BatchViewModel();
  /** 完成钮倒计时状态（决策全委托 reduceDoneCountdown，整体替换驱动重渲染）。 */
  @Local cd: DoneCountdownState = initialDoneCountdownState(false);
  private countdownTimer: number = -1;
  private batchNavId: string = '';
  private navObserverCb: Callback<uiObserver.NavDestinationInfo> | null = null;
  /** 页面可见旗标（navDestinationUpdate 观察者维护；arming 可见立即派 shown 源）。 */
  private pageShown: boolean = false;
  /** 终态全成 arming 旗标（快照刷新幂等；取消后不恢复不重 arm）。 */
  private countdownArmed: boolean = false;

  aboutToAppear(): void {
    if (this.param !== null) {
      this.vm.init(this.param);
    } else {
      this.initFromSnapshot();
    }
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
    if (this.model.snapshot !== null) {
      this.vm.refresh(this.model.snapshot);
    }
    this.navObserverCb = (info: uiObserver.NavDestinationInfo): void => {
      this.onNavDestinationUpdate(info);
    };
    this.getUIContext().getUIObserver().on('navDestinationUpdate', this.navObserverCb);
    // 重入入场即终态（胶囊/实况窗回链）arming 覆盖
    this.armCountdown();
  }

  aboutToDisappear(): void {
    this.clearCountdownTimer();
    if (this.navObserverCb !== null) {
      this.getUIContext().getUIObserver().off('navDestinationUpdate', this.navObserverCb);
      this.navObserverCb = null;
    }
  }

  /** 无导航参数回链（胶囊/实况窗）：从快照批次+活跃投影重建会话种子。 */
  private initFromSnapshot(): void {
    const snapshot = this.model.snapshot;
    if (snapshot === null || snapshot.batch === null) {
      return;
    }
    const seeds: BatchNavParam = { sessions: [], totalBytes: 0, startedAtMs: 0 };
    for (const sessionId of snapshot.batch.sessionIdList) {
      let fingerprint: string = '';
      let alias: string = sessionId;
      for (const view of snapshot.activeTransfers) {
        if (view.sessionId === sessionId) {
          fingerprint = view.peerFingerprint;
          alias = view.peerAlias;
          break;
        }
      }
      seeds.sessions.push({ sessionId: sessionId, fingerprint: fingerprint, alias: alias });
    }
    this.vm.init(seeds);
  }

  @Monitor('model.snapshot')
  onSnapshotChange(): void {
    if (this.model.snapshot !== null) {
      this.vm.refresh(this.model.snapshot);
    }
    this.armCountdown();
  }

  /**
   * 覆盖层取消边：接收确认卡/PIN 对话框渲染于 Index 根 Stack 兄弟子树，
   * 触摸不冒泡进本页——overlay 非 null（交互邀请）即取消倒计时；解除不恢复。
   */
  @Monitor('model.overlay')
  onOverlayChange(): void {
    if (this.model.overlay !== null) {
      this.applyDecision('overlay');
    }
  }

  /**
   * 终态全成 arming seam（决策单源 armBatchCountdown）：已在屏页面经快照更新
   * 到达终态无新 ON_SHOWN——可见立即派 shown 开计，不可见留 armed 候 ON_SHOWN。
   */
  private armCountdown(): void {
    const d: BatchArmingDecision = armBatchCountdown(this.countdownArmed, this.vm.summary().outcome,
      this.pageShown, this.cd);
    this.countdownArmed = d.armed;
    this.cd = d.state;
    if (d.dispatchShown) {
      this.applyDecision('shown');
    }
  }

  /**
   * 导航观察者回调：navDestinationId 级归属过滤（同名多实例不串）——自身 id
   * 懒获取，ON_SHOWN 维护可见旗标＋开计 / ON_HIDDEN 清旗标＋取消（含前后台语义）。
   */
  private onNavDestinationUpdate(info: uiObserver.NavDestinationInfo): void {
    if (this.batchNavId === '') {
      const own: uiObserver.NavDestinationInfo | undefined = this.queryNavDestinationInfo();
      if (own === undefined) {
        return;
      }
      this.batchNavId = own.navDestinationId;
    }
    if (info.navDestinationId !== this.batchNavId) {
      return;
    }
    if (info.state === uiObserver.NavDestinationState.ON_SHOWN) {
      this.pageShown = true;
      this.applyDecision('shown');
    } else if (info.state === uiObserver.NavDestinationState.ON_HIDDEN) {
      this.pageShown = false;
      this.applyDecision('hidden');
    }
  }

  /** reducer 决策应用：次态整体替换＋按旗标执行定时器/导航副作用。 */
  private applyDecision(event: DoneCountdownEvent): void {
    const d: DoneCountdownDecision = reduceDoneCountdown(this.cd, event);
    this.cd = d.state;
    if (d.startTimer) {
      this.countdownTimer = setInterval((): void => {
        this.applyDecision('tick');
      }, DONE_COUNTDOWN_TICK_MS);
    }
    if (d.stopTimer) {
      this.clearCountdownTimer();
    }
    if (d.finish) {
      this.finish();
    }
  }

  /** 手点「完成」与归零 finish 旗标共用唯一出口（清定时器＋清栈回 S01）。 */
  private finish(): void {
    this.clearCountdownTimer();
    if (this.navStack !== null) {
      this.navStack.clear();
    }
  }

  private clearCountdownTimer(): void {
    if (this.countdownTimer >= 0) {
      clearInterval(this.countdownTimer);
      this.countdownTimer = -1;
    }
  }

  /** 完成钮文案：计数中占位符串（done_done_countdown 三语复用），其余态静态 batch_done。 */
  private doneButtonLabel(): Resource | string {
    if (this.cd.phase === 'counting' && this.cd.seconds > 0) {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      return localeStringFormat(context, $r('app.string.done_done_countdown'), this.cd.seconds);
    }
    return $r('app.string.batch_done');
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private formatSpeed(bps: number): string {
    if (bps < 1024) {
      return `${bps.toFixed(0)} B/s`;
    }
    if (bps < 1024 * 1024) {
      return `${(bps / 1024).toFixed(1)} KB/s`;
    }
    return `${(bps / (1024 * 1024)).toFixed(1)} MB/s`;
  }

  private deviceTypeOf(fingerprint: string): string {
    const snapshot = this.model.snapshot;
    if (snapshot !== null) {
      for (const peer of snapshot.peers) {
        if (peer.fingerprint === fingerprint) {
          return peer.deviceType;
        }
      }
    }
    return 'mobile';
  }

  private statusText(row: BatchRow): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (row.state === 'queued') {
      return this.stringOf($r('app.string.batch_state_queued'));
    }
    if (row.state === 'sending') {
      return localeStringFormat(context, $r('app.string.batch_state_sending'),
        row.progress, this.formatSpeed(row.speedBps));
    }
    if (row.state === 'completed') {
      return this.stringOf($r('app.string.batch_state_success'));
    }
    if (row.state === 'failed') {
      return localeStringFormat(context, $r('app.string.batch_state_failed'), row.failureReason);
    }
    if (row.state === 'declined') {
      return this.stringOf($r('app.string.batch_state_declined'));
    }
    return this.stringOf($r('app.string.batch_state_cancelled'));
  }

  private isActive(row: BatchRow): boolean {
    return row.state === 'queued' || row.state === 'sending';
  }

  private chipText(): string {
    const summary: BatchSummary = this.vm.summary();
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (summary.outcome === null) {
      return this.stringOf($r('app.string.batch_chip_sending'));
    }
    if (summary.outcome === SendBatchOutcomeKind.ALL_SUCCEEDED) {
      return this.stringOf($r('app.string.batch_chip_all_success'));
    }
    if (summary.outcome === SendBatchOutcomeKind.ALL_FAILED) {
      return this.stringOf($r('app.string.batch_chip_all_failed'));
    }
    return localeStringFormat(context, $r('app.string.batch_chip_partial'), summary.succeeded, summary.total);
  }

  private chipColors(): string[] {
    const summary: BatchSummary = this.vm.summary();
    if (summary.outcome === null) {
      return [tokenColor('brand', this.mode), tokenColor('selected', this.mode)];
    }
    if (summary.outcome === SendBatchOutcomeKind.ALL_SUCCEEDED) {
      return [tokenColor('success', this.mode), tokenColor('successSoft', this.mode)];
    }
    if (summary.outcome === SendBatchOutcomeKind.ALL_FAILED) {
      return [tokenColor('danger', this.mode), tokenColor('dangerSoft', this.mode)];
    }
    return [tokenColor('warning', this.mode), tokenColor('warningSoft', this.mode)];
  }

  private progressTone(row: BatchRow): string {
    if (row.state === 'completed') {
      return 'success';
    }
    if (row.state === 'failed') {
      return 'danger';
    }
    return 'brand';
  }

  private cancelOne(row: BatchRow): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    const outcome: CancelOutcome = this.vm.cancel(dispatch, row.sessionId);
    if (outcome.removedFromQueue) {
      this.model.enqueueToast(this.stringOf($r('app.string.batch_cancel_local')));
    } else if (outcome.sentRemoteCancel) {
      this.model.enqueueToast(this.stringOf($r('app.string.batch_cancel_remote')));
    } else {
      this.model.enqueueToast(this.stringOf($r('app.string.batch_cancel_rejected')));
    }
  }

  private retryOne(row: BatchRow): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    const newId: string | null = this.vm.retry(dispatch, row.sessionId);
    if (newId === null) {
      this.model.enqueueToast(this.stringOf($r('app.string.batch_retry_unavailable')));
    }
  }

  private cancelAll(): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    const outcomes: CancelOutcome[] = this.vm.cancelAll(dispatch);
    let local: number = 0;
    let remote: number = 0;
    for (const outcome of outcomes) {
      if (outcome.removedFromQueue) {
        local += 1;
      } else if (outcome.sentRemoteCancel) {
        remote += 1;
      }
    }
    if (local > 0) {
      this.model.enqueueToast(this.stringOf($r('app.string.batch_cancel_local')));
    }
    if (remote > 0) {
      this.model.enqueueToast(this.stringOf($r('app.string.batch_cancel_remote')));
    }
  }

  private viewResult(): void {
    const summary: BatchSummary = this.vm.summary();
    const single: boolean = this.vm.rows.length === 1;
    const succeeded: boolean = summary.outcome === SendBatchOutcomeKind.ALL_SUCCEEDED;
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let peerAlias: string;
    let failureReason: string = '';
    let retry: DoneRetrySeed | null = null;
    if (single) {
      const row: BatchRow = this.vm.rows[0];
      peerAlias = row.alias;
      failureReason = row.failureReason;
      if (row.state === 'failed' && isRetryableFailure(row.failureReason)) {
        retry = { sessionId: row.sessionId, fingerprint: row.fingerprint, alias: row.alias, totalBytes: 0 };
      }
    } else {
      peerAlias = localeStringFormat(context, $r('app.string.batch_peer_multi'), summary.total);
      if (!succeeded) {
        failureReason = localeStringFormat(context, $r('app.string.batch_partial_reason'),
          summary.succeeded, summary.total);
      }
    }
    const param: DoneNavParam = {
      direction: 'outgoing',
      outcome: succeeded ? 'completed' : 'failed',
      peerAlias: peerAlias,
      failureReason: failureReason,
      fileCount: 0,
      saved: [],
      retry: retry,
      clipboard: null
    };
    if (this.navStack !== null) {
      this.navStack.pushPath({ name: 'DonePage', param: param });
    }
  }

  @Builder
  batchRow(row: BatchRow) {
    Row({ space: SPACE_8 }) {
      Column() {
        SymbolGlyph($r('sys.symbol.phone'))
          .fontSize(18)
          .fontColor([deviceTypeTint(this.deviceTypeOf(row.fingerprint), this.mode).fg])
      }
      .width(32)
      .height(32)
      .borderRadius(RADIUS_ICON)
      .backgroundColor(deviceTypeTint(this.deviceTypeOf(row.fingerprint), this.mode).soft)
      .justifyContent(FlexAlign.Center)

      Column({ space: SPACE_4 }) {
        Text(row.alias)
          .fontSize(FONT_CARD_TITLE)
          .fontWeight(FONT_CARD_TITLE_WEIGHT)
          .fontColor(tokenColor('textPrimary', this.mode))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.statusText(row))
          .fontSize(FONT_SUBTITLE)
          .fontColor(tokenColor('textSecondary', this.mode))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.isActive(row)) {
          ProgressTrack({ progress: row.progress, tone: this.progressTone(row), mode: this.mode })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.isActive(row)) {
        Button($r('app.string.batch_cancel'))
          .height(32)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('groupBackground', this.mode))
          .fontColor(tokenColor('textPrimary', this.mode))
          .fontSize(FONT_SUBTITLE)
          .onClick(() => {
            this.cancelOne(row);
          })
      } else {
        Column({ space: SPACE_4 }) {
          TransferBadge({ state: row.state, mode: this.mode })
          if (row.state === 'failed') {
            Button($r('app.string.batch_retry'))
              .height(32)
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('selected', this.mode))
              .fontColor(tokenColor('brand', this.mode))
              .fontSize(FONT_SUBTITLE)
              .onClick(() => {
                this.retryOne(row);
              })
          }
        }
        .alignItems(HorizontalAlign.End)
      }
    }
    .width('100%')
    .padding({ top: SPACE_12, bottom: SPACE_12, left: SPACE_16, right: SPACE_16 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
  }

  build() {
    Column() {
      Row({ space: SPACE_8 }) {
        Column() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(22)
            .fontColor([tokenColor('textPrimary', this.mode)])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          if (this.navStack !== null) {
            this.navStack.pop();
          }
        })
        Text($r('app.string.batch_title'))
          .fontSize(FONT_TITLE_SECONDARY)
          .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
          .fontColor(tokenColor('textPrimary', this.mode))
          .layoutWeight(1)
        Text(this.chipText())
          .fontSize(FONT_SUBTITLE)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.chipColors()[0])
          .padding({ left: SPACE_8, right: SPACE_8, top: SPACE_4, bottom: SPACE_4 })
          .borderRadius(RADIUS_BADGE)
          .backgroundColor(this.chipColors()[1])
      }
      .width('100%')

      Text($r('app.string.batch_queue_note'))
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textSecondary', this.mode))
        .width('100%')
        .margin({ top: SPACE_8, bottom: SPACE_8 })

      List({ space: SPACE_8 }) {
        ForEach(this.vm.rows, (row: BatchRow) => {
          ListItem() {
            this.batchRow(row)
          }
        }, (row: BatchRow) => `${row.sessionId}:${row.state}:${row.progress}`)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Auto)

      Row({ space: SPACE_12 }) {
        if (!this.vm.allTerminal()) {
          Button($r('app.string.batch_cancel_all'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('dangerSoft', this.mode))
            .fontColor(tokenColor('danger', this.mode))
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.cancelAll();
            })
        } else {
          Button($r('app.string.batch_view_result'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('groupBackground', this.mode))
            .fontColor(tokenColor('textPrimary', this.mode))
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.viewResult();
            })
          Button(this.doneButtonLabel())
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('brand', this.mode))
            .fontColor(Color.White)
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.finish();
            })
        }
      }
      .width('100%')
      .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_8, bottom: SPACE_8 })
      .backgroundBlurStyle(MATERIAL_TAB_BAR)
      .backgroundColor(tokenColor('cardBackground', this.mode))
    }
    .width('100%')
    .height('100%')
    .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SCREEN_MARGIN_TOP })
    .backgroundColor(tokenColor('pageBackground', this.mode))
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.applyDecision('touch');
      }
    })
  }
}
