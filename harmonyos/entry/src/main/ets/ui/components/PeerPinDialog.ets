/**
 * 对端 PIN 对话框（A 稿 5.2，发送侧）：居中 THICK 材质——标题+正文+密码输入
 * （数字键盘+掩码+自动聚焦）+错误行（红字+输入框 shake+清空重焦）+「记住此设备
 * 的 PIN」勾选（默认勾选）+取消/发送双钮。
 * 遮罩点击=取消发送（onCancel→resolve null，不关弹误发）；取消同语义。
 * PIN 值仅经 onSubmit 回调流向出站编排——掩码值不入状态文本/日志（Constraint 3）。
 * 群发遇 401 不弹此框（failFast 由出站编排承担）。
 */
import { TokenColorMode, tokenColor,
  RADIUS_SHEET, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_BODY, FONT_SUBTITLE,
  MATERIAL_DIALOG, SCRIM_COLOR } from '../theme/Token';

const PIN_INPUT_KEY: string = 'peerPinInput';

@ComponentV2
export struct PeerPinDialog {
  @Require @Param targetAlias: string;
  /** 错误行呈现态（401 重试失败由编排侧置位；shake+清空重焦随 Monitor 触发）。 */
  @Param errorVisible: boolean = false;
  @Param mode: TokenColorMode = 'light';
  @Event onSubmit: (pin: string, remember: boolean) => void = () => {};
  @Event onCancel: () => void = () => {};
  @Local pinText: string = '';
  @Local remember: boolean = true;
  @Local shakeOffset: number = 0;

  aboutToAppear(): void {
    if (this.errorVisible) {
      this.playShake();
    }
  }

  @Monitor('errorVisible')
  onErrorVisibleChange(): void {
    if (this.errorVisible) {
      this.pinText = '';
      this.playShake();
      this.getUIContext().getFocusController().requestFocus(PIN_INPUT_KEY);
    }
  }

  private playShake(): void {
    this.getUIContext().keyframeAnimateTo({ iterations: 1 }, [
      { duration: 60, event: (): void => { this.shakeOffset = -8; } },
      { duration: 60, event: (): void => { this.shakeOffset = 8; } },
      { duration: 60, event: (): void => { this.shakeOffset = -6; } },
      { duration: 60, event: (): void => { this.shakeOffset = 6; } },
      { duration: 60, event: (): void => { this.shakeOffset = 0; } }
    ]);
  }

  private submit(): void {
    if (this.pinText === '') {
      return;
    }
    const pin: string = this.pinText;
    const remember: boolean = this.remember;
    this.pinText = '';
    this.onSubmit(pin, remember);
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(SCRIM_COLOR)
        .onClick(() => {
          this.onCancel();
        })

      Column({ space: SPACE_12 }) {
        Text($r('app.string.peer_pin_title'))
          .fontSize(FONT_TITLE_SECONDARY)
          .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
          .fontColor(tokenColor('textPrimary', this.mode))
        Text($r('app.string.peer_pin_message', this.targetAlias))
          .fontSize(FONT_BODY)
          .fontColor(tokenColor('textSecondary', this.mode))

        TextInput({ placeholder: $r('app.string.peer_pin_placeholder'), text: this.pinText })
          .key(PIN_INPUT_KEY)
          .type(InputType.NUMBER_PASSWORD)
          .maxLength(16)
          .defaultFocus(true)
          .height(48)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('pageBackground', this.mode))
          .fontColor(tokenColor('textPrimary', this.mode))
          .translate({ x: this.shakeOffset })
          .onChange((value: string) => {
            this.pinText = value;
          })
          .onSubmit(() => {
            this.submit();
          })

        if (this.errorVisible) {
          Text($r('app.string.peer_pin_error'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('danger', this.mode))
        }

        Row({ space: SPACE_8 }) {
          Checkbox()
            .select(this.remember)
            .selectedColor(tokenColor('brand', this.mode))
            .width(20)
            .height(20)
            .onChange((checked: boolean) => {
              this.remember = checked;
            })
          Text($r('app.string.peer_pin_remember'))
            .fontSize(FONT_BODY)
            .fontColor(tokenColor('textPrimary', this.mode))
            .onClick(() => {
              this.remember = !this.remember;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: SPACE_12 }) {
          Button($r('app.string.peer_pin_cancel'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('groupBackground', this.mode))
            .fontColor(tokenColor('textPrimary', this.mode))
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.onCancel();
            })
          Button($r('app.string.peer_pin_send'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('brand', this.mode))
            .fontColor(Color.White)
            .fontSize(FONT_BODY)
            .enabled(this.pinText !== '')
            .onClick(() => {
              this.submit();
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(SPACE_16 + SPACE_4)
      .borderRadius(RADIUS_SHEET)
      .backgroundColor(tokenColor('cardBackground', this.mode))
      .backgroundBlurStyle(MATERIAL_DIALOG)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }
}
