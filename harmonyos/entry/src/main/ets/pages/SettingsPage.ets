/**
 * S03 设置（tab=settings）：强调型大标题头→分组卡序列——接收门卫（radio-row
 * 四档单选即点即切+Toast 回显）/安全（接收 PIN 行右值已开启·未设置→S12；信任
 * 设备管理行右值 N 台受信任·M 台已记 PIN→S09）/剪贴板同步（双开关+目标设备
 * 行——目标语义=收向写回配对对端 P1，single 受信任单选半模态，已设目标时面板
 * 提供清除入口回「未选择」）/截图监视（开关
 * +目标设备行+排除规则入口→S10）/Web 分享（启停开关 toggleWebShare+Toast 回显，
 * 关走危险确认；口令开关开=令牌空时重生成，关走危险确认免口令后果明示；分享
 * 链接与二维码入口→S11）/通知（三开关独立持久）/外观（跟随系统/浅色/深色三档
 * radio 即点即切+持久回读+切换回显）/通用（设备名行→RenameSheet
 * 本机场景 announce 别名联动；语言行 zh_CN↔en_US 即时生效；下载目录行——
 * 右值=授权目录名/沙箱兜底，点击选取或重激活，副行明示重启后需激活）/关于
 * （版本/协议版本 LocalSend v2.2 兼容/开源声明 Apache-2.0+THIRD_PARTY_NOTICES——版本行连点 5 次进开发自检台彩蛋入口）
 * →后台策略脚注。开关/右值与持久化设置实时同步（渲染时全量回读快照 settings 面）。
 */
import { common, bundleManager, abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { router } from '@kit.ArkUI';
import { AppViewModel, AppearanceSetting } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { SettingsViewModel, trustedPeerViews, nextVersionTapCount, targetDeviceNameOf,
  TargetDeviceName, VERSION_TAP_TRIGGER } from '../ui/viewmodel/SettingsViewModel';
import { AccessGate } from '../core/security/AccessPolicy';
import { PeerView, SettingsSnapshot } from '../runtime/Snapshot';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { WebShareToggleOutcome, DownloadDirState } from '../runtime/EngineRuntime';
import { AppHost } from '../ui/AppHost';
import { RenameSheet } from '../ui/components/RenameSheet';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { DevicePickerSheet } from '../ui/components/DevicePickerSheet';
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
  /** 悬浮胶囊底避让量（Index 按断点/紧凑态换算注入；lg=0）。 */
  @Param floatBarInset: number = 0;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  @Local vm: SettingsViewModel = new SettingsViewModel();
  @Local versionName: string = '';
  /** 版本行连点计数（值域 {0..4}，页面内存态零持久化）。 */
  @Local versionTapCount: number = 0;
  /** 上次版本行点击时刻（0=无）。 */
  @Local lastVersionTapAtMs: number = 0;
  /** Web 启停异步忙闸（受控开关视觉态随快照，失败不脱钩）。 */
  @Local webBusy: boolean = false;
  /** 完全退出确认对话框显隐（遮罩点击=取消既有语义）。 */
  @Local exitConfirmVisible: boolean = false;
  /** 图库权限拒授态（已请求 ∧ 活查询未授→副行引导去系统设置）。 */
  @Local galleryDenied: boolean = false;

  aboutToAppear(): void {
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
    this.checkGalleryDenied();
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionName = info.versionName;
    } catch (err) {
      this.versionName = '';
    }
    this.syncOverlaySlot();
  }

  aboutToDisappear(): void {
    // 页销毁清自身分页槽（OR 语义：只清自身贡献不动他页）
    this.model.settingsOverlayActive = false;
  }

  /**
   * 页级覆盖层活跃复合值入 model 分页槽（OR 旗标）：改名/开源声明/
   * 目标选择器/Web 关确认/口令关确认任一在屏即 true——悬浮胶囊据此隐藏。
   */
  @Monitor('vm.renameVisible', 'vm.licenseVisible', 'vm.pickerTarget',
    'vm.webOffConfirmVisible', 'vm.pinOffConfirmVisible')
  onOverlayStateChange(): void {
    this.syncOverlaySlot();
  }

  private syncOverlaySlot(): void {
    this.model.settingsOverlayActive = this.vm.renameVisible || this.vm.licenseVisible ||
      this.vm.pickerTarget !== '' || this.vm.webOffConfirmVisible || this.vm.pinOffConfirmVisible;
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
  }

  /** 图库拒授态判定（已请求标记 ∧ checkAccessToken 活查询未授→引导副行）。 */
  private checkGalleryDenied(): void {
    const requested: boolean = this.vm.settings(this.model).galleryPermissionRequested ?? false;
    if (!requested) {
      this.galleryDenied = false;
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    const perm: Permissions = 'ohos.permission.WRITE_IMAGEVIDEO';
    atManager.checkAccessToken(context.applicationInfo.accessTokenId, perm)
      .then((status: abilityAccessCtrl.GrantStatus): void => {
        this.galleryDenied = status !== abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      }).catch((): void => {
        this.galleryDenied = false;
      });
  }

  /** 拒授引导：跳系统应用权限设置页（requestPermissionOnSetting 官方路径）。 */
  private openGalleryPermissionSettings(): void {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    const perm: Permissions = 'ohos.permission.WRITE_IMAGEVIDEO';
    atManager.requestPermissionOnSetting(context, [perm]).catch((): void => {
      // 引导跳转异常容错（用户可手动经系统设置开启）
    });
  }

  /** 版本行点击：计数演进，第 3/4 次倒数 Toast，第 5 次清零进开发自检台（超窗自然重置）。 */
  private onVersionRowTap(): void {
    const now: number = Date.now();
    const next: number = nextVersionTapCount(this.versionTapCount, now - this.lastVersionTapAtMs);
    if (next === VERSION_TAP_TRIGGER) {
      this.versionTapCount = 0;
      this.lastVersionTapAtMs = 0;
      router.pushUrl({ url: 'pages/PocDiscovery' });
      return;
    }
    this.versionTapCount = next;
    this.lastVersionTapAtMs = now;
    if (next >= 3) {
      const context: common.UIAbilityContext =
        this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.model.enqueueToast(localeStringFormat(context,
        $r('app.string.settings_dev_console_countdown'), VERSION_TAP_TRIGGER - next));
    }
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
      // 偏好语言设置异常不阻断设置档持久（重启保留由系统偏好语言持久承载）
    }
    this.toast($r('app.string.settings_language_changed'));
  }

  /**
   * 目标设备行右值（解析单源 targetDeviceNameOf，剪贴板/截图两行共用）：未选择
   * （''）→「未选择」；现册→resolvedAlias（备注名优先）；不在册（重启后注册表
   * 空等）→持久历史按指纹回溯名称＋「离线」标识（对端暂不可见如实）；历史亦无
   * 记录→指纹前 8 位如实呈现（持久值不谎报未选）。
   */
  private targetAliasOf(fingerprint: string): string {
    if (fingerprint === '') {
      return this.stringOf($r('app.string.settings_target_unselected'));
    }
    const snapshot = this.model.snapshot;
    const peers: PeerView[] = snapshot !== null ? snapshot.peers : [];
    const history: HistoryEntryRecord[] = snapshot !== null ? snapshot.history : [];
    const name: TargetDeviceName = targetDeviceNameOf(fingerprint, peers, history);
    if (name.alias !== '') {
      return name.fromRegistry ? name.alias :
        `${name.alias} · ${this.stringOf($r('app.string.device_offline'))}`;
    }
    return `${fingerprint.slice(0, 8)}…`;
  }

  /**
   * 目标选择器挂起域对应的当前目标指纹（clipboard→clipboardTarget/
   * screenshot→screenshotTarget）：选择器据此决定是否提供清除入口。
   */
  private pickerCurrentTarget(): string {
    const settings: SettingsSnapshot = this.vm.settings(this.model);
    return this.vm.pickerTarget === 'clipboard' ? (settings.clipboardTarget ?? '') : (settings.screenshotTarget ?? '');
  }

  /**
   * 目标选择器落定：按挂起域写入对应目标并关闭面板（fingerprint ''=清除回
   * 「未选择」）；单选确定与清除入口共用，落定路径单源。
   */
  private applyPickerTarget(fingerprint: string): void {
    if (this.vm.pickerTarget === 'clipboard') {
      this.vm.setClipboardTarget(this.model, this.dispatch, fingerprint);
    } else {
      this.vm.setScreenshotTarget(this.model, this.dispatch, fingerprint);
    }
  }

  private webShareOn(): boolean {
    return this.vm.settings(this.model).webShare ?? false;
  }

  private pinOn(): boolean {
    return (this.vm.settings(this.model).webShareToken ?? '') !== '';
  }

  /** Web 分享启停（受控开关——视觉态随快照，失败不脱钩）；关走危险确认。 */
  private toggleWeb(enabled: boolean): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null || this.webBusy) {
      return;
    }
    if (!enabled) {
      this.vm.webOffConfirmVisible = true;
      return;
    }
    this.webBusy = true;
    dispatch.toggleWebShare(true).then((outcome: WebShareToggleOutcome): void => {
      this.webBusy = false;
      if (outcome.ok) {
        this.toast($r('app.string.webshare_started'));
      } else {
        const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        this.model.enqueueToast(localeStringFormat(context, $r('app.string.webshare_toggle_failed'), outcome.reason));
      }
    });
  }

  /** Web 分享关闭落定（危险确认后停监听释放端口）。 */
  /**
   * 完全退出编排单源：AppHost dispose（引擎停+长时任务释放+实况窗收尾+
   * 常驻通知撤销——既有收尾面全量复用）→UIAbility terminateSelf 退进程；
   * dispose 异常容错（进程退出路径不因停机面单点异常而滞留）。失败 Toast
   * 呈现（退出滞留明示）。
   */
  private fullExit(): void {
    this.exitConfirmVisible = false;
    const host: AppHost | null = AppHost.current();
    if (host !== null) {
      host.dispose();
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    context.terminateSelf().catch((err: Error): void => {
      this.model.enqueueToast(localeStringFormat(context,
        $r('app.string.settings_exit_failed'), err.message));
    });
  }

  private confirmWebOff(): void {
    this.vm.webOffConfirmVisible = false;
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null || this.webBusy) {
      return;
    }
    this.webBusy = true;
    dispatch.toggleWebShare(false).then((outcome: WebShareToggleOutcome): void => {
      this.webBusy = false;
      if (outcome.ok) {
        this.toast($r('app.string.webshare_stopped'));
      } else {
        const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        this.model.enqueueToast(localeStringFormat(context, $r('app.string.webshare_toggle_failed'), outcome.reason));
      }
    });
  }

  /**
   * 口令开关：开=令牌空时重生成（8 位 WEB_TOKEN_LENGTH，旧明文链接失效）；
   * 关=危险确认（免口令后果明示，S11 同源交互）确认后令牌清空链接变裸形态。
   */
  private togglePin(enabled: boolean): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    if (enabled) {
      if ((this.vm.settings(this.model).webShareToken ?? '') === '') {
        dispatch.regenerateWebShareToken();
      }
      this.toast($r('app.string.webshare_pin_enabled'));
      return;
    }
    this.vm.pinOffConfirmVisible = true;
  }

  /** 落地目录行激活态现势（快照读取为刷新锚：config:downloaddir 事件驱动重读）。 */
  private dirState(): DownloadDirState {
    const anchor = this.model.snapshot;
    const dispatch: AppDispatch | null = this.dispatch;
    const empty: DownloadDirState = { uri: '', active: false };
    if (anchor === null && dispatch === null) {
      return empty;
    }
    return dispatch !== null ? dispatch.downloadDirState() : empty;
  }

  /**
   * 落地目录行右值：停机坪子目录名（存档 URI 末段实名；未取到存档的待激活态
   * 按平台固定包名目录形态如实呈现——D1 包名目录）。
   */
  private dirValueText(): string {
    const state: DownloadDirState = this.dirState();
    if (state.uri !== '') {
      const segments: string[] = state.uri.split('/');
      let name: string = segments.length > 0 ? segments[segments.length - 1] : state.uri;
      try {
        name = decodeURIComponent(name);
      } catch (err) {
        // URI 段解码失败原样呈现
      }
      return name !== '' ? name : state.uri;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return context.applicationInfo.name;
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

  /** 外观三档行（radio-row 即点即切：fullSettings 基底持久+切换回显；选中态随快照回读）。 */
  @Builder
  appearanceRow(tier: AppearanceSetting, label: Resource) {
    Row({ space: SPACE_12 }) {
      Radio({ value: tier, group: 'appearance' })
        .checked((this.vm.settings(this.model).appearance ?? 'system') === tier)
        .radioStyle({ checkedBackgroundColor: tokenColor('brand', this.mode) })
        .width(20)
        .height(20)
        .hitTestBehavior(HitTestMode.None)
      Text(label)
        .fontSize(FONT_BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(tokenColor('textPrimary', this.mode))
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
    .onClick(() => {
      this.vm.setAppearance(this.model, this.dispatch, tier);
      this.toast($r('app.string.appearance_changed'));
    })
  }

  @Builder
  valueRow(icon: Resource, iconTint: string, title: Resource, valueFn: () => string, onTap?: () => void) {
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
      if (onTap !== undefined) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([tokenColor('textTertiary', this.mode)])
      }
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
    .onClick((): void => {
      if (onTap !== undefined) {
        onTap();
      }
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

  /** 受控开关行（异步动作面：Toggle 视觉态随快照回读，点击经 onTap 编排不直改）。 */
  @Builder
  controlledToggleRow(icon: Resource, title: Resource, isOnFn: () => boolean, onTap: () => void) {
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
      Column() {
        Toggle({ type: ToggleType.Switch, isOn: isOnFn() })
          .selectedColor(tokenColor('brand', this.mode))
          .hitTestBehavior(HitTestMode.None)
      }
      .onClick(() => {
        onTap();
      })
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
  }

  /** 分组能力边界说明块（pane-note，A 稿 S03 各域明示）。 */
  @Builder
  paneNote(text: Resource) {
    Text(text)
      .fontSize(FONT_SUBTITLE)
      .fontColor(tokenColor('textTertiary', this.mode))
      .width('100%')
      .padding({ left: ROW_PADDING_H, right: ROW_PADDING_H, top: SPACE_4, bottom: ROW_PADDING_V })
  }

  @Builder
  plainRow(title: Resource, valueFn: () => string, onTap?: () => void) {
    Row({ space: SPACE_12 }) {
      Text(title)
        .fontSize(FONT_BODY)
        .fontColor(tokenColor('textPrimary', this.mode))
        .layoutWeight(1)
      Text(valueFn())
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textSecondary', this.mode))
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
    .onClick((): void => {
      if (onTap !== undefined) {
        onTap();
      }
    })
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

          this.groupTitle($r('app.string.settings_clipboard_group'))
          Column() {
            this.toggleRow($r('sys.symbol.doc_plaintext'), $r('app.string.settings_clipboard_text'),
              (): boolean => this.vm.settings(this.model).clipboardTextSync ?? true,
              (value: boolean): void => {
                this.vm.setClipboardSync(this.model, this.dispatch, 'clipboardTextSync', value);
                this.toast($r('app.string.settings_saved'));
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.toggleRow($r('sys.symbol.picture_fill'), $r('app.string.settings_clipboard_image'),
              (): boolean => this.vm.settings(this.model).clipboardImageSync ?? true,
              (value: boolean): void => {
                this.vm.setClipboardSync(this.model, this.dispatch, 'clipboardImageSync', value);
                this.toast($r('app.string.settings_saved'));
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.phone'), tokenColor('brand', this.mode),
              $r('app.string.settings_clipboard_target'),
              (): string => this.targetAliasOf(this.vm.settings(this.model).clipboardTarget ?? ''),
              (): void => {
                this.vm.pickerTarget = 'clipboard';
              })
            this.paneNote($r('app.string.settings_clipboard_note'))
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          this.groupTitle($r('app.string.settings_screenshot_group'))
          Column() {
            this.toggleRow($r('sys.symbol.livephoto'), $r('app.string.settings_screenshot_watch'),
              (): boolean => this.vm.settings(this.model).screenshotWatch ?? false,
              (value: boolean): void => {
                this.vm.setScreenshotWatch(this.model, this.dispatch, value);
                this.toast($r('app.string.settings_saved'));
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.phone'), tokenColor('brand', this.mode),
              $r('app.string.settings_screenshot_target'),
              (): string => this.targetAliasOf(this.vm.settings(this.model).screenshotTarget ?? ''),
              (): void => {
                this.vm.pickerTarget = 'screenshot';
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.doc_text'), tokenColor('warning', this.mode),
              $r('app.string.settings_screenshot_rules'), (): string => '',
              (): void => {
                this.pushPage('RulesPage');
              })
            this.paneNote($r('app.string.settings_screenshot_note'))
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          this.groupTitle($r('app.string.settings_web_group'))
          Column() {
            this.controlledToggleRow($r('sys.symbol.share'), $r('app.string.settings_web_toggle'),
              (): boolean => this.webShareOn(),
              (): void => {
                this.toggleWeb(!this.webShareOn());
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.controlledToggleRow($r('sys.symbol.lock_fill'), $r('app.string.settings_web_pin'),
              (): boolean => this.pinOn(),
              (): void => {
                this.togglePin(!this.pinOn());
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.link'), tokenColor('brand', this.mode),
              $r('app.string.settings_web_link_entry'), (): string => '',
              (): void => {
                this.pushPage('WebSharePage');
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

          this.groupTitle($r('app.string.settings_group_appearance'))
          Column() {
            this.appearanceRow('system', $r('app.string.appearance_system'))
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.appearanceRow('light', $r('app.string.appearance_light'))
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.appearanceRow('dark', $r('app.string.appearance_dark'))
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
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.externaldrive'), tokenColor('brand', this.mode),
              $r('app.string.settings_landing_dir'), (): string => this.dirValueText())
            Text(this.dirState().active ? $r('app.string.settings_landing_dir_active') :
              $r('app.string.settings_landing_dir_pending'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textTertiary', this.mode))
              .width('100%')
              .padding({ left: ROW_PADDING_H, right: ROW_PADDING_H, top: SPACE_4, bottom: ROW_PADDING_V })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.toggleRow($r('sys.symbol.picture_fill'), $r('app.string.settings_gallery_autosave'),
              (): boolean => this.vm.settings(this.model).galleryAutoSave ?? true,
              (value: boolean): void => {
                this.vm.setGalleryAutoSave(this.model, this.dispatch, value);
              })
            Text($r('app.string.settings_gallery_autosave_hint'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textTertiary', this.mode))
              .width('100%')
              .padding({ left: ROW_PADDING_H, right: ROW_PADDING_H, top: SPACE_4, bottom: ROW_PADDING_V })
            if (this.galleryDenied) {
              Text($r('app.string.settings_gallery_autosave_denied'))
                .fontSize(FONT_SUBTITLE)
                .fontColor(tokenColor('danger', this.mode))
                .width('100%')
                .padding({ left: ROW_PADDING_H, right: ROW_PADDING_H, bottom: ROW_PADDING_V })
                .onClick(() => {
                  this.openGalleryPermissionSettings();
                })
            }
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.toggleRow($r('sys.symbol.arrow_down_circle'), $r('app.string.settings_gallery_keep_download'),
              (): boolean => this.vm.settings(this.model).galleryKeepDownloadCopy ?? true,
              (value: boolean): void => {
                this.vm.setGalleryKeepDownloadCopy(this.model, this.dispatch, value);
              })
            Text($r('app.string.settings_gallery_keep_download_hint'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textTertiary', this.mode))
              .width('100%')
              .padding({ left: ROW_PADDING_H, right: ROW_PADDING_H, top: SPACE_4, bottom: ROW_PADDING_V })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          this.groupTitle($r('app.string.settings_group_about'))
          Column() {
            this.plainRow($r('app.string.settings_version'), (): string => this.versionName,
              (): void => {
                this.onVersionRowTap();
              })
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.plainRow($r('app.string.settings_protocol'), (): string => this.stringOf($r('app.string.settings_protocol_value')))
            Divider().color(tokenColor('groupBackground', this.mode)).margin({ left: ROW_PADDING_H })
            this.valueRow($r('sys.symbol.doc_text'), tokenColor('textSecondary', this.mode),
              $r('app.string.settings_opensource'), (): string => '',
              (): void => {
                this.vm.licenseVisible = true;
              })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          Column() {
            Row() {
              Text($r('app.string.settings_exit_title'))
                .fontSize(FONT_BODY)
                .fontColor(tokenColor('danger', this.mode))
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: ROW_PADDING_H, right: ROW_PADDING_H, top: ROW_PADDING_V, bottom: ROW_PADDING_V })
            .onClick(() => {
              this.exitConfirmVisible = true;
            })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          Text($r('app.string.settings_background_note'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textTertiary', this.mode))
            .width('100%')
            .margin({ top: SPACE_16, bottom: SPACE_28 + this.floatBarInset })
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

      if (this.vm.pickerTarget !== '') {
        DevicePickerSheet({
          pickerMode: 'single',
          peers: this.model.snapshot !== null ? this.model.snapshot.peers : [],
          pinnedFingerprints: this.dispatch !== null ? this.dispatch.listPinnedFingerprints() : [],
          currentTarget: this.pickerCurrentTarget(),
          mode: this.mode,
          onConfirm: (fingerprints: string[]): void => {
            this.applyPickerTarget(fingerprints.length > 0 ? fingerprints[0] : '');
            this.toast($r('app.string.settings_saved'));
          },
          onClear: (): void => {
            this.applyPickerTarget('');
            this.toast($r('app.string.settings_saved'));
          },
          onCancel: (): void => {
            this.vm.pickerTarget = '';
          }
        })
      }

      if (this.vm.webOffConfirmVisible) {
        ConfirmDialog({
          title: $r('app.string.settings_web_off_confirm_title'),
          message: $r('app.string.settings_web_off_confirm_body'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.confirmWebOff();
          },
          onCancel: (): void => {
            this.vm.webOffConfirmVisible = false;
          }
        })
      }

      if (this.vm.pinOffConfirmVisible) {
        ConfirmDialog({
          title: $r('app.string.webshare_pin_off_confirm_title'),
          message: $r('app.string.webshare_pin_off_confirm_body'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.vm.confirmPinOff(this.model, this.dispatch);
            this.toast($r('app.string.webshare_pin_disabled'));
          },
          onCancel: (): void => {
            this.vm.pinOffConfirmVisible = false;
          }
        })
      }

      if (this.exitConfirmVisible) {
        ConfirmDialog({
          title: $r('app.string.settings_exit_confirm_title'),
          message: $r('app.string.settings_exit_confirm_message'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.fullExit();
          },
          onCancel: (): void => {
            this.exitConfirmVisible = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(tokenColor('pageBackground', this.mode))
  }
}