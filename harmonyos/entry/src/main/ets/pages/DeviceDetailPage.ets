/**
 * S08 设备详情：nav-head→detail-hero（64vp 大图标+别名+在线态·机型，离线图标
 * 沉底）→「发送文件」主按钮（离线禁用→S04 单目标）→「忘记设备」危险钮（危险
 * 确认→引擎三清＋pop 回 S01，分栏右栏态 peer()=null 安全回落）→属性组（备注名行→RenameSheet
 * 对端场景留空清除/收藏 Toggle 即切/信任 Toggle 关=危险确认「PIN 记忆保留」/
 * 对端 PIN 两态行 D8：已记住=绿锁+「已记住 PIN·不显示 PIN 值」+清除钮/未知=灰锁）
 * →连接信息组（kv 等宽：地址 ip:port/协议 HTTPS·LocalSend v2/设备类型/指纹完整
 * 64 位十六进制等宽可换行+复制钮 D7→剪贴板+Toast；Web 分享开时增 Web 地址行——
 * 口令开携 /t/<token>+复制钮，B 稿 §8.2 ⑥ 辅屏）→说明 note（信任与 PIN 独立）。
 * PIN 值永不显示（Constraint 3）；对端开启态无协议预知端点不猜测呈现（D8 橙锁归联调批）。
 */
import { common } from '@kit.AbilityKit';
import { connection } from '@kit.NetworkKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { DeviceDetailViewModel } from '../ui/viewmodel/DeviceDetailViewModel';
import { ComposeNavParam } from '../ui/viewmodel/NavParams';
import { PeerView, resolvedAlias } from '../runtime/Snapshot';
import { RenameSheet } from '../ui/components/RenameSheet';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { webShareLink } from '../ui/viewmodel/WebShareViewModel';
import { localeString } from '../ui/theme/LocaleText';
import { TokenColorMode, tokenColor, deviceTypeTint,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28, ROW_PADDING_V, ROW_PADDING_H,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, FONT_MONOSPACE } from '../ui/theme/Token';

@ComponentV2
export struct DeviceDetailPage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  @Param fingerprint: string = '';
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  /** md/lg 分栏右栏呈现态：隐藏返回钮（选择驱动替换右栏）+收顶距（非全屏栈页）。 */
  @Param paneMode: boolean = false;
  @Local vm: DeviceDetailViewModel = new DeviceDetailViewModel();
  /** 本机主网口 IPv4（Web 分享地址行数据源；''=不可得呈现「–」如实）。 */
  @Local webIp: string = '';

  aboutToAppear(): void {
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
    this.refreshWebIp();
  }

  /** 本机 IP 现势（页面级设备交互；异常/无址→空串占位）。 */
  private refreshWebIp(): void {
    try {
      const handle: connection.NetHandle = connection.getDefaultNetSync();
      const properties: connection.ConnectionProperties = connection.getConnectionPropertiesSync(handle);
      let found: string = '';
      for (const link of properties.linkAddresses) {
        const family: number = link.address.family ?? 1;
        if (family === 1 && link.address.address !== '') {
          found = link.address.address;
          break;
        }
      }
      this.webIp = found;
    } catch (err) {
      this.webIp = '';
    }
  }

  private webShareOn(): boolean {
    const snapshot = this.model.snapshot;
    return snapshot !== null && (snapshot.settings.webShare ?? false);
  }

  /** Web 分享地址（口令开携 /t/<token>；IP 不可得呈现「–」）。 */
  private webShareAddress(): string {
    const snapshot = this.model.snapshot;
    const token: string = snapshot !== null ? (snapshot.settings.webShareToken ?? '') : '';
    return this.webIp !== '' ? webShareLink(this.webIp, token) : '–';
  }

  /**
   * Web 地址复制=页面级 pasteboard 直写一次性 UI 动作（M2 钉面）：非
   * ClipboardPort 写回面、不经 ClipboardDedupGate 抑制门（无监听动作后果，
   * 与收向写回编排职责分离）；页面级设备交互同 DocumentViewPicker 先例。
   */
  private copyWebAddress(): void {
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.webShareAddress());
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      this.toast($r('app.string.detail_copied'));
    }).catch((): void => {
      // 剪贴板写入异常静默兜底（系统服务偶发不可用）
    });
  }

  private peer(): PeerView | null {
    return this.vm.peer(this.model, this.fingerprint);
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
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

  private sendEnabled(): boolean {
    const peer: PeerView | null = this.peer();
    return peer !== null && peer.online;
  }

  private pushCompose(): void {
    if (this.navStack !== null) {
      const param: ComposeNavParam = { targets: [this.fingerprint] };
      this.navStack.pushPath({ name: 'ComposePage', param: param });
    }
  }

  /** 指纹复制入系统剪贴板（D7：完整值复制+Toast 回显）。 */
  private copyFingerprint(): void {
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.fingerprint);
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      this.toast($r('app.string.detail_copied'));
    }).catch((): void => {
      // 剪贴板写入异常静默兜底（系统服务偶发不可用）
    });
  }

  @Builder
  groupTitle(title: Resource) {
    Text(title)
      .fontSize(13)
      .fontColor(tokenColor('textSecondary', this.mode))
      .width('100%')
      .margin({ top: SPACE_8, bottom: SPACE_8 })
  }

  @Builder
  kvRow(label: Resource, valueFn: () => string) {
    Row({ space: SPACE_12 }) {
      Text(label)
        .fontSize(FONT_BODY)
        .fontColor(tokenColor('textPrimary', this.mode))
        .layoutWeight(1)
      Text(valueFn())
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textSecondary', this.mode))
        .fontFamily(FONT_MONOSPACE)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '60%' })
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
  }

  @Builder
  toggleRow(icon: Resource, title: Resource, isOnFn: () => boolean, onChange: (value: boolean) => void) {
    Row({ space: SPACE_12 }) {
      Column() {
        SymbolGlyph(icon)
          .fontSize(18)
          .fontColor([tokenColor('brand', this.mode)])
      }
      .width(34)
      .height(34)
      .borderRadius(RADIUS_ICON)
      .backgroundColor(tokenColor('selected', this.mode))
      .justifyContent(FlexAlign.Center)

      Text(title)
        .fontSize(FONT_BODY)
        .fontColor(tokenColor('textPrimary', this.mode))
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: isOnFn() })
        .selectedColor(tokenColor('brand', this.mode))
        .onChange((value: boolean) => {
          onChange(value);
        })
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
  }

  build() {
    Stack() {
      Column() {
        Row({ space: SPACE_8 }) {
          if (!this.paneMode) {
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
          }
          Text($r('app.string.detail_title'))
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
            .layoutWeight(1)
        }
        .width('100%')

        Scroll() {
          Column({ space: SPACE_8 }) {
            // detail-hero：64vp 大图标+别名+在线态·机型（离线图标沉底）
            Column({ space: SPACE_8 }) {
              Column() {
                SymbolGlyph(this.typeIcon(this.peer() !== null ? this.peer()!.deviceType : 'mobile'))
                  .fontSize(32)
                  .fontColor([deviceTypeTint(this.peer() !== null ? this.peer()!.deviceType : 'mobile', this.mode).fg])
              }
              .width(64)
              .height(64)
              .borderRadius(RADIUS_ICON)
              .backgroundColor(deviceTypeTint(this.peer() !== null ? this.peer()!.deviceType : 'mobile', this.mode).soft)
              .justifyContent(FlexAlign.Center)
              .opacity(this.peer() !== null && this.peer()!.online ? 1 : 0.62)

              Text(this.peer() !== null ? resolvedAlias(this.peer()!) : this.fingerprint.substring(0, 8))
                .fontSize(FONT_TITLE_SECONDARY)
                .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
                .fontColor(tokenColor('textPrimary', this.mode))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: SPACE_4 }) {
                Circle()
                  .width(7)
                  .height(7)
                  .fill(this.peer() !== null && this.peer()!.online ?
                    tokenColor('success', this.mode) : tokenColor('textTertiary', this.mode))
                Text(this.peer() !== null && this.peer()!.online ?
                  $r('app.string.device_online') : $r('app.string.device_offline'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
                if (this.peer() !== null && this.peer()!.deviceModel !== '') {
                  Text('·')
                    .fontSize(FONT_SUBTITLE)
                    .fontColor(tokenColor('textSecondary', this.mode))
                  Text(this.peer()!.deviceModel)
                    .fontSize(FONT_SUBTITLE)
                    .fontColor(tokenColor('textSecondary', this.mode))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .margin({ top: SPACE_8, bottom: SPACE_8 })

            Button($r('app.string.detail_send'))
              .width('100%')
              .height(48)
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('brand', this.mode))
              .fontColor(Color.White)
              .fontSize(FONT_BODY)
              .enabled(this.sendEnabled())
              .opacity(this.sendEnabled() ? 1 : 0.5)
              .onClick(() => {
                this.pushCompose();
              })
            if (!this.sendEnabled()) {
              Text($r('app.string.detail_offline_hint'))
                .fontSize(FONT_SUBTITLE)
                .fontColor(tokenColor('textTertiary', this.mode))
                .width('100%')
                .textAlign(TextAlign.Center)
            }

            // 忘记设备危险钮（彻底忘记：备注/信任/PIN 三清，危险确认防误触）
            Button($r('app.string.detail_forget'))
              .width('100%')
              .height(44)
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('dangerSoft', this.mode))
              .fontColor(tokenColor('danger', this.mode))
              .fontSize(FONT_BODY)
              .onClick(() => {
                this.vm.requestForget();
              })

            // 属性组
            this.groupTitle($r('app.string.detail_group_attrs'))
            Column() {
              // 备注名行→RenameSheet 对端场景
              Row({ space: SPACE_12 }) {
                Column() {
                  SymbolGlyph($r('sys.symbol.character_textbox'))
                    .fontSize(18)
                    .fontColor([tokenColor('brand', this.mode)])
                }
                .width(34)
                .height(34)
                .borderRadius(RADIUS_ICON)
                .backgroundColor(tokenColor('groupBackground', this.mode))
                .justifyContent(FlexAlign.Center)
                Text($r('app.string.detail_note_name'))
                  .fontSize(FONT_BODY)
                  .fontColor(tokenColor('textPrimary', this.mode))
                  .layoutWeight(1)
                Text(this.peer() !== null && this.peer()!.noteAlias !== null && this.peer()!.noteAlias !== '' ?
                  this.peer()!.noteAlias! : this.stringOf($r('app.string.detail_note_unset')))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: '45%' })
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(14)
                  .fontColor([tokenColor('textTertiary', this.mode)])
              }
              .width('100%')
              .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
              .onClick(() => {
                this.vm.renameVisible = true;
              })

              Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
              this.toggleRow($r('sys.symbol.star_fill'), $r('app.string.detail_favorite'),
                (): boolean => this.peer() !== null && this.peer()!.favorite,
                (value: boolean): void => {
                  this.vm.setFavorite(this.dispatch, this.fingerprint, value);
                })

              Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
              // 信任 Toggle：受控（关=危险确认），取消确认时视觉态不脱钩
              Row({ space: SPACE_12 }) {
                Column() {
                  SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
                    .fontSize(18)
                    .fontColor([tokenColor('brand', this.mode)])
                }
                .width(34)
                .height(34)
                .borderRadius(RADIUS_ICON)
                .backgroundColor(tokenColor('selected', this.mode))
                .justifyContent(FlexAlign.Center)
                Text($r('app.string.detail_trust'))
                  .fontSize(FONT_BODY)
                  .fontColor(tokenColor('textPrimary', this.mode))
                  .layoutWeight(1)
                Column() {
                  Toggle({ type: ToggleType.Switch, isOn: this.peer() !== null && this.peer()!.trusted })
                    .selectedColor(tokenColor('brand', this.mode))
                    .hitTestBehavior(HitTestMode.None)
                }
                .onClick(() => {
                  const trusted: boolean = this.peer() !== null && this.peer()!.trusted;
                  if (trusted) {
                    this.vm.requestUntrust();
                  } else {
                    if (this.dispatch !== null) {
                      this.dispatch.setTrusted(this.fingerprint, true);
                    }
                  }
                })
              }
              .width('100%')
              .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })

              Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
              // 对端 PIN 两态行（D8）：已记住绿锁+清除/未知灰锁
              Row({ space: SPACE_12 }) {
                Column() {
                  SymbolGlyph($r('sys.symbol.lock_fill'))
                    .fontSize(18)
                    .fontColor([this.vm.pinRemembered(this.model, this.dispatch, this.fingerprint) ?
                      tokenColor('success', this.mode) : tokenColor('textTertiary', this.mode)])
                }
                .width(34)
                .height(34)
                .borderRadius(RADIUS_ICON)
                .backgroundColor(tokenColor('groupBackground', this.mode))
                .justifyContent(FlexAlign.Center)
                Column({ space: 2 }) {
                  Text($r('app.string.detail_pin'))
                    .fontSize(FONT_BODY)
                    .fontColor(tokenColor('textPrimary', this.mode))
                  Text(this.vm.pinRemembered(this.model, this.dispatch, this.fingerprint) ?
                    $r('app.string.detail_pin_remembered') : $r('app.string.detail_pin_unknown'))
                    .fontSize(FONT_SUBTITLE)
                    .fontColor(tokenColor('textSecondary', this.mode))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                if (this.vm.pinRemembered(this.model, this.dispatch, this.fingerprint)) {
                  Button($r('app.string.trust_pin_clear'))
                    .height(32)
                    .borderRadius(RADIUS_BUTTON)
                    .backgroundColor(tokenColor('dangerSoft', this.mode))
                    .fontColor(tokenColor('danger', this.mode))
                    .fontSize(FONT_SUBTITLE)
                    .onClick(() => {
                      this.vm.clearPeerPin(this.dispatch, this.fingerprint);
                      this.toast($r('app.string.trust_pin_cleared'));
                    })
                }
              }
              .width('100%')
              .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
            }
            .width('100%')
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))

            // 连接信息组（kv 等宽）
            this.groupTitle($r('app.string.detail_group_conn'))
            Column() {
              this.kvRow($r('app.string.detail_conn_address'),
                (): string => this.peer() !== null ? `${this.peer()!.address}:${this.peer()!.port}` : '')
              Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
              this.kvRow($r('app.string.detail_conn_protocol'),
                (): string => this.stringOf($r('app.string.detail_conn_protocol_value')))
              Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
              this.kvRow($r('app.string.detail_conn_type'),
                (): string => this.peer() !== null ? this.peer()!.deviceType : '')
              Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
              // 指纹完整 64 位十六进制等宽可换行+复制钮（D7）
              Column({ space: SPACE_8 }) {
                Row({ space: SPACE_12 }) {
                  Text($r('app.string.detail_conn_fingerprint'))
                    .fontSize(FONT_BODY)
                    .fontColor(tokenColor('textPrimary', this.mode))
                    .layoutWeight(1)
                  Button($r('app.string.detail_copy'))
                    .height(32)
                    .borderRadius(RADIUS_BUTTON)
                    .backgroundColor(tokenColor('selected', this.mode))
                    .fontColor(tokenColor('brand', this.mode))
                    .fontSize(FONT_SUBTITLE)
                    .onClick(() => {
                      this.copyFingerprint();
                    })
                }
                .width('100%')
                Text(this.fingerprint)
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
                  .fontFamily(FONT_MONOSPACE)
                  .width('100%')
                  .copyOption(CopyOptions.LocalDevice)
              }
              .width('100%')
              .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
              .alignItems(HorizontalAlign.Start)

              // Web 分享地址行（webShare 开时呈现；口令开携 /t/<token>+复制钮）
              if (this.webShareOn()) {
                Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
                Column({ space: SPACE_8 }) {
                  Row({ space: SPACE_12 }) {
                    Text($r('app.string.detail_conn_webshare'))
                      .fontSize(FONT_BODY)
                      .fontColor(tokenColor('textPrimary', this.mode))
                      .layoutWeight(1)
                    Button($r('app.string.detail_copy'))
                      .height(32)
                      .borderRadius(RADIUS_BUTTON)
                      .backgroundColor(tokenColor('selected', this.mode))
                      .fontColor(tokenColor('brand', this.mode))
                      .fontSize(FONT_SUBTITLE)
                      .enabled(this.webIp !== '')
                      .onClick(() => {
                        this.copyWebAddress();
                      })
                  }
                  .width('100%')
                  Text(this.webShareAddress())
                    .fontSize(FONT_SUBTITLE)
                    .fontColor(tokenColor('textSecondary', this.mode))
                    .fontFamily(FONT_MONOSPACE)
                    .width('100%')
                    .copyOption(CopyOptions.LocalDevice)
                }
                .width('100%')
                .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
                .alignItems(HorizontalAlign.Start)
              }
            }
            .width('100%')
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))

            Text($r('app.string.detail_note'))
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
      .padding({ top: this.paneMode ? SPACE_12 : SCREEN_MARGIN_TOP })
      .backgroundColor(tokenColor('pageBackground', this.mode))

      if (this.vm.renameVisible) {
        RenameSheet({
          scenario: 'peer',
          currentName: this.peer() !== null && this.peer()!.noteAlias !== null ? this.peer()!.noteAlias! : '',
          mode: this.mode,
          onSave: (newName: string): void => {
            this.vm.saveNote(this.model, this.dispatch, this.fingerprint, newName);
            this.toast($r('app.string.settings_saved'));
          },
          onCancel: (): void => {
            this.vm.renameVisible = false;
          }
        })
      }

      if (this.vm.untrustConfirmVisible) {
        ConfirmDialog({
          title: $r('app.string.confirm_untrust_title'),
          message: $r('app.string.confirm_untrust_message'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.vm.confirmUntrust(this.dispatch, this.fingerprint);
          },
          onCancel: (): void => {
            this.vm.cancelUntrust();
          }
        })
      }

      if (this.vm.forgetConfirmVisible) {
        ConfirmDialog({
          title: $r('app.string.confirm_forget_title'),
          message: $r('app.string.confirm_forget_message'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.vm.forgetPeer(this.dispatch, this.fingerprint);
            this.toast($r('app.string.forget_done_toast'));
            // 设备已删回列表（分栏右栏态无栈页可 pop，peer()=null 安全回落呈现）
            if (this.navStack !== null && !this.paneMode) {
              this.navStack.pop();
            }
          },
          onCancel: (): void => {
            this.vm.cancelForget();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
