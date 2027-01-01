/**
 * S07 完成态：完成英雄卡（70vp 对勾圈弹性入场+标题+副题+落地徽章+扩展块）→
 * 底部双钮（查看历史方向预置/完成回 S01）。文件态绿徽章「已保存到 Download/
 * AirLane」+冲突重命名说明（Minor5）；剪贴板态蓝底对勾（区别成功绿）+紫徽章
 * 「已写入剪贴板」+扩展块（文本预览截断/图片粘贴提示）。失败态（红圈叉+失败
 * 原因+出站可重试入口）。剪贴板完成态载荷经 DoneNavParam.clipboard 透传，写回
 * 异步完成晚于终态路由时经快照变化重读 AppHost 簿记补呈（消费 ?? null）。
 * 「完成」钮成功完成态承载 10s 倒计时归零自动回 S01（与手点同一 finish 出口）；
 * 任何触摸/覆盖层弹出/页面不可见即取消且不恢复，失败态不计（保留重试入口）。
 */
import { common } from '@kit.AbilityKit';
import { curves, uiObserver } from '@kit.ArkUI';
import { Callback } from '@kit.BasicServicesKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { AppHost } from '../ui/AppHost';
import { renamedPairsFromSaved, RenamedPair } from '../ui/viewmodel/ReceiveViewModel';
import { badgeDomain, SavedBadgeDomain, galleryBadge, GalleryBadgeState } from '../ui/viewmodel/DoneBadge';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { photoTypeOfMime, GallerySaveOutcome } from '../runtime/GallerySavePlan';
import { DoneNavParam, BatchNavParam, DoneClipboardInfo } from '../ui/viewmodel/NavParams';
import { DoneCountdownState, DoneCountdownDecision, DoneCountdownEvent,
  initialDoneCountdownState, doneCountdownEnabled, reduceDoneCountdown,
  DONE_COUNTDOWN_TICK_MS } from '../ui/viewmodel/DoneCountdown';
import { failureTextKey } from '../ui/viewmodel/FailureText';
import { isRetryableFailure } from '../core/session/RetrySpec';
import { TokenColorMode, tokenColor,
  RADIUS_CARD, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SPACE_28,
  FONT_TITLE_LARGE, FONT_TITLE_LARGE_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE } from '../ui/theme/Token';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';

@ComponentV2
export struct DonePage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  @Param param: DoneNavParam | null = null;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  @Event onOpenHistory: (direction: 'incoming' | 'outgoing') => void = () => {};
  @Local heroScale: number = 0;
  @Local clipboardInfo: DoneClipboardInfo | null = null;
  /** 完成钮倒计时状态（决策全委托 reduceDoneCountdown，整体替换驱动重渲染）。 */
  @Local cd: DoneCountdownState = initialDoneCountdownState(false);
  private countdownTimer: number = -1;
  private doneNavId: string = '';
  private navObserverCb: Callback<uiObserver.NavDestinationInfo> | null = null;

  aboutToAppear(): void {
    this.clipboardInfo = this.param !== null ? (this.param.clipboard ?? null) : null;
    this.cd = initialDoneCountdownState(doneCountdownEnabled(this.param));
    this.navObserverCb = (info: uiObserver.NavDestinationInfo): void => {
      this.onNavDestinationUpdate(info);
    };
    this.getUIContext().getUIObserver().on('navDestinationUpdate', this.navObserverCb);
    this.getUIContext().animateTo({ curve: curves.springMotion(0.4, 0.7) }, () => {
      this.heroScale = 1;
    });
  }

  aboutToDisappear(): void {
    this.clearCountdownTimer();
    if (this.navObserverCb !== null) {
      this.getUIContext().getUIObserver().off('navDestinationUpdate', this.navObserverCb);
      this.navObserverCb = null;
    }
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
   * 导航观察者回调：navDestinationId 级归属过滤（同名多实例不串）——自身 id
   * 懒获取（aboutToAppear 时组件可能尚未挂载，首个回调内查询可达；查询
   * undefined 忽略该事件），ON_SHOWN 开计 / ON_HIDDEN 取消（含前后台语义）。
   */
  private onNavDestinationUpdate(info: uiObserver.NavDestinationInfo): void {
    if (this.doneNavId === '') {
      const own: uiObserver.NavDestinationInfo | undefined = this.queryNavDestinationInfo();
      if (own === undefined) {
        return;
      }
      this.doneNavId = own.navDestinationId;
    }
    if (info.navDestinationId !== this.doneNavId) {
      return;
    }
    if (info.state === uiObserver.NavDestinationState.ON_SHOWN) {
      this.applyDecision('shown');
    } else if (info.state === uiObserver.NavDestinationState.ON_HIDDEN) {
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

  /** 完成钮文案：计数中占位符串（随应用偏好语言），其余态静态 done_done。 */
  private doneButtonLabel(): Resource | string {
    if (this.cd.phase === 'counting' && this.cd.seconds > 0) {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      return localeStringFormat(context, $r('app.string.done_done_countdown'), this.cd.seconds);
    }
    return $r('app.string.done_done');
  }

  /**
   * 写回异步补呈：收向完成态且 clipboard 缺省时，快照变化（写回完成事件驱动
   * refresh）重读 AppHost 按落盘路径簿记——写回晚于终态路由时补呈紫徽章/预览。
   */
  @Monitor('model.snapshot')
  onSnapshotChange(): void {
    if (this.clipboardInfo !== null || this.param === null) {
      return;
    }
    if (this.param.direction !== 'incoming' || this.param.outcome !== 'completed' ||
      this.param.saved.length === 0) {
      return;
    }
    const host: AppHost | null = AppHost.current();
    if (host !== null) {
      this.clipboardInfo = host.clipboardWritebackOfPath(this.param.saved[0].finalPath);
    }
  }

  /** 剪贴板完成态判定（收向完成+写回载荷在位——蓝底对勾/紫徽章/扩展块消费）。 */
  private clipboardActive(): boolean {
    return this.clipboardInfo !== null && this.incoming() && this.completed();
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private completed(): boolean {
    return this.param !== null && this.param.outcome === 'completed';
  }

  private incoming(): boolean {
    return this.param !== null && this.param.direction === 'incoming';
  }

  private title(): Resource {
    if (!this.completed()) {
      return $r('app.string.done_failed_title');
    }
    return this.incoming() ? $r('app.string.done_receive_title') : $r('app.string.done_send_title');
  }

  private subtitle(): string {
    if (this.param === null) {
      return '';
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let text: string = this.param.peerAlias;
    if (this.param.fileCount > 0) {
      text += ` · ${localeStringFormat(context, $r('app.string.done_file_count'), this.param.fileCount)}`;
    }
    return text;
  }

  /**
   * 落地徽章诚实呈现（三态，判定单源 badgeDomain 纯函数）：按实际终路径判落盘
   * 域——公共下载目录（停机坪真实路径前缀命中）显「已保存到系统下载目录」；
   * 沙箱兜底态显「已保存到应用目录」；零落盘（none）不出徽章（外层渲染条件
   * 承载），落盘域变化（探针失败回退沙箱）如实。
   */
  /**
   * 历史镜像对位记录（fileId 对位键）：param.saved[0].fileId ↔ record.fileId
   * 精确对位（清理后 sourcePath 改写 galleryUri 不失配），多命中取 finishedAtMs 最新。
   * 徽章数据源切历史镜像现势（param 静态值仅初始呈现），快照 refresh 响应式。
   */
  private mirrorRecord(): HistoryEntryRecord | null {
    const param: DoneNavParam | null = this.param;
    const snapshot = this.model.snapshot;
    if (param === null || param.saved.length === 0 || snapshot === null) {
      return null;
    }
    const fileId: string = param.saved[0].fileId;
    if (fileId === '') {
      return null;
    }
    let best: HistoryEntryRecord | null = null;
    for (const record of snapshot.history) {
      if (record.direction === 'incoming' && (record.fileId ?? '') === fileId) {
        if (best === null || record.finishedAtMs > best.finishedAtMs) {
          best = record;
        }
      }
    }
    return best;
  }

  /** 落盘域判定数据源＝历史镜像现势 sourcePath（缺对位回落 param 静态终路径）。 */
  private currentSavedPath(): string {
    const record: HistoryEntryRecord | null = this.mirrorRecord();
    if (record !== null) {
      return record.sourcePath ?? '';
    }
    return this.param !== null && this.param.saved.length > 0 ? this.param.saved[0].finalPath : '';
  }

  /** 图库资产 URI 现势（历史镜像对位记录）。 */
  private currentGalleryUri(): string {
    const record: HistoryEntryRecord | null = this.mirrorRecord();
    return record !== null ? (record.galleryUri ?? '') : '';
  }

  /** 图库兜底资格（媒体 ∧ 图库开关开 ∧ 收向完成）——manual 按钮态判定输入。 */
  private galleryEligible(): boolean {
    const param: DoneNavParam | null = this.param;
    if (param === null || param.direction !== 'incoming' || param.outcome !== 'completed' ||
      param.saved.length === 0) {
      return false;
    }
    const snapshot = this.model.snapshot;
    const autoSave: boolean = snapshot !== null ? (snapshot.settings.galleryAutoSave ?? true) : true;
    const record: HistoryEntryRecord | null = this.mirrorRecord();
    const fileType: string = record !== null ? (record.fileType ?? '') : '';
    return autoSave && photoTypeOfMime(fileType) !== null;
  }

  private galleryBadgeState(): GalleryBadgeState {
    return galleryBadge(this.currentGalleryUri(), this.galleryEligible());
  }

  private badgeDomainOf(): SavedBadgeDomain {
    const host: AppHost | null = AppHost.current();
    const publicRoot: string = host !== null ? host.publicDownloadRoot() : '';
    return badgeDomain(this.currentSavedPath(), publicRoot);
  }

  private savedBadge(): Resource {
    const domain: SavedBadgeDomain = this.badgeDomainOf();
    if (domain === 'gallery') {
      return $r('app.string.done_saved_badge_gallery_only');
    }
    if (domain === 'public') {
      return $r('app.string.done_saved_badge_public');
    }
    return $r('app.string.done_saved_badge_sandbox');
  }

  /** 手动存图库（SaveButton 兜底，只增不删）：成功 Toast 注「下载副本仍保留」。 */
  private manualSaveToGallery(): void {
    const record: HistoryEntryRecord | null = this.mirrorRecord();
    const dispatch: AppDispatch | null = this.dispatch;
    if (record === null || dispatch === null) {
      return;
    }
    dispatch.saveHistoryEntryToGallery(record).then((outcome: GallerySaveOutcome): void => {
      if (outcome.ok) {
        this.toast($r('app.string.gallery_manual_saved_keep_copy'));
      } else {
        this.toast($r('app.string.gallery_save_failed'));
      }
    }).catch((): void => {
      this.toast($r('app.string.gallery_save_failed'));
    });
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
  }

  private renamedPairs(): RenamedPair[] {
    return this.param !== null ? renamedPairsFromSaved(this.param.saved) : [];
  }

  /**
   * 失败原因呈现（映射单源 failureTextKey）：settle_error→落盘失败提示键
   * done_fail_settle_error；其余原因原样呈现（透传诊断文本/已本地化超时
   * 文案）——内部码仍完整保留于日志与历史详情。
   */
  private failureReasonText(): string {
    const param: DoneNavParam | null = this.param;
    if (param === null) {
      return '';
    }
    if (failureTextKey(param.failureReason) !== '') {
      return this.stringOf($r('app.string.done_fail_settle_error'));
    }
    return param.failureReason;
  }

  private canRetry(): boolean {
    return this.param !== null && !this.completed() && this.param.direction === 'outgoing' &&
      this.param.retry !== null && isRetryableFailure(this.param.failureReason) && this.dispatch !== null;
  }

  private doRetry(): void {
    const dispatch: AppDispatch | null = this.dispatch;
    const param: DoneNavParam | null = this.param;
    if (dispatch === null || param === null || param.retry === null) {
      return;
    }
    const newId: string | null = dispatch.retryOutbound(param.retry.sessionId);
    if (newId === null || this.navStack === null) {
      return;
    }
    const batchParam: BatchNavParam = {
      sessions: [{ sessionId: newId, fingerprint: param.retry.fingerprint, alias: param.retry.alias }],
      totalBytes: param.retry.totalBytes,
      startedAtMs: Date.now()
    };
    this.navStack.replacePath({ name: 'BatchPage', param: batchParam });
  }

  build() {
    Column() {
      Scroll() {
        Column({ space: SPACE_16 }) {
          Column({ space: SPACE_12 }) {
            Column() {
              SymbolGlyph(this.completed() ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.xmark_circle_fill'))
                .fontSize(40)
                .fontColor([this.clipboardActive() ? tokenColor('brand', this.mode) :
                  (this.completed() ? tokenColor('success', this.mode) : tokenColor('danger', this.mode))])
            }
            .width(70)
            .height(70)
            .borderRadius(35)
            .backgroundColor(this.clipboardActive() ? tokenColor('selected', this.mode) :
              (this.completed() ? tokenColor('successSoft', this.mode) : tokenColor('dangerSoft', this.mode)))
            .justifyContent(FlexAlign.Center)
            .scale({ x: this.heroScale, y: this.heroScale })

            Text(this.title())
              .fontSize(FONT_TITLE_LARGE - 8)
              .fontWeight(FONT_TITLE_LARGE_WEIGHT)
              .fontColor(tokenColor('textPrimary', this.mode))
            Text(this.subtitle())
              .fontSize(FONT_BODY)
              .fontColor(tokenColor('textSecondary', this.mode))

            if (this.clipboardActive()) {
              Row({ space: SPACE_4 }) {
                SymbolGlyph(this.clipboardInfo !== null && this.clipboardInfo.kind === 'image' ?
                  $r('sys.symbol.picture_fill') : $r('sys.symbol.doc_plaintext'))
                  .fontSize(14)
                  .fontColor([tokenColor('purple', this.mode)])
                Text($r('app.string.clipboard_badge_written'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('purple', this.mode))
              }
              .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_8, bottom: SPACE_8 })
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('purpleSoft', this.mode))
            } else if (this.incoming() && this.completed() && this.badgeDomainOf() !== 'none') {
              Row({ space: SPACE_4 }) {
                SymbolGlyph($r('sys.symbol.arrow_down_circle'))
                  .fontSize(14)
                  .fontColor([tokenColor('success', this.mode)])
                Text(this.savedBadge())
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('success', this.mode))
              }
              .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_8, bottom: SPACE_8 })
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('successSoft', this.mode))
            }

            // 图库域正交 chip（双落：与落盘 chip/clipboard chip 并列；单落 domain=gallery
            // 时落盘 chip 已呈 gallery_only，不重复出）
            if (this.galleryBadgeState() === 'saved' && this.badgeDomainOf() !== 'gallery') {
              Row({ space: SPACE_4 }) {
                SymbolGlyph($r('sys.symbol.picture_fill'))
                  .fontSize(14)
                  .fontColor([tokenColor('success', this.mode)])
                Text($r('app.string.done_saved_badge_gallery'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('success', this.mode))
              }
              .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_8, bottom: SPACE_8 })
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('successSoft', this.mode))
            }

            // D1④ SaveButton 手动兜底（eligible ∧ 未存，独立于徽章 else-if 链外）
            if (this.galleryBadgeState() === 'manual') {
              Column({ space: SPACE_4 }) {
                Text($r('app.string.gallery_save_manual'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
                SaveButton({ text: SaveDescription.SAVE_TO_GALLERY, buttonType: ButtonType.Capsule })
                  .userCancelEvent(true)
                  .onClick((event: ClickEvent, result: SaveButtonOnClickResult): void => {
                    if (result === SaveButtonOnClickResult.SUCCESS) {
                      this.manualSaveToGallery();
                    } else if (result !== SaveButtonOnClickResult.CANCELED_BY_USER) {
                      this.toast($r('app.string.gallery_save_failed'));
                    }
                  })
              }
              .alignItems(HorizontalAlign.Center)
            }

            if (!this.completed() && this.param !== null && this.param.failureReason !== '') {
              Text(this.failureReasonText())
                .fontSize(FONT_SUBTITLE)
                .fontColor(tokenColor('danger', this.mode))
                .textAlign(TextAlign.Center)
            }

            if (this.canRetry()) {
              Button($r('app.string.done_retry'))
                .height(40)
                .borderRadius(RADIUS_BUTTON)
                .backgroundColor(tokenColor('selected', this.mode))
                .fontColor(tokenColor('brand', this.mode))
                .fontSize(FONT_BODY)
                .onClick(() => {
                  this.doRetry();
                })
            }
          }
          .width('100%')
          .padding({ top: SPACE_28, bottom: SPACE_28, left: SPACE_16, right: SPACE_16 })
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))
          .alignItems(HorizontalAlign.Center)

          if (this.clipboardActive() && this.clipboardInfo !== null) {
            Column({ space: SPACE_8 }) {
              if (this.clipboardInfo.kind === 'text') {
                Text($r('app.string.clipboard_preview_label'))
                  .fontSize(FONT_CARD_TITLE)
                  .fontWeight(FONT_CARD_TITLE_WEIGHT)
                  .fontColor(tokenColor('textPrimary', this.mode))
                  .width('100%')
                Text(this.clipboardInfo.previewText)
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
                  .maxLines(4)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              } else {
                Text($r('app.string.clipboard_image_paste_hint'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
                  .width('100%')
              }
            }
            .width('100%')
            .padding(SPACE_16)
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))
            .alignItems(HorizontalAlign.Start)
          }

          if (this.renamedPairs().length > 0) {
            Column({ space: SPACE_8 }) {
              Text($r('app.string.done_renamed_title'))
                .fontSize(FONT_CARD_TITLE)
                .fontWeight(FONT_CARD_TITLE_WEIGHT)
                .fontColor(tokenColor('textPrimary', this.mode))
                .width('100%')
              ForEach(this.renamedPairs(), (pair: RenamedPair) => {
                Text($r('app.string.done_renamed_line', pair.original, pair.final))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
                  .width('100%')
              }, (pair: RenamedPair) => `${pair.original}->${pair.final}`)
            }
            .width('100%')
            .padding(SPACE_16)
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_28, bottom: SPACE_16 })
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)

      Row({ space: SPACE_12 }) {
        Button($r('app.string.done_view_history'))
          .layoutWeight(1)
          .height(44)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('groupBackground', this.mode))
          .fontColor(tokenColor('textPrimary', this.mode))
          .fontSize(FONT_BODY)
          .onClick(() => {
            this.onOpenHistory(this.param !== null ? this.param.direction : 'incoming');
            if (this.navStack !== null) {
              this.navStack.clear();
            }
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
      .width('100%')
      .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_8, bottom: SPACE_8 })
      .backgroundColor(tokenColor('cardBackground', this.mode))
    }
    .width('100%')
    .height('100%')
    .backgroundColor(tokenColor('pageBackground', this.mode))
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.applyDecision('touch');
      }
    })
  }
}
