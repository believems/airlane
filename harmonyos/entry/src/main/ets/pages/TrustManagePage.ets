/**
 * S09 信任与 PIN 管理：nav-head→受信任设备组（计数+manage-row：34vp 图标+别名+
 * 指纹前 8 位等宽·在线态副行+信任 Toggle，关=危险确认同 S08 语义「PIN 记忆
 * 保留」）→已记住 PIN 设备组（计数+行+清除钮=缓存+asset 双删）→说明 note。
 * 两组各自空态引导；行点击进 S08。管理面只显示「已记住」状态与别名，不显示
 * PIN 值（安全口径）；对端改 PIN 后发送遇 401 自动作废记忆并重新弹窗。
 */
import { common } from '@kit.AbilityKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { SettingsViewModel, trustedPeerViews } from '../ui/viewmodel/SettingsViewModel';
import { DeviceDetailNavParam } from '../ui/viewmodel/NavParams';
import { AppSnapshot, PeerView, resolvedAlias } from '../runtime/Snapshot';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { localeString } from '../ui/theme/LocaleText';
import { TokenColorMode, tokenColor, deviceTypeTint,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28, ROW_PADDING_V, ROW_PADDING_H,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, FONT_MONOSPACE } from '../ui/theme/Token';

@ComponentV2
export struct TrustManagePage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  @Local vm: SettingsViewModel = new SettingsViewModel();

  aboutToAppear(): void {
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
  }

  private peers(): PeerView[] {
    const snapshot = this.model.snapshot;
    return snapshot !== null ? snapshot.peers : [];
  }

  private trusted(): PeerView[] {
    return trustedPeerViews(this.peers());
  }

  private pinned(): string[] {
    // 快照读取为刷新锚：记忆存于 asset 缓存非快照字段，config_changed 事件驱动
    // 快照替换，渲染侧经快照依赖触发本查询重读。
    const anchor: AppSnapshot | null = this.model.snapshot;
    if (anchor === null && this.dispatch === null) {
      return [];
    }
    return this.dispatch !== null ? this.dispatch.listPinnedFingerprints() : [];
  }

  /** 记忆指纹→设备视图（未在发现表回落指纹前缀别名+离线——记忆按指纹独立存续）。 */
  private peerOf(fingerprint: string): PeerView {
    for (const peer of this.peers()) {
      if (peer.fingerprint === fingerprint) {
        return peer;
      }
    }
    const fallback: PeerView = {
      fingerprint: fingerprint,
      alias: fingerprint.substring(0, 8),
      noteAlias: null,
      deviceModel: '',
      deviceType: 'mobile',
      address: '',
      port: 0,
      online: false,
      trusted: false,
      favorite: false,
      lastSeenMs: 0,
      manual: false
    };
    return fallback;
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
  }

  private openDetail(fingerprint: string): void {
    if (this.navStack !== null) {
      const param: DeviceDetailNavParam = { fingerprint: fingerprint };
      this.navStack.pushPath({ name: 'DeviceDetailPage', param: param });
    }
  }

  private typeIcon(deviceType: string): Resource {
    if (deviceType === 'desktop') {
      return $r('sys.symbol.desktop');
    }
    if (deviceType === 'tablet') {
      return $r('sys.symbol.rectangle');
    }
    return $r('sys.symbol.phone');
  }

  @Builder
  groupHead(title: Resource, countFn: () => number) {
    Text(`${this.stringOf(title)} (${countFn()})`)
      .fontSize(FONT_CARD_TITLE)
      .fontWeight(FONT_CARD_TITLE_WEIGHT)
      .fontColor(tokenColor('textPrimary', this.mode))
      .width('100%')
      .margin({ top: SPACE_12, bottom: SPACE_8 })
  }

  @Builder
  emptyHint(text: Resource) {
    Text(text)
      .fontSize(FONT_SUBTITLE)
      .fontColor(tokenColor('textSecondary', this.mode))
      .width('100%')
      .padding(SPACE_16)
      .borderRadius(RADIUS_CARD)
      .backgroundColor(tokenColor('cardBackground', this.mode))
  }

  @Builder
  manageRow(peer: PeerView, trustedGroup: boolean) {
    Row({ space: SPACE_8 }) {
      Column() {
        SymbolGlyph(this.typeIcon(peer.deviceType))
          .fontSize(18)
          .fontColor([deviceTypeTint(peer.deviceType, this.mode).fg])
      }
      .width(34)
      .height(34)
      .borderRadius(RADIUS_ICON)
      .backgroundColor(deviceTypeTint(peer.deviceType, this.mode).soft)
      .justifyContent(FlexAlign.Center)

      Column({ space: 2 }) {
        Text(resolvedAlias(peer))
          .fontSize(FONT_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(tokenColor('textPrimary', this.mode))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: SPACE_4 }) {
          Text(peer.fingerprint.substring(0, 8))
            .fontSize(FONT_SUBTITLE - 0.5)
            .fontColor(tokenColor('textSecondary', this.mode))
            .fontFamily(FONT_MONOSPACE)
          Text('·')
            .fontSize(FONT_SUBTITLE - 0.5)
            .fontColor(tokenColor('textSecondary', this.mode))
          Text(peer.online ? $r('app.string.device_online') : $r('app.string.device_offline'))
            .fontSize(FONT_SUBTITLE - 0.5)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (trustedGroup) {
        // 受控 Toggle：点击经外层承接（关=危险确认），取消确认时视觉态不脱钩。
        Column() {
          Toggle({ type: ToggleType.Switch, isOn: peer.trusted })
            .selectedColor(tokenColor('brand', this.mode))
            .hitTestBehavior(HitTestMode.None)
        }
        .onClick(() => {
          if (peer.trusted) {
            this.vm.requestUntrust(peer.fingerprint);
          } else {
            if (this.dispatch !== null) {
              this.dispatch.setTrusted(peer.fingerprint, true);
            }
          }
        })
      } else {
        Button($r('app.string.trust_pin_clear'))
          .height(32)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('dangerSoft', this.mode))
          .fontColor(tokenColor('danger', this.mode))
          .fontSize(FONT_SUBTITLE)
          .onClick(() => {
            this.vm.clearPeerPin(this.dispatch, peer.fingerprint);
            this.toast($r('app.string.trust_pin_cleared'));
          })
      }
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
    .onClick(() => {
      this.openDetail(peer.fingerprint);
    })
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
          Text($r('app.string.trust_title'))
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
            .layoutWeight(1)
        }
        .width('100%')

        Scroll() {
          Column({ space: SPACE_8 }) {
            this.groupHead($r('app.string.trust_group_trusted'), (): number => this.trusted().length)
            if (this.trusted().length === 0) {
              this.emptyHint($r('app.string.trust_empty'))
            } else {
              ForEach(this.trusted(), (peer: PeerView) => {
                this.manageRow(peer, true)
              }, (peer: PeerView) => `${peer.fingerprint}:${peer.trusted}:${peer.online}:${peer.noteAlias ?? ''}`)
            }

            this.groupHead($r('app.string.trust_group_pinned'), (): number => this.pinned().length)
            if (this.pinned().length === 0) {
              this.emptyHint($r('app.string.trust_pinned_empty'))
            } else {
              ForEach(this.pinned(), (fingerprint: string) => {
                this.manageRow(this.peerOf(fingerprint), false)
              }, (fingerprint: string) => fingerprint)
            }

            Text($r('app.string.trust_note'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textSecondary', this.mode))
              .width('100%')
              .margin({ top: SPACE_8, bottom: SPACE_28 })
          }
          .width('100%')
          .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_12 })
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

      if (this.vm.pendingUntrust !== '') {
        ConfirmDialog({
          title: $r('app.string.confirm_untrust_title'),
          message: $r('app.string.confirm_untrust_message'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.vm.confirmUntrust(this.dispatch);
          },
          onCancel: (): void => {
            this.vm.cancelUntrust();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}