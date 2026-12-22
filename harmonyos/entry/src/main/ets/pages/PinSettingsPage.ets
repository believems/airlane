/**
 * S12 设置接收 PIN：nav-head→PIN 编辑卡（新 PIN+确认 PIN 双输入掩码数字键盘+
 * 关闭 PIN 危险红字/保存双钮）→说明 note（asset 存储/修改即旧 PIN 失效/对端
 * 记忆作废重记）。保存校验 4-16 位数字+两次一致（Toast 拦截）；保存成功入系统
 * Asset；关闭走危险确认（发送方可无需 PIN 直接上传后果明示）；已关态再点关闭
 * →Toast「接收 PIN 已是关闭状态」。PIN 值仅经掩码输入→dispatch.saveOwnPin，
 * 不入状态文本/日志/Toast（Constraint 3）。
 */
import { common } from '@kit.AbilityKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { SettingsViewModel } from '../ui/viewmodel/SettingsViewModel';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { localeString } from '../ui/theme/LocaleText';
import { TokenColorMode, tokenColor,
  RADIUS_CARD, RADIUS_BUTTON, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE } from '../ui/theme/Token';

@ComponentV2
export struct PinSettingsPage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  @Local vm: SettingsViewModel = new SettingsViewModel();
  @Local newPin: string = '';
  @Local confirmPin: string = '';

  aboutToAppear(): void {
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
  }

  private errorRes(key: string): Resource {
    if (key === 'pin_err_length') {
      return $r('app.string.pin_err_length');
    }
    if (key === 'pin_err_mismatch') {
      return $r('app.string.pin_err_mismatch');
    }
    return $r('app.string.pin_err_empty');
  }

  private save(): void {
    const error: string = this.vm.saveOwnPin(this.dispatch, this.newPin, this.confirmPin);
    if (error !== '') {
      this.toast(this.errorRes(error));
      return;
    }
    this.newPin = '';
    this.confirmPin = '';
    this.toast($r('app.string.pin_saved'));
  }

  private requestDisable(): void {
    if (!this.vm.requestDisable(this.model, this.dispatch)) {
      this.toast($r('app.string.pin_already_off'));
    }
  }

  build() {
    Stack() {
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
          Text($r('app.string.pin_title'))
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
            .layoutWeight(1)
        }
        .width('100%')

        Scroll() {
          Column({ space: SPACE_16 }) {
            Column({ space: SPACE_12 }) {
              Text($r('app.string.pin_title'))
                .fontSize(FONT_CARD_TITLE)
                .fontWeight(FONT_CARD_TITLE_WEIGHT)
                .fontColor(tokenColor('textPrimary', this.mode))
                .width('100%')

              TextInput({ placeholder: $r('app.string.pin_new_placeholder'), text: this.newPin })
                .type(InputType.NUMBER_PASSWORD)
                .maxLength(16)
                .height(48)
                .borderRadius(RADIUS_BUTTON)
                .backgroundColor(tokenColor('pageBackground', this.mode))
                .fontColor(tokenColor('textPrimary', this.mode))
                .onChange((value: string) => {
                  this.newPin = value;
                })
              TextInput({ placeholder: $r('app.string.pin_confirm_placeholder'), text: this.confirmPin })
                .type(InputType.NUMBER_PASSWORD)
                .maxLength(16)
                .height(48)
                .borderRadius(RADIUS_BUTTON)
                .backgroundColor(tokenColor('pageBackground', this.mode))
                .fontColor(tokenColor('textPrimary', this.mode))
                .onChange((value: string) => {
                  this.confirmPin = value;
                })

              Row({ space: SPACE_12 }) {
                Button($r('app.string.pin_disable'))
                  .layoutWeight(1)
                  .height(44)
                  .borderRadius(RADIUS_BUTTON)
                  .backgroundColor(tokenColor('dangerSoft', this.mode))
                  .fontColor(tokenColor('danger', this.mode))
                  .fontSize(FONT_BODY)
                  .onClick(() => {
                    this.requestDisable();
                  })
                Button($r('app.string.pin_save'))
                  .layoutWeight(1)
                  .height(44)
                  .borderRadius(RADIUS_BUTTON)
                  .backgroundColor(tokenColor('brand', this.mode))
                  .fontColor(Color.White)
                  .fontSize(FONT_BODY)
                  .onClick(() => {
                    this.save();
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(SPACE_16)
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))
            .alignItems(HorizontalAlign.Start)

            Text($r('app.string.pin_note'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textSecondary', this.mode))
              .width('100%')
          }
          .width('100%')
          .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_12, bottom: SPACE_28 })
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .align(Alignment.TopStart)
      }
      .width('100%')
      .height('100%')
      .padding({ top: SCREEN_MARGIN_TOP })
      .backgroundColor(tokenColor('pageBackground', this.mode))

      if (this.vm.disableConfirmVisible) {
        ConfirmDialog({
          title: $r('app.string.pin_disable_confirm_title'),
          message: $r('app.string.pin_disable_confirm_message'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.vm.confirmDisable(this.dispatch);
            this.toast($r('app.string.pin_disabled'));
          },
          onCancel: (): void => {
            this.vm.disableConfirmVisible = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}