/**
 * 状态栏胶囊（A 稿 5.8，I12）：传输中前台可见的实况胶囊——蓝点脉冲+方向图标
 * （发送↑/接收↓）+「发送中/接收中 X%」，点击回链对应传输页（出站→S05/入站→S06，
 * 导航意图经 AppViewModel.navIntent 由 Index 宿主消费）。数据源与 LiveViewTracker
 * 同一事件链（快照活跃投影首会话）；无活跃传输不呈现。挂 Index 宿主层顶部。
 */
import { common } from '@kit.AbilityKit';
import { AppViewModel } from '../AppModels';
import { TransferView } from '../../runtime/Snapshot';
import { TokenColorMode, tokenColor, RADIUS_BUTTON, SPACE_8, SPACE_12,
  FONT_SUBTITLE, MATERIAL_CAPSULE } from '../theme/Token';
import { localeStringFormat } from '../theme/LocaleText';

@ComponentV2
export struct SbCapsule {
  @Require @Param model: AppViewModel;
  @Local pulseOpacity: number = 1;

  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }

  aboutToAppear(): void {
    this.getUIContext().animateTo({
      duration: 900,
      iterations: -1,
      playMode: PlayMode.Alternate,
      curve: Curve.EaseInOut
    }, (): void => {
      this.pulseOpacity = 0.25;
    });
  }

  /** 活跃投影首会话（与 LiveViewTracker 跟踪口径同源）。 */
  private activeView(): TransferView | null {
    const snapshot = this.model.snapshot;
    if (snapshot === null || snapshot.activeTransfers.length === 0) {
      return null;
    }
    return snapshot.activeTransfers[0];
  }

  private label(view: TransferView): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const res: Resource = view.direction === 'incoming' ?
      $r('app.string.liveview_receiving_progress') : $r('app.string.liveview_sending_progress');
    return localeStringFormat(context, res, Math.round(view.sessionProgress));
  }

  build() {
    Column() {
      if (this.activeView() !== null) {
        Row({ space: SPACE_8 }) {
          Circle()
            .width(8)
            .height(8)
            .fill(tokenColor('brand', this.mode))
            .opacity(this.pulseOpacity)
          SymbolGlyph(this.activeView()!.direction === 'incoming' ?
            $r('sys.symbol.arrow_down_circle') : $r('sys.symbol.arrow_up_circle'))
            .fontSize(16)
            .fontColor([tokenColor('brand', this.mode)])
          Text(this.label(this.activeView()!))
            .fontSize(FONT_SUBTITLE + 1)
            .fontWeight(FontWeight.Medium)
            .fontColor(tokenColor('textPrimary', this.mode))
        }
        .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_8, bottom: SPACE_8 })
        .borderRadius(RADIUS_BUTTON)
        .backgroundColor(tokenColor('cardBackground', this.mode))
        .backgroundBlurStyle(MATERIAL_CAPSULE)
        .shadow({ radius: 12, color: tokenColor('shadowColor', this.mode), offsetY: 2 })
        .onClick(() => {
          const view: TransferView | null = this.activeView();
          if (view === null) {
            return;
          }
          this.model.requestNavigation({
            route: view.direction === 'incoming' ? 'receive' : 'session',
            sessionId: view.sessionId
          });
        })
      }
    }
    .width('100%')
    .padding({ top: SPACE_8 })
    .alignItems(HorizontalAlign.Center)
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
