/**
 * 拒收气泡（A 稿 5.6）：TrustedOnly 档拒收轻提示——通知卡形态（图标+标题
 * 「已拒绝接收请求」+副题（对端·原因）+「去信任」动作（跳 S08）+关闭钮），
 * 5.2s 自动消隐。顶部悬浮呈现，不阻断底层交互（热区仅气泡本体）。
 * 触发链：authorize REJECT 拒收事件（reject:<fingerprint>）经
 * rejectBubbleEligible 每设备首现一次判定——首现气泡，同指纹二次降级 Toast
 * （判定与装配归宿主侧，本组件承载呈现/计时/动作回调）。
 */
import { TokenColorMode, tokenColor,
  RADIUS_CARD, RADIUS_ICON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  FONT_BODY, FONT_CARD_TITLE_WEIGHT, FONT_SUBTITLE,
  REJECT_BUBBLE_DURATION_MS } from '../theme/Token';

@ComponentV2
export struct RejectBubble {
  @Require @Param peerAlias: string;
  @Param mode: TokenColorMode = 'light';
  @Event onTrust: () => void = () => {};
  @Event onClosed: () => void = () => {};
  private timerId: number = -1;

  aboutToAppear(): void {
    this.armTimer();
  }

  aboutToDisappear(): void {
    this.clearTimer();
  }

  private clearTimer(): void {
    if (this.timerId !== -1) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
  }

  private armTimer(): void {
    this.clearTimer();
    this.timerId = setTimeout(() => {
      this.timerId = -1;
      this.onClosed();
    }, REJECT_BUBBLE_DURATION_MS);
  }

  build() {
    Column() {
      Row({ space: SPACE_12 }) {
        Column() {
          SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
            .fontSize(20)
            .fontColor([tokenColor('danger', this.mode)])
        }
        .width(36)
        .height(36)
        .borderRadius(RADIUS_ICON)
        .backgroundColor(tokenColor('dangerSoft', this.mode))
        .justifyContent(FlexAlign.Center)

        Column({ space: SPACE_4 }) {
          Text($r('app.string.reject_bubble_title'))
            .fontSize(FONT_BODY)
            .fontWeight(FONT_CARD_TITLE_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
          Text($r('app.string.reject_bubble_subtitle', this.peerAlias))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text($r('app.string.reject_bubble_trust'))
            .fontSize(FONT_SUBTITLE)
            .fontWeight(FontWeight.Medium)
            .fontColor(tokenColor('brand', this.mode))
            .onClick(() => {
              this.clearTimer();
              this.onTrust();
            })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Column() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([tokenColor('textTertiary', this.mode)])
        }
        .width(32)
        .height(32)
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          this.clearTimer();
          this.onClosed();
        })
      }
      .width('100%')
      .padding(SPACE_12)
      .borderRadius(RADIUS_CARD)
      .backgroundColor(tokenColor('cardBackground', this.mode))
      .shadow({ radius: 16, color: tokenColor('shadowColor', this.mode), offsetY: 4 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: SPACE_16, right: SPACE_16, top: SPACE_16 })
    .justifyContent(FlexAlign.Start)
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
