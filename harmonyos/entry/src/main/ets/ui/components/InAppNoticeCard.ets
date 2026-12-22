/**
 * 应用内通知卡（A 稿 5.7）：传输结果/剪贴板/Web 请求三场景的前台预演形态——
 * logo+标题+副题+动作钮（查看），4.6s 自动消隐。FIFO 队列单卡呈现：队首计时，
 * 消隐后出队（onExpired）续呈下一条；动作钮点击经 onAction 跳对应页（路由由
 * 装配侧 NoticeItem.route 承载）。顶部悬浮呈现，不阻断底层交互（热区仅卡本体）。
 * 后台态同语义走系统通知（装配侧路由，本组件仅前台呈现）。payload 零 PIN 零内容。
 */
import { NoticeItem } from '../AppModels';
import { NavIntent } from '../viewmodel/NavParams';
import { TokenColorMode, tokenColor,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  FONT_BODY, FONT_CARD_TITLE_WEIGHT, FONT_SUBTITLE,
  NOTICE_DURATION_MS } from '../theme/Token';

@ComponentV2
export struct InAppNoticeCard {
  @Require @Param notices: NoticeItem[];
  @Param mode: TokenColorMode = 'light';
  @Event onExpired: () => void = () => {};
  @Event onAction: (route: NavIntent) => void = () => {};
  @Local current: NoticeItem | null = null;
  private timerId: number = -1;

  aboutToAppear(): void {
    this.pump();
  }

  aboutToDisappear(): void {
    this.clearTimer();
  }

  @Monitor('notices')
  onNoticesChange(): void {
    this.pump();
  }

  private clearTimer(): void {
    if (this.timerId !== -1) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
  }

  /** 单卡泵：空闲即呈现队首并起 4.6s 消隐计时（呈现中不抢占）。 */
  private pump(): void {
    if (this.current !== null || this.notices.length === 0) {
      return;
    }
    this.current = this.notices[0];
    this.timerId = setTimeout(() => {
      this.timerId = -1;
      this.current = null;
      this.onExpired();
    }, NOTICE_DURATION_MS);
  }

  build() {
    Column() {
      if (this.current !== null) {
        Row({ space: SPACE_12 }) {
          Image($r('app.media.startIcon'))
            .width(36)
            .height(36)
            .borderRadius(RADIUS_ICON)

          Column({ space: SPACE_4 }) {
            Text(this.current.title)
              .fontSize(FONT_BODY)
              .fontWeight(FONT_CARD_TITLE_WEIGHT)
              .fontColor(tokenColor('textPrimary', this.mode))
            Text(this.current.body)
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textSecondary', this.mode))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.current.route !== null) {
              Text($r('app.string.notice_action_view'))
                .fontSize(FONT_SUBTITLE)
                .fontWeight(FontWeight.Medium)
                .fontColor(tokenColor('brand', this.mode))
                .onClick(() => {
                  const route: NavIntent | null = this.current !== null ? this.current.route : null;
                  this.clearTimer();
                  this.current = null;
                  if (route !== null) {
                    // 出队由宿主 onAction 承担（与导航意图入槽同点），避免双重出队
                    this.onAction(route);
                  }
                })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding(SPACE_12)
        .borderRadius(RADIUS_CARD)
        .backgroundColor(tokenColor('cardBackground', this.mode))
        .shadow({ radius: 16, color: tokenColor('shadowColor', this.mode), offsetY: 4 })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: SPACE_16, right: SPACE_16, top: SPACE_16 })
    .justifyContent(FlexAlign.Start)
    .hitTestBehavior(HitTestMode.Transparent)
  }
}