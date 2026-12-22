/**
 * 全局 Toast 宿主（A 稿 5.8）：底部居中，2.3s 自动消隐；队列 FIFO——队首
 * 呈现计时，消隐后出队（onExpired），队列非空即续呈下一条。
 * 消息文本由调用方经资源键取串入队（本组件只呈现串，不持有文案）。
 */
import { TokenColorMode, tokenColor, RADIUS_BUTTON, SPACE_8, SPACE_16, SPACE_28,
  FONT_BODY, TOAST_DURATION_MS } from '../theme/Token';

@ComponentV2
export struct ToastHost {
  @Require @Param messages: string[];
  @Param mode: TokenColorMode = 'light';
  @Event onExpired: () => void = () => {};
  @Local current: string = '';
  @Local showing: boolean = false;
  private timerId: number = -1;

  aboutToAppear(): void {
    this.pump();
  }

  aboutToDisappear(): void {
    this.clearTimer();
  }

  @Monitor('messages')
  onMessagesChange(): void {
    this.pump();
  }

  private clearTimer(): void {
    if (this.timerId !== -1) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
  }

  private pump(): void {
    if (this.showing || this.messages.length === 0) {
      return;
    }
    this.current = this.messages[0];
    this.showing = true;
    this.timerId = setTimeout(() => {
      this.timerId = -1;
      this.showing = false;
      this.onExpired();
    }, TOAST_DURATION_MS);
  }

  build() {
    Column() {
      if (this.showing) {
        Text(this.current)
          .fontSize(FONT_BODY)
          .fontColor(Color.White)
          .textAlign(TextAlign.Center)
          .padding({ left: SPACE_16, right: SPACE_16, top: SPACE_8 + 2, bottom: SPACE_8 + 2 })
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('overlayBackground', this.mode))
          .constraintSize({ maxWidth: '86%' })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .alignItems(HorizontalAlign.Center)
    .padding({ bottom: SPACE_28 + SPACE_16 })
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
