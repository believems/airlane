/**
 * S01 设备首页（tab=home）：强调型标题头（大标题+副题+手动添加钮+刷新钮）
 * →本机身份卡（渐变头像+别名+机型+改名 chip）→快捷操作行 4 钮（多选群发/
 * 服务卡片 guide 半模态/系统分享最近接收文件 P5/Web 分享 push S11；单目标
 * 发送经设备行点击承载）→在线设备节（计数+设备卡列表：收藏置顶/离线 62%
 * 透明沉底，online 判定=快照投影 PEER_ONLINE_TIMEOUT_MS 单源）→空态卡
 * （重新扫描/手动添加双 chip，peers 全空时呈现）→引擎错误行（容错呈现）→
 * 页脚门卫摘要。手动添加入口头部钮任意 peer 状态可达（空态卡双 chip 为
 * 空态引导形态）。
 * 多选模式底部浮出 selbar（已选 N 台+取消+发送）；真下拉刷新=主动重扫
 * （dispatch.rescan announce burst＋已存离线对端单播补探测＋发现事件链，
 * 转圈有界重入忽略，下拉/空态重扫/头部刷新三入口同源）。
 * 离线行点击=单点可达性重探（引擎 probePeer seam：成功复通呈现/失败错误
 * Toast）；手动添加半模态：IP+端口+完整指纹三字段（D7）格式校验→单播
 * register 探测。设备行左滑删除（在线/离线均可，多选态禁用）→忘记危险确认
 * →引擎彻底忘记（备注/信任/PIN 三清）→PEERS_CHANGED 刷新行消失。
 * 快照/动作面经宿主注入（AppViewModel+AppDispatch）；Toast 宿主挂装配层。
 */
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileUri } from '@kit.CoreFileKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { HomeViewModel, sortedPeerViews, manualPeerInputError } from '../ui/viewmodel/HomeViewModel';
import { ComposeNavParam, DeviceDetailNavParam } from '../ui/viewmodel/NavParams';
import { PeerView } from '../runtime/Snapshot';
import { ManualPeerOutcome } from '../runtime/EngineRuntime';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { ShareOutGateway } from '../netstack/ShareOutGateway';
import { AccessGate } from '../core/security/AccessPolicy';
import { DeviceCard } from '../ui/components/DeviceCard';
import { RenameSheet } from '../ui/components/RenameSheet';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { SheetHandle } from '../ui/components/SheetHandle';
import { TokenColorMode, tokenColor, brandGradientColors,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28,
  FONT_TITLE_LARGE, FONT_TITLE_LARGE_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, FONT_MONOSPACE, MATERIAL_SHEET, SCRIM_COLOR } from '../ui/theme/Token';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';

@ComponentV2
export struct HomePage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  /** md/lg 分栏左主栏态：设备行选中高亮联动右栏详情（S01/S08 联动消费面）。 */
  @Param splitMode: boolean = false;
  /** 悬浮胶囊底避让量（Index 按断点/紧凑态换算注入；lg=0）。 */
  @Param floatBarInset: number = 0;
  @Local vm: HomeViewModel = new HomeViewModel();
  /** 分栏态当前右栏详情设备指纹（info 点击登记，选中行高亮源）。 */
  @Local activeDetailFp: string = '';
  @Local manualAddress: string = '';
  @Local manualPort: string = '53317';
  @Local manualFingerprint: string = '';
  @Local manualTried: boolean = false;
  /** 服务卡片 guide 半模态挂起（应用不代系统添加卡片——桌面长按图标添加说明）。 */
  @Local cardGuideVisible: boolean = false;
  /** 左滑删除确认挂起指纹（''=无；覆盖层分页槽 OR 合成源）。 */
  @Local forgetConfirmFp: string = '';

  aboutToAppear(): void {
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
    this.syncOverlaySlot();
  }

  aboutToDisappear(): void {
    // 页销毁清自身分页槽（OR 语义：只清自身贡献不动他页）
    this.model.homeOverlayActive = false;
  }

  /**
   * 页级覆盖层活跃复合值入 model 分页槽（OR 旗标）：多选 selbar/手动
   * 添加/改名/guide/忘记确认任一在屏即 true——悬浮胶囊据此隐藏（覆盖层 z 序
   * 低于胶囊，不隐藏会浮于 scrim 之上）；分页槽语义两覆盖层并存先关不误清。
   */
  @Monitor('vm.multiSelect', 'vm.manualVisible', 'vm.renameVisible', 'cardGuideVisible', 'forgetConfirmFp')
  onOverlayStateChange(): void {
    this.syncOverlaySlot();
  }

  private syncOverlaySlot(): void {
    this.model.homeOverlayActive = this.vm.multiSelect || this.vm.manualVisible ||
      this.vm.renameVisible || this.cardGuideVisible || this.forgetConfirmFp !== '';
  }

  /**
   * 分栏选中高亮现势：快照设备行消失（忘记/对端撤 announce）即清
   * activeDetailFp——防同指纹再发现时选中高亮复现。
   */
  @Monitor('model.snapshot')
  onSnapshotPeerSetChange(): void {
    if (this.activeDetailFp === '') {
      return;
    }
    const snapshot = this.model.snapshot;
    if (snapshot === null) {
      this.activeDetailFp = '';
      return;
    }
    for (const peer of snapshot.peers) {
      if (peer.fingerprint === this.activeDetailFp) {
        return;
      }
    }
    this.activeDetailFp = '';
  }

  private peers(): PeerView[] {
    const snapshot = this.model.snapshot;
    return snapshot !== null ? sortedPeerViews(snapshot.peers) : [];
  }

  private onlineCount(): number {
    let count: number = 0;
    for (const peer of this.peers()) {
      if (peer.online) {
        count += 1;
      }
    }
    return count;
  }

  private runtimeError(): string {
    const snapshot = this.model.snapshot;
    return snapshot !== null ? snapshot.runtimeError : '';
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
  }

  private selfAlias(): string {
    const snapshot = this.model.snapshot;
    if (snapshot !== null && snapshot.settings.alias !== '') {
      return snapshot.settings.alias;
    }
    return this.stringOf($r('app.string.rename_self_fallback'));
  }

  private gateNameRes(gate: AccessGate): Resource {
    if (gate === AccessGate.FULL_ACCESS) {
      return $r('app.string.gate_full_access');
    }
    if (gate === AccessGate.TRUSTED_ONLY) {
      return $r('app.string.gate_trusted_only');
    }
    if (gate === AccessGate.OFF) {
      return $r('app.string.gate_off');
    }
    return $r('app.string.gate_ask');
  }

  /** 页脚门卫摘要：门卫档名+接收 PIN 开关态（null 提交恒过 ⟺ 未开启）。 */
  private gateSummary(): string {
    const snapshot = this.model.snapshot;
    const gate: AccessGate = snapshot !== null ? snapshot.settings.gate : AccessGate.ASK;
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const gateText: string = localeStringFormat(context, $r('app.string.home_footer_gate'),
      this.stringOf(this.gateNameRes(gate)));
    const pinOn: boolean = this.dispatch !== null ? !this.dispatch.pinGate(null) : false;
    const pinText: string = this.stringOf(pinOn ? $r('app.string.home_footer_pin_on') :
      $r('app.string.home_footer_pin_off'));
    return `${gateText} · ${pinText}`;
  }

  private pushCompose(targets: string[]): void {
    const param: ComposeNavParam = { targets: targets };
    if (this.navStack !== null) {
      this.navStack.pushPath({ name: 'ComposePage', param: param });
    }
  }

  /**
   * 系统分享最近接收文件（P5）：快照 history 最新收向 completed 且 sourcePath
   * 在位的记录→ShareOutGateway 隐式 Want 分享（沙箱路径转 fileUri，授权目录
   * URI 直传）；无记录 Toast 引导。分享面板实际呈现真机实证校准。
   */
  private shareRecentReceived(): void {
    const snapshot = this.model.snapshot;
    const history: HistoryEntryRecord[] = snapshot !== null ? snapshot.history : [];
    let latest: HistoryEntryRecord | null = null;
    for (const record of history) {
      if (record.direction !== 'incoming' || record.terminalState !== 'completed' ||
        (record.sourcePath ?? '') === '') {
        continue;
      }
      if (latest === null || record.finishedAtMs > latest.finishedAtMs) {
        latest = record;
      }
    }
    if (latest === null) {
      this.toast($r('app.string.home_share_empty'));
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const path: string = latest.sourcePath ?? '';
    const uri: string = path.startsWith('file://') ? path : fileUri.getUriFromPath(path);
    const fileType: string = latest.fileType ?? '';
    const gateway: ShareOutGateway = new ShareOutGateway(context, (): void => {});
    gateway.shareFiles([uri], fileType !== '' ? fileType : 'application/octet-stream')
      .catch((err: Error): void => {
        this.model.enqueueToast(localeStringFormat(context, $r('app.string.home_share_failed'), err.message));
      });
  }

  /**
   * 离线设备行实动作：对该 peer 单点可达性重探（既有单播探测 seam，VM 单飞
   * 重入忽略）——成功复通（快照事件链呈现在线+Toast）；失败明确错误 Toast
   * （不入库语义在引擎侧，与手动添加分档：备注保留）。
   */
  private probeOffline(peer: PeerView): void {
    this.vm.probePeer(this.dispatch, peer.address, peer.port, peer.fingerprint)
      .then((outcome: ManualPeerOutcome | null): void => {
        if (outcome === null) {
          return;
        }
        if (outcome.ok) {
          this.toast($r('app.string.home_probe_ok'));
        } else {
          this.model.enqueueToast(`${this.stringOf($r('app.string.home_probe_failed'))} · ${outcome.errorText}`);
        }
      });
  }

  /** 设备行点击：多选=勾选（离线不可选→重探）；常态=在线进 S04 单目标/离线重探。 */
  private onPeerTap(peer: PeerView): void {
    if (this.vm.multiSelect) {
      if (peer.online) {
        this.vm.toggleSelected(peer.fingerprint);
      } else {
        this.probeOffline(peer);
      }
      return;
    }
    if (peer.online) {
      this.pushCompose([peer.fingerprint]);
    } else {
      this.probeOffline(peer);
    }
  }

  private onPeerInfo(peer: PeerView): void {
    const param: DeviceDetailNavParam = { fingerprint: peer.fingerprint };
    this.activeDetailFp = peer.fingerprint;
    if (this.navStack !== null) {
      this.navStack.pushPath({ name: 'DeviceDetailPage', param: param });
    }
  }

  private manualErrorRes(): Resource | null {
    if (!this.manualTried) {
      return null;
    }
    const key: string = manualPeerInputError(this.manualAddress, this.manualPort, this.manualFingerprint);
    if (key === 'manual_err_address') {
      return $r('app.string.manual_err_address');
    }
    if (key === 'manual_err_port') {
      return $r('app.string.manual_err_port');
    }
    if (key === 'manual_err_fingerprint') {
      return $r('app.string.manual_err_fingerprint');
    }
    return null;
  }

  private submitManual(): void {
    this.manualTried = true;
    if (manualPeerInputError(this.manualAddress, this.manualPort, this.manualFingerprint) !== '') {
      return;
    }
    this.vm.submitManual(this.dispatch, this.manualAddress, this.manualPort, this.manualFingerprint)
      .then((outcome: ManualPeerOutcome | null): void => {
        if (outcome === null) {
          return;
        }
        if (outcome.ok) {
          this.toast($r('app.string.home_manual_ok'));
          this.manualAddress = '';
          this.manualFingerprint = '';
          this.manualTried = false;
        } else {
          this.model.enqueueToast(`${this.stringOf($r('app.string.home_manual_failed'))} · ${outcome.errorText}`);
        }
      });
  }

  @Builder
  quickButton(icon: Resource, label: Resource, action: () => void) {
    Column({ space: SPACE_4 }) {
      SymbolGlyph(icon)
        .fontSize(20)
        .fontColor([tokenColor('brand', this.mode)])
      Text(label)
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textPrimary', this.mode))
    }
    .layoutWeight(1)
    .padding({ top: SPACE_12, bottom: SPACE_12 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
    .onClick(() => {
      action();
    })
  }

  @Builder
  emptyCard() {
    Column({ space: SPACE_8 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(40)
        .fontColor([tokenColor('textTertiary', this.mode)])
      Text($r('app.string.home_empty_title'))
        .fontSize(FONT_CARD_TITLE)
        .fontWeight(FontWeight.Medium)
        .fontColor(tokenColor('textPrimary', this.mode))
      Text($r('app.string.home_empty_hint_lan'))
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textSecondary', this.mode))
      Text($r('app.string.home_empty_hint_app'))
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textSecondary', this.mode))
      Row({ space: SPACE_12 }) {
        Row({ space: SPACE_4 }) {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(14)
            .fontColor([tokenColor('brand', this.mode)])
          Text($r('app.string.home_empty_rescan'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('brand', this.mode))
        }
        .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_8, bottom: SPACE_8 })
        .borderRadius(RADIUS_BUTTON)
        .backgroundColor(tokenColor('selected', this.mode))
        .onClick(() => {
          this.vm.refresh(this.model, this.dispatch);
        })

        Row({ space: SPACE_4 }) {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(14)
            .fontColor([tokenColor('brand', this.mode)])
          Text($r('app.string.home_empty_manual'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('brand', this.mode))
        }
        .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_8, bottom: SPACE_8 })
        .borderRadius(RADIUS_BUTTON)
        .backgroundColor(tokenColor('selected', this.mode))
        .onClick(() => {
          this.vm.openManual();
        })
      }
      .margin({ top: SPACE_4 })
    }
    .width('100%')
    .padding({ top: SPACE_28, bottom: SPACE_28, left: SPACE_16, right: SPACE_16 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
  }

  @Builder
  manualSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(SCRIM_COLOR)
        .onClick(() => {
          this.vm.closeManual();
        })

      Column({ space: SPACE_12 }) {
        SheetHandle({ mode: this.mode })

        Column({ space: SPACE_4 }) {
          Text($r('app.string.home_manual_title'))
            .fontSize(18)
            .fontWeight(700)
            .fontColor(tokenColor('textPrimary', this.mode))
          Text($r('app.string.home_manual_hint'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        TextInput({ text: this.manualAddress, placeholder: $r('app.string.home_manual_address') })
          .height(48)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('pageBackground', this.mode))
          .fontColor(tokenColor('textPrimary', this.mode))
          .onChange((value: string) => {
            this.manualAddress = value;
          })
        TextInput({ text: this.manualPort, placeholder: $r('app.string.home_manual_port') })
          .height(48)
          .type(InputType.Number)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('pageBackground', this.mode))
          .fontColor(tokenColor('textPrimary', this.mode))
          .onChange((value: string) => {
            this.manualPort = value;
          })
        TextInput({ text: this.manualFingerprint, placeholder: $r('app.string.home_manual_fingerprint') })
          .height(48)
          .maxLength(64)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('pageBackground', this.mode))
          .fontColor(tokenColor('textPrimary', this.mode))
          .fontFamily(FONT_MONOSPACE)
          .fontSize(FONT_SUBTITLE)
          .onChange((value: string) => {
            this.manualFingerprint = value;
          })

        if (this.manualErrorRes() !== null) {
          Text(this.manualErrorRes() as Resource)
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('danger', this.mode))
        }

        Row({ space: SPACE_12 }) {
          Button($r('app.string.confirm_cancel'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('groupBackground', this.mode))
            .fontColor(tokenColor('textPrimary', this.mode))
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.vm.closeManual();
            })
          Button($r('app.string.home_manual_add'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('brand', this.mode))
            .fontColor(Color.White)
            .fontSize(FONT_BODY)
            .enabled(!this.vm.manualBusy && this.dispatch !== null)
            .onClick(() => {
              this.submitManual();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: SPACE_16, right: SPACE_16, top: SPACE_8, bottom: SPACE_16 + SPACE_8 })
      .borderRadius({ topLeft: 32, topRight: 32 })
      .backgroundColor(tokenColor('cardBackground', this.mode))
      .backgroundBlurStyle(MATERIAL_SHEET)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    // 多字段半模态键盘避让：底避让抬升整 sheet 至键盘上方（三字段+双钮
    // 全可见可点；单字段半模态由系统 DEFAULT 避让保焦点字段即可）
    .padding({ bottom: this.model.keyboardHeightVp })
  }

  /** 服务卡片 guide 半模态（桌面长按图标添加说明——应用不代系统添加卡片如实）。 */
  @Builder
  cardGuideSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(SCRIM_COLOR)
        .onClick(() => {
          this.cardGuideVisible = false;
        })

      Column({ space: SPACE_12 }) {
        SheetHandle({ mode: this.mode })

        Column({ space: SPACE_4 }) {
          Text($r('app.string.home_card_guide_title'))
            .fontSize(18)
            .fontWeight(700)
            .fontColor(tokenColor('textPrimary', this.mode))
          Text($r('app.string.home_card_guide_body'))
            .fontSize(FONT_BODY)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Button($r('app.string.confirm_ok'))
          .width('100%')
          .height(44)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('brand', this.mode))
          .fontColor(Color.White)
          .fontSize(FONT_BODY)
          .onClick(() => {
            this.cardGuideVisible = false;
          })
      }
      .width('100%')
      .padding({ left: SPACE_16, right: SPACE_16, top: SPACE_8, bottom: SPACE_16 + SPACE_8 })
      .borderRadius({ topLeft: 32, topRight: 32 })
      .backgroundColor(tokenColor('cardBackground', this.mode))
      .backgroundBlurStyle(MATERIAL_SHEET)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  selbar() {
    Row({ space: SPACE_12 }) {
      Text($r('app.string.home_selbar_count', this.vm.selected.length))
        .fontSize(FONT_BODY)
        .fontColor(Color.White)
        .layoutWeight(1)
      Button($r('app.string.confirm_cancel'))
        .height(36)
        .borderRadius(RADIUS_BUTTON)
        .backgroundColor(tokenColor('overlayButton', this.mode))
        .fontColor(Color.White)
        .fontSize(FONT_SUBTITLE + 1)
        .onClick(() => {
          this.vm.exitMultiSelect();
        })
      Button($r('app.string.home_selbar_send'))
        .height(36)
        .borderRadius(RADIUS_BUTTON)
        .backgroundColor(tokenColor('brand', this.mode))
        .fontColor(Color.White)
        .fontSize(FONT_SUBTITLE + 1)
        .enabled(this.vm.selected.length > 0)
        .onClick(() => {
          const targets: string[] = this.vm.selected.slice();
          this.vm.exitMultiSelect();
          this.pushCompose(targets);
        })
    }
    .width('100%')
    .padding({ left: SPACE_16, right: SPACE_16, top: SPACE_8, bottom: SPACE_8 })
    .borderRadius(RADIUS_BUTTON)
    .backgroundColor(tokenColor('overlayBackground', this.mode))
  }

  /** 左滑删除钮（danger 底白字）：点击弹忘记确认对话框（遮罩点击=取消）。 */
  @Builder
  swipeDeleteButton(peer: PeerView) {
    Row() {
      Text($r('app.string.home_swipe_delete'))
        .fontSize(FONT_BODY)
        .fontColor(Color.White)
    }
    .width(80)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('danger', this.mode))
    .onClick(() => {
      this.forgetConfirmFp = peer.fingerprint;
    })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Refresh({ refreshing: this.vm.refreshing }) {
        Scroll() {
          Column({ space: SPACE_12 }) {
            Row() {
              Column({ space: SPACE_4 }) {
                Text($r('app.string.tab_home'))
                  .fontSize(FONT_TITLE_LARGE)
                  .fontWeight(FONT_TITLE_LARGE_WEIGHT)
                  .fontColor(tokenColor('textPrimary', this.mode))
                Text($r('app.string.home_subtitle'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Row({ space: SPACE_8 }) {
                Column() {
                  SymbolGlyph($r('sys.symbol.plus'))
                    .fontSize(20)
                    .fontColor([tokenColor('textSecondary', this.mode)])
                }
                .width(40)
                .height(40)
                .justifyContent(FlexAlign.Center)
                .accessibilityText($r('app.string.home_empty_manual'))
                .onClick(() => {
                  this.vm.openManual();
                })

                Column() {
                  SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                    .fontSize(20)
                    .fontColor([tokenColor('textSecondary', this.mode)])
                }
                .width(40)
                .height(40)
                .justifyContent(FlexAlign.Center)
                .onClick(() => {
                  this.vm.refresh(this.model, this.dispatch);
                })
              }
            }
            .width('100%')

            Row({ space: SPACE_8 }) {
              Column() {
                SymbolGlyph($r('sys.symbol.phone'))
                  .fontSize(22)
                  .fontColor([Color.White])
              }
              .width(44)
              .height(44)
              .borderRadius(RADIUS_ICON)
              .linearGradient({
                angle: 135,
                colors: [[brandGradientColors(this.mode)[0], 0.0], [brandGradientColors(this.mode)[1], 1.0]]
              })
              .justifyContent(FlexAlign.Center)

              Column({ space: SPACE_4 }) {
                Text(this.selfAlias())
                  .fontSize(FONT_CARD_TITLE)
                  .fontWeight(FONT_CARD_TITLE_WEIGHT)
                  .fontColor(tokenColor('textPrimary', this.mode))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(deviceInfo.productModel)
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Row({ space: SPACE_4 }) {
                SymbolGlyph($r('sys.symbol.square_and_pencil'))
                  .fontSize(12)
                  .fontColor([tokenColor('brand', this.mode)])
                Text($r('app.string.home_rename_chip'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('brand', this.mode))
              }
              .padding({ left: SPACE_8 + 2, right: SPACE_8 + 2, top: SPACE_4 + 2, bottom: SPACE_4 + 2 })
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('selected', this.mode))
              .onClick(() => {
                this.vm.renameVisible = true;
              })
            }
            .width('100%')
            .padding({ top: SPACE_12, bottom: SPACE_12, left: SPACE_16, right: SPACE_16 })
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))

            Row({ space: SPACE_8 }) {
              this.quickButton($r('sys.symbol.checkmark_square'), $r('app.string.home_quick_multiselect'),
                (): void => {
                  this.vm.enterMultiSelect();
                })
              this.quickButton($r('sys.symbol.rectangle_stack'), $r('app.string.home_quick_card'),
                (): void => {
                  this.cardGuideVisible = true;
                })
              this.quickButton($r('sys.symbol.share'), $r('app.string.home_quick_share'),
                (): void => {
                  this.shareRecentReceived();
                })
              this.quickButton($r('sys.symbol.link'), $r('app.string.home_quick_web'),
                (): void => {
                  if (this.navStack !== null) {
                    this.navStack.pushPath({ name: 'WebSharePage' });
                  }
                })
            }
            .width('100%')

            Row() {
              Text($r('app.string.home_sec_online', this.onlineCount()))
                .fontSize(FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor(tokenColor('textPrimary', this.mode))
            }
            .width('100%')
            .margin({ top: SPACE_4 })

            if (this.peers().length === 0) {
              this.emptyCard()
            } else {
              List({ space: SPACE_8 }) {
                ForEach(this.peers(), (peer: PeerView) => {
                  ListItem() {
                    Row({ space: SPACE_8 }) {
                      if (this.vm.multiSelect) {
                        Checkbox()
                          .select(this.vm.isSelected(peer.fingerprint))
                          .selectedColor(tokenColor('brand', this.mode))
                          .width(20)
                          .height(20)
                          .enabled(peer.online)
                          .onChange((checked: boolean) => {
                            if (peer.online && checked !== this.vm.isSelected(peer.fingerprint)) {
                              this.vm.toggleSelected(peer.fingerprint);
                            }
                          })
                      }
                      Column() {
                        DeviceCard({
                          peer: peer,
                          mode: this.mode,
                          onTap: (): void => {
                            this.onPeerTap(peer);
                          },
                          onInfo: (): void => {
                            this.onPeerInfo(peer);
                          }
                        })
                      }
                      .layoutWeight(1)
                      .opacity(peer.online ? 1 : 0.62)
                      .borderRadius(RADIUS_CARD)
                      .backgroundColor(this.splitMode && this.activeDetailFp === peer.fingerprint ?
                        tokenColor('selected', this.mode) : Color.Transparent)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)
                  }
                  // 多选态空选项禁用左滑（防误删）；常态左滑露出删除钮
                  .swipeAction(this.vm.multiSelect ? {} : {
                    end: {
                      builder: (): void => {
                        this.swipeDeleteButton(peer);
                      }
                    }
                  })
                }, (peer: PeerView) => `${peer.fingerprint}:${peer.online}:${peer.trusted}:${peer.favorite}:${peer.noteAlias ?? ''}`)
              }
              .width('100%')
              .scrollBar(BarState.Off)
            }

            if (this.runtimeError() !== '') {
              Row({ space: SPACE_8 }) {
                SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                  .fontSize(16)
                  .fontColor([tokenColor('warning', this.mode)])
                Column({ space: 2 }) {
                  Text($r('app.string.home_engine_error'))
                    .fontSize(FONT_SUBTITLE)
                    .fontColor(tokenColor('warning', this.mode))
                  Text(this.runtimeError())
                    .fontSize(FONT_SUBTITLE - 1)
                    .fontColor(tokenColor('textSecondary', this.mode))
                    .fontFamily(FONT_MONOSPACE)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .padding(SPACE_12)
              .borderRadius(RADIUS_CARD)
              .backgroundColor(tokenColor('warningSoft', this.mode))
            }

            Text(this.gateSummary())
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textTertiary', this.mode))
              .width('100%')
              .textAlign(TextAlign.Center)
              .margin({ top: SPACE_8, bottom: SPACE_28 + this.floatBarInset })
          }
          .width('100%')
          .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SCREEN_MARGIN_TOP })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Auto)
        .align(Alignment.TopStart)
      }
      .onRefreshing(() => {
        this.vm.refresh(this.model, this.dispatch);
      })

      if (this.vm.multiSelect) {
        Column() {
          this.selbar()
        }
        .width('100%')
        .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, bottom: SPACE_12 })
      }

      if (this.vm.renameVisible) {
        RenameSheet({
          scenario: 'self',
          currentName: this.selfAlias(),
          mode: this.mode,
          onSave: (newName: string): void => {
            this.vm.renameSelf(this.model, this.dispatch, newName);
            this.toast($r('app.string.home_rename_saved'));
          },
          onCancel: (): void => {
            this.vm.renameVisible = false;
          }
        })
      }

      if (this.vm.manualVisible) {
        this.manualSheet()
      }

      if (this.cardGuideVisible) {
        this.cardGuideSheet()
      }

      if (this.forgetConfirmFp !== '') {
        ConfirmDialog({
          title: $r('app.string.confirm_forget_title'),
          message: $r('app.string.confirm_forget_message'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            const fingerprint: string = this.forgetConfirmFp;
            this.forgetConfirmFp = '';
            this.vm.forgetPeer(this.dispatch, fingerprint);
            this.toast($r('app.string.forget_done_toast'));
          },
          onCancel: (): void => {
            this.forgetConfirmFp = '';
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(tokenColor('pageBackground', this.mode))
  }
}
