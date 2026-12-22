/**
 * S03 设置（tab=settings）：强调型大标题头→分组卡序列——接收门卫（radio-row
 * 四档单选即点即切+Toast 回显）/安全（接收 PIN 行右值已开启·未设置→S12；信任
 * 设备管理行右值 N 台受信任·M 台已记 PIN→S09）/通知（三开关独立持久）/通用
 * （设备名行→RenameSheet 本机场景 announce 别名联动；语言行 zh_CN↔en_US 即时
 * 生效）/关于（版本/协议版本 LocalSend v2.2 兼容/开源声明 MIT+NOTICE/开发自检台
 * 常驻入口）→后台策略脚注。剪贴板/截图/Web 分享三组归阶段 4 随功能本体（D2）。
 * 开关/右值与持久化设置实时同步（渲染时全量回读快照 settings 面）。
 */
import { common, bundleManager } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { router } from '@kit.ArkUI';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { SettingsViewModel, trustedPeerViews } from '../ui/viewmodel/SettingsViewModel';
import { AccessGate } from '../core/security/AccessPolicy';
import { RenameSheet } from '../ui/components/RenameSheet';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';
import { TokenColorMode, tokenColor,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28, ROW_PADDING_V, ROW_PADDING_H,
  FONT_TITLE_LARGE, FONT_TITLE_LARGE_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE } from '../ui/theme/Token';

@ComponentV2
export struct SettingsPage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  @Param mode: TokenColorMode = 'light';
  @Local vm: SettingsViewModel = new SettingsViewModel();
  @Local versionName: string = '';

  aboutToAppear(): void {
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionName = info.versionName;
    } catch (err) {
      this.versionName = '';
    }
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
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

  private gateDescRes(gate: AccessGate): Resource {
    if (gate === AccessGate.FULL_ACCESS) {
      return $r('app.string.gate_full_access_desc');
    }
    if (gate === AccessGate.TRUSTED_ONLY) {
      return $r('app.string.gate_trusted_only_desc');
    }
    if (gate === AccessGate.OFF) {
      return $r('app.string.gate_off_desc');
    }
    return $r('app.string.gate_ask_desc');
  }

  private trustSummary(): string {
    const snapshot = this.model.snapshot;
    const trustedCount: number = snapshot !== null ? trustedPeerViews(snapshot.peers).length : 0;
    const pinnedCount: number = this.dispatch !== null ? this.dispatch.listPinnedFingerprints().length : 0;
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeStringFormat(context, $r('app.string.settings_trust_summary'), trustedCount, pinnedCount);
  }

  private selfAlias(): string {
    const alias: string = this.vm.settings(this.model).alias;
    return alias !== '' ? alias : this.stringOf($r('app.string.rename_self_fallback'));
  }

  private languageLabel(): string {
    return this.vm.settings(this.model).language === 'en_US' ?
      this.stringOf($r('app.string.settings_language_en')) : this.stringOf($r('app.string.settings_language_zh'));
  }

  /** 语言切换：应用偏好语言即时生效（全屏文案随资源解析切换）+设置档持久。 */
  private switchLanguage(): void {
    const next: 'zh_CN' | 'en_US' = this.vm.settings(this.model).language === 'en_US' ? 'zh_CN' : 'en_US';
    this.vm.setLanguage(this.model, this.dispatch, next);
    try {
      i18n.System.setAppPreferredLanguage(next === 'en_US' ? 'en' : 'zh-Hans');
    } catch (err) {
      // 偏好语言设置异常不阻断设置档持久（重启后装配侧再应用）
    }
    this.toast($r('app.string.settings_language_changed'));
  }

  private pushPage(name: string): void {
    if (this.navStack !== null) {
      this.navStack.pushPath({ name: name });
    }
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
  gateRow(gate: AccessGate) {
    Row({ space: SPACE_12 }) {
      Radio({ value: gate, group: 'receiveGate' })
        .checked(this.vm.settings(this.model).gate === gate)
        .radioStyle({ checkedBackgroundColor: tokenColor('brand', this.mode) })
        .width(20)
        .height(20)
        .hitTestBehavior(HitTestMode.None)
      Column({ space: 2 }) {
        Text(this.gateNameRes(gate))
          .fontSize(FONT_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(tokenColor('textPrimary', this.mode))
        Text(this.gateDescRes(gate))
          .fontSize(FONT_SUBTITLE)
          .fontColor(tokenColor('textSecondary', this.mode))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
    .onClick(() => {
      this.vm.setGate(this.dispatch, gate);
      this.model.enqueueToast(this.stringOf(this.gateNameRes(gate)));
    })
  }

  @Builder
  valueRow(icon: Resource, iconTint: string, title: Resource, valueFn: () => string, onTap: () => void) {
    Row({ space: SPACE_12 }) {
      Column() {
        SymbolGlyph(icon)
          .fontSize(18)
          .fontColor([iconTint])
      }
      .width(34)
      .height(34)
      .borderRadius(RADIUS_ICON)
      .backgroundColor(tokenColor('groupBackground', this.mode))
      .justifyContent(FlexAlign.Center)

      Text(title)
        .fontSize(FONT_BODY)
        .fontColor(tokenColor('textPrimary', this.mode))
        .layoutWeight(1)
      Text(valueFn())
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
      onTap();
    })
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

  @Builder
  plainRow(title: Resource, value: string) {
    Row({ space: SPACE_12 }) {
      Text(title)
        .fontSize(FONT_BODY)
        .fontColor(tokenColor('textPrimary', this.mode))
        .layoutWeight(1)
      Text(value)
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textSecondary', this.mode))
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: SPACE_4 }) {
          Text($r('app.string.tab_settings'))
            .fontSize(FONT_TITLE_LARGE)
            .fontWeight(FONT_TITLE_LARGE_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
            .width('100%')
            .margin({ bottom: SPACE_12 })

          this.groupTitle($r('app.string.settings_group_gate'))
          Column() {
            this.gateRow(AccessGate.FULL_ACCESS)
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.gateRow(AccessGate.ASK)
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.gateRow(AccessGate.TRUSTED_ONLY)
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.gateRow(AccessGate.OFF)
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          this.groupTitle($r('app.string.settings_group_security'))
          Column() {
            this.valueRow($r('sys.symbol.lock_fill'), tokenColor('success', this.mode),
              $r('app.string.settings_receive_pin'),
              (): string => this.vm.ownPinEnabled(this.model, this.dispatch) ?
                this.stringOf($r('app.string.settings_pin_on')) : this.stringOf($r('app.string.settings_pin_off')),
              (): void => {
                this.pushPage('PinSettingsPage');
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.checkmark_shield_fill'), tokenColor('brand', this.mode),
              $r('app.string.settings_trust_manage'), (): string => this.trustSummary(),
              (): void => {
                this.pushPage('TrustManagePage');
              })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          this.groupTitle($r('app.string.settings_group_notify'))
          Column() {
            this.toggleRow($r('sys.symbol.bell'), $r('app.string.settings_notify_request'),
              (): boolean => this.vm.settings(this.model).notifyRequest,
              (value: boolean): void => {
                this.vm.setNotify(this.model, this.dispatch, 'notifyRequest', value);
                this.toast($r('app.string.settings_saved'));
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.toggleRow($r('sys.symbol.checkmark_circle'), $r('app.string.settings_notify_complete'),
              (): boolean => this.vm.settings(this.model).notifyComplete,
              (value: boolean): void => {
                this.vm.setNotify(this.model, this.dispatch, 'notifyComplete', value);
                this.toast($r('app.string.settings_saved'));
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.toggleRow($r('sys.symbol.xmark_circle'), $r('app.string.settings_notify_fail'),
              (): boolean => this.vm.settings(this.model).notifyFail,
              (value: boolean): void => {
                this.vm.setNotify(this.model, this.dispatch, 'notifyFail', value);
                this.toast($r('app.string.settings_saved'));
              })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          this.groupTitle($r('app.string.settings_group_general'))
          Column() {
            this.valueRow($r('sys.symbol.phone'), tokenColor('brand', this.mode),
              $r('app.string.settings_device_name'), (): string => this.selfAlias(),
              (): void => {
                this.vm.renameVisible = true;
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.character_textbox'), tokenColor('purple', this.mode),
              $r('app.string.settings_language'), (): string => this.languageLabel(),
              (): void => {
                this.switchLanguage();
              })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          this.groupTitle($r('app.string.settings_group_about'))
          Column() {
            this.plainRow($r('app.string.settings_version'), this.versionName)
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.plainRow($r('app.string.settings_protocol'), this.stringOf($r('app.string.settings_protocol_value')))
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.doc_text'), tokenColor('textSecondary', this.mode),
              $r('app.string.settings_opensource'), (): string => '',
              (): void => {
                this.vm.licenseVisible = true;
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            Row({ space: SPACE_12 }) {
              Column() {
                SymbolGlyph($r('sys.symbol.wrench_and_screwdriver'))
                  .fontSize(18)
                  .fontColor([tokenColor('brand', this.mode)])
              }
              .width(34)
              .height(34)
              .borderRadius(RADIUS_ICON)
              .backgroundColor(tokenColor('selected', this.mode))
              .justifyContent(FlexAlign.Center)

              Column({ space: 2 }) {
                Text($r('app.string.settings_dev_console'))
                  .fontSize(FONT_BODY)
                  .fontColor(tokenColor('textPrimary', this.mode))
                Text($r('app.string.settings_dev_console_desc'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(14)
                .fontColor([tokenColor('textTertiary', this.mode)])
            }
            .width('100%')
            .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
            .onClick(() => {
              router.pushUrl({ url: 'pages/PocDiscovery' });
            })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          Text($r('app.string.settings_background_note'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textTertiary', this.mode))
            .width('100%')
            .margin({ top: SPACE_16, bottom: SPACE_28 })
        }
        .width('100%')
        .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SCREEN_MARGIN_TOP })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)

      if (this.vm.renameVisible) {
        RenameSheet({
          scenario: 'self',
          currentName: this.selfAlias(),
          mode: this.mode,
          onSave: (newName: string): void => {
            this.vm.renameSelf(this.model, this.dispatch, newName);
            this.toast($r('app.string.settings_saved'));
          },
          onCancel: (): void => {
            this.vm.renameVisible = false;
          }
        })
      }

      if (this.vm.licenseVisible) {
        ConfirmDialog({
          title: $r('app.string.settings_opensource_title'),
          message: $r('app.string.settings_opensource_message'),
          singleButton: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.vm.licenseVisible = false;
          },
          onCancel: (): void => {
            this.vm.licenseVisible = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(tokenColor('pageBackground', this.mode))
  }
}