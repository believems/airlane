/**
 * S11 Web 分享（A 稿 S11）：nav-head→状态卡（ws-ico+分享进行中/已停止+副题+
 * 开关 toggleWebShare 消费）→链接卡（等宽 code+复制钮）→二维码卡（168vp
 * QrCodeCard 真实链接矩阵+说明）→口令卡（访问口令开关+动态副题；关闭走危险
 * 确认免口令后果明示）→说明 note。访客上传经接收门卫链路，本页无访客模拟面。
 * 本机 IP 源=@ohos.net.connection 现势主网口地址（页面级设备交互；取不到呈现
 * 「–」如实——真机组网后自动；getDefaultNetSync 需 GET_NETWORK_INFO 正常级
 * 权限，module.json5 声明）。
 * M6 呈现面注记：访问令牌 8 位（WEB_TOKEN_LENGTH，B 稿钉值；macOS 母本默认
 * 6 位——鸿蒙按 B 稿 8 定档，跨端差异如实呈现不误导位数预期）。
 */
import { common } from '@kit.AbilityKit';
import { connection } from '@kit.NetworkKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { SettingsSnapshot } from '../runtime/Snapshot';
import { defaultSettings } from '../store/SettingsStore';
import { WebShareToggleOutcome } from '../runtime/EngineRuntime';
import { webShareLink } from '../ui/viewmodel/WebShareViewModel';
import { QrCodeCard } from '../ui/components/QrCodeCard';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';
import { TokenColorMode, tokenColor,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, FONT_MONOSPACE } from '../ui/theme/Token';

@ComponentV2
export struct WebSharePage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  /** 本机主网口 IPv4（''=不可得，链接/二维码呈现占位如实）。 */
  @Local ip: string = '';
  @Local pinOffConfirmVisible: boolean = false;
  @Local toggleBusy: boolean = false;

  aboutToAppear(): void {
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
    this.refreshIp();
  }

  private settings(): SettingsSnapshot {
    const snapshot = this.model.snapshot;
    return snapshot !== null ? snapshot.settings : defaultSettings();
  }

  private webShareOn(): boolean {
    return this.settings().webShare ?? false;
  }

  private token(): string {
    return this.settings().webShareToken ?? '';
  }

  private pinOn(): boolean {
    return this.token() !== '';
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
  }

  /** 本机 IP 现势刷新（主网口 IPv4 首址；异常/无址→空串占位如实）。 */
  private refreshIp(): void {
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
      this.ip = found;
    } catch (err) {
      this.ip = '';
    }
  }

  /** 链接呈现：分享停/IP 不可得→「–」占位（不呈现误导性死链）。 */
  private linkText(): string {
    if (!this.webShareOn() || this.ip === '') {
      return '–';
    }
    return webShareLink(this.ip, this.token());
  }

  private linkAvailable(): boolean {
    return this.webShareOn() && this.ip !== '';
  }

  /**
   * 复制链接=页面级 pasteboard 直写一次性 UI 动作（M2 钉面）：非 ClipboardPort
   * 写回面、不经 ClipboardDedupGate 抑制门——无监听动作后果（不触发 onUpdate
   * 再监听链），与收向写回编排职责分离；页面级设备交互同 DocumentViewPicker 先例。
   */
  private copyLink(): void {
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.linkText());
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      this.toast($r('app.string.webshare_copied'));
    }).catch((): void => {
      // 剪贴板写入异常静默兜底（系统服务偶发不可用）
    });
  }

  /** 分享启停（受控开关——视觉态随快照，失败不脱钩）。 */
  private toggleShare(enabled: boolean): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null || this.toggleBusy) {
      return;
    }
    this.toggleBusy = true;
    dispatch.toggleWebShare(enabled).then((outcome: WebShareToggleOutcome): void => {
      this.toggleBusy = false;
      if (outcome.ok) {
        this.toast(enabled ? $r('app.string.webshare_started') : $r('app.string.webshare_stopped'));
        this.refreshIp();
      } else {
        const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        this.model.enqueueToast(localeStringFormat(context, $r('app.string.webshare_toggle_failed'), outcome.reason));
      }
    });
  }

  /**
   * 口令开关：开=令牌空时重生成（8 位 WEB_TOKEN_LENGTH）；关=危险确认
   * （免口令后果明示，S03 同源交互）确认后令牌清空链接变裸形态。
   */
  private togglePin(enabled: boolean): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    if (enabled) {
      if (this.token() === '') {
        dispatch.regenerateWebShareToken();
      }
      this.toast($r('app.string.webshare_pin_enabled'));
      return;
    }
    this.pinOffConfirmVisible = true;
  }

  /** 口令关闭落定（全量设置写——其余域字段原样透传，消费侧 ?? 默认档兜底）。 */
  private confirmPinOff(): void {
    this.pinOffConfirmVisible = false;
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    const base: SettingsSnapshot = this.settings();
    const next: SettingsSnapshot = {
      gate: base.gate,
      notifyRequest: base.notifyRequest,
      notifyComplete: base.notifyComplete,
      notifyFail: base.notifyFail,
      alias: base.alias,
      language: base.language,
      clipboardTextSync: base.clipboardTextSync ?? true,
      clipboardImageSync: base.clipboardImageSync ?? true,
      clipboardTarget: base.clipboardTarget ?? '',
      screenshotWatch: base.screenshotWatch ?? false,
      screenshotTarget: base.screenshotTarget ?? '',
      screenshotRules: base.screenshotRules ?? [],
      webShare: base.webShare ?? false,
      webShareToken: '',
      publicDownloadUri: base.publicDownloadUri ?? ''
    };
    dispatch.saveSettings(next);
    this.toast($r('app.string.webshare_pin_disabled'));
  }

  @Builder
  cardTitle(label: Resource) {
    Text(label)
      .fontSize(FONT_SUBTITLE)
      .fontColor(tokenColor('textSecondary', this.mode))
      .width('100%')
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
          Text($r('app.string.webshare_title'))
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
            .layoutWeight(1)
        }
        .width('100%')

        Scroll() {
          Column({ space: SPACE_12 }) {
            // 状态卡（ws-ico+标题+副题+受控开关）
            Row({ space: SPACE_12 }) {
              Column() {
                SymbolGlyph($r('sys.symbol.link'))
                  .fontSize(22)
                  .fontColor([this.webShareOn() ? tokenColor('success', this.mode) : tokenColor('textTertiary', this.mode)])
              }
              .width(44)
              .height(44)
              .borderRadius(RADIUS_ICON)
              .backgroundColor(this.webShareOn() ? tokenColor('successSoft', this.mode) : tokenColor('groupBackground', this.mode))
              .justifyContent(FlexAlign.Center)

              Column({ space: 2 }) {
                Text(this.webShareOn() ? $r('app.string.webshare_status_on') : $r('app.string.webshare_status_off'))
                  .fontSize(FONT_CARD_TITLE)
                  .fontWeight(FONT_CARD_TITLE_WEIGHT)
                  .fontColor(tokenColor('textPrimary', this.mode))
                Text(this.webShareOn() ? $r('app.string.webshare_status_note_plain_http') :
                  $r('app.string.webshare_status_note_stopped'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Column() {
                Toggle({ type: ToggleType.Switch, isOn: this.webShareOn() })
                  .selectedColor(tokenColor('brand', this.mode))
                  .hitTestBehavior(HitTestMode.None)
              }
              .onClick(() => {
                this.toggleShare(!this.webShareOn());
              })
            }
            .width('100%')
            .padding(SPACE_16)
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))

            // 链接卡（等宽 code+复制钮）
            Column({ space: SPACE_8 }) {
              this.cardTitle($r('app.string.webshare_link_label'))
              Row({ space: SPACE_12 }) {
                Text(this.linkText())
                  .fontSize(FONT_SUBTITLE + 1)
                  .fontColor(tokenColor('textPrimary', this.mode))
                  .fontFamily(FONT_MONOSPACE)
                  .layoutWeight(1)
                  .copyOption(CopyOptions.LocalDevice)
                Button($r('app.string.webshare_copy'))
                  .height(32)
                  .borderRadius(RADIUS_BUTTON)
                  .backgroundColor(tokenColor('selected', this.mode))
                  .fontColor(tokenColor('brand', this.mode))
                  .fontSize(FONT_SUBTITLE)
                  .enabled(this.linkAvailable())
                  .onClick(() => {
                    this.copyLink();
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(SPACE_16)
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))
            .alignItems(HorizontalAlign.Start)

            // 二维码卡（168vp 真实链接矩阵+说明）
            Column({ space: SPACE_8 }) {
              if (this.linkAvailable()) {
                QrCodeCard({ text: this.linkText() })
              } else {
                Text($r('app.string.webshare_qr_empty'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textTertiary', this.mode))
                  .textAlign(TextAlign.Center)
                  .padding({ top: SPACE_28, bottom: SPACE_28 })
              }
              Text($r('app.string.webshare_qr_hint'))
                .fontSize(FONT_SUBTITLE)
                .fontColor(tokenColor('textSecondary', this.mode))
            }
            .width('100%')
            .padding(SPACE_16)
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))
            .alignItems(HorizontalAlign.Center)

            // 口令卡（访问口令开关+动态副题；M6：令牌 8 位跨端差异如实呈现）
            Row({ space: SPACE_12 }) {
              Column() {
                SymbolGlyph($r('sys.symbol.lock_fill'))
                  .fontSize(18)
                  .fontColor([this.pinOn() ? tokenColor('success', this.mode) : tokenColor('textTertiary', this.mode)])
              }
              .width(34)
              .height(34)
              .borderRadius(RADIUS_ICON)
              .backgroundColor(tokenColor('groupBackground', this.mode))
              .justifyContent(FlexAlign.Center)

              Column({ space: 2 }) {
                Text($r('app.string.webshare_pin_toggle'))
                  .fontSize(FONT_BODY)
                  .fontColor(tokenColor('textPrimary', this.mode))
                Text(this.pinOn() ? $r('app.string.webshare_pin_on_note') : $r('app.string.webshare_pin_off_note'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Column() {
                Toggle({ type: ToggleType.Switch, isOn: this.pinOn() })
                  .selectedColor(tokenColor('brand', this.mode))
                  .hitTestBehavior(HitTestMode.None)
              }
              .onClick(() => {
                this.togglePin(!this.pinOn());
              })
            }
            .width('100%')
            .padding(SPACE_16)
            .borderRadius(RADIUS_CARD)
            .backgroundColor(tokenColor('cardBackground', this.mode))

            Text($r('app.string.webshare_note'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textSecondary', this.mode))
              .width('100%')
              .margin({ bottom: SPACE_28 })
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

      if (this.pinOffConfirmVisible) {
        ConfirmDialog({
          title: $r('app.string.webshare_pin_off_confirm_title'),
          message: $r('app.string.webshare_pin_off_confirm_body'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.confirmPinOff();
          },
          onCancel: (): void => {
            this.pinOffConfirmVisible = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}