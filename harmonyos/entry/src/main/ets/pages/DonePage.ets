/**
 * S07 完成态：完成英雄卡（70vp 对勾圈弹性入场+标题+副题+落地徽章「已保存到
 * Download/AirLane」文件态+扩展块冲突重命名说明 Minor5）→底部双钮（查看历史
 * 方向预置/完成回 S01）。失败态（红圈叉+失败原因+出站可重试入口）。剪贴板
 * 「已写入剪贴板」紫徽章归阶段 4 剪贴板判定域。
 */
import { common } from '@kit.AbilityKit';
import { curves } from '@kit.ArkUI';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { renamedPairsFromSaved, RenamedPair } from '../ui/viewmodel/ReceiveViewModel';
import { DoneNavParam, BatchNavParam } from '../ui/viewmodel/NavParams';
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
  @Param mode: TokenColorMode = 'light';
  @Event onOpenHistory: (direction: 'incoming' | 'outgoing') => void = () => {};
  @Local heroScale: number = 0;

  aboutToAppear(): void {
    this.getUIContext().animateTo({ curve: curves.springMotion(0.4, 0.7) }, () => {
      this.heroScale = 1;
    });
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

  private renamedPairs(): RenamedPair[] {
    return this.param !== null ? renamedPairsFromSaved(this.param.saved) : [];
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
                .fontColor([this.completed() ? tokenColor('success', this.mode) : tokenColor('danger', this.mode)])
            }
            .width(70)
            .height(70)
            .borderRadius(35)
            .backgroundColor(this.completed() ? tokenColor('successSoft', this.mode) : tokenColor('dangerSoft', this.mode))
            .justifyContent(FlexAlign.Center)
            .scale({ x: this.heroScale, y: this.heroScale })

            Text(this.title())
              .fontSize(FONT_TITLE_LARGE - 8)
              .fontWeight(FONT_TITLE_LARGE_WEIGHT)
              .fontColor(tokenColor('textPrimary', this.mode))
            Text(this.subtitle())
              .fontSize(FONT_BODY)
              .fontColor(tokenColor('textSecondary', this.mode))

            if (this.incoming() && this.completed()) {
              Row({ space: SPACE_4 }) {
                SymbolGlyph($r('sys.symbol.arrow_down_circle'))
                  .fontSize(14)
                  .fontColor([tokenColor('success', this.mode)])
                Text($r('app.string.done_saved_badge'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('success', this.mode))
              }
              .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_8, bottom: SPACE_8 })
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('successSoft', this.mode))
            }

            if (!this.completed() && this.param !== null && this.param.failureReason !== '') {
              Text(this.param.failureReason)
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
        Button($r('app.string.done_done'))
          .layoutWeight(1)
          .height(44)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('brand', this.mode))
          .fontColor(Color.White)
          .fontSize(FONT_BODY)
          .onClick(() => {
            if (this.navStack !== null) {
              this.navStack.clear();
            }
          })
      }
      .width('100%')
      .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_8, bottom: SPACE_8 })
      .backgroundColor(tokenColor('cardBackground', this.mode))
    }
    .width('100%')
    .height('100%')
    .backgroundColor(tokenColor('pageBackground', this.mode))
  }
}
