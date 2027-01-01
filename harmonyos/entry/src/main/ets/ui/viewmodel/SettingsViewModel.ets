/**
 * S03/S12/S09 设置族 ViewModel：门卫档即点即切/通知三开关持久/本机改名与语言
 * 切换动作转发/接收 PIN 保存校验（纯函数 host 可验）/信任与 PIN 记忆管理动作/
 * 剪贴板双开关与配对目标/截图开关与目标持久（目标语义=收向写回配对对端 P1/
 * 截图单设备受信任门槛）/Web 启停与口令开关危险确认挂起态/目标选择器挂起态与
 * 清除入口显示条件/目标设备行名称解析单源（现册优先→持久历史回溯）。
 * 设置回读唯一经快照 settings 面（渲染时全量回读）；全量设置写经 fullSettings
 * 产出完整字段（五域扩展字段 ?? 默认档兜底，跨域开关互不冲掉）；PIN 值仅经
 * 掩码输入→dispatch.saveOwnPin 流向 AssetPinStore，不入状态文本/日志
 * （Constraint 3）。
 */
import { AppViewModel } from '../AppModels';
import { AppDispatch } from './AppDispatch';
import { AccessGate } from '../../core/security/AccessPolicy';
import { AppSnapshot, AppearanceSetting, PeerView, SettingsSnapshot, resolvedAlias } from '../../runtime/Snapshot';
import { HistoryEntryRecord } from '../../core/history/HistoryPrune';
import { normalizeKey } from '../../core/discovery/PeerRegistry';
import { defaultSettings } from '../../store/SettingsStore';

/**
 * S12 保存校验单源：4-16 位数字+两次一致；空保存提示走关闭钮。
 * 返回首个错误资源键名，''=可保存。
 */
export function pinInputError(newPin: string, confirmPin: string): string {
  if (newPin === '' && confirmPin === '') {
    return 'pin_err_empty';
  }
  if (!/^\d{4,16}$/.test(newPin)) {
    return 'pin_err_length';
  }
  if (newPin !== confirmPin) {
    return 'pin_err_mismatch';
  }
  return '';
}

/** 受信任设备集（S09 受信任组/S03 信任行计数源）。 */
export function trustedPeerViews(peers: PeerView[]): PeerView[] {
  const trusted: PeerView[] = [];
  for (const peer of peers) {
    if (peer.trusted) {
      trusted.push(peer);
    }
  }
  return trusted;
}

/**
 * 目标选择器清除入口显示条件：仅当前已设目标设备（指纹非空）时提供——
 * 未选择态无物可清，入口不出现；面板与设置页同以此判定，不各自散写。
 */
export function pickerClearOffered(currentTarget: string): boolean {
  return currentTarget !== '';
}

/** 目标设备名称解析结果：alias=''＝解析不到（调用方回落指纹前缀呈现）。 */
export interface TargetDeviceName {
  /** 解析出的设备名称（备注名优先形态）。 */
  alias: string;
  /** true＝设备表现册命中（当前可见）；false＝持久历史回溯（对端暂不在册）。 */
  fromRegistry: boolean;
}

/**
 * 目标设备名称解析单源（host 可验，剪贴板/截图两目标行共用）：设备表现册
 * 命中→resolvedAlias（备注名优先）；不在册（重启后注册表空等）→持久历史按
 * 指纹取最新记录的 peerAlias；均无→''。指纹比对走 normalizeKey 归一口径
 * （对端 hex 大小写形态互达）。
 */
export function targetDeviceNameOf(fingerprint: string, peers: PeerView[],
  history: HistoryEntryRecord[]): TargetDeviceName {
  const key: string = normalizeKey(fingerprint);
  if (key === '') {
    const none: TargetDeviceName = { alias: '', fromRegistry: false };
    return none;
  }
  for (const peer of peers) {
    if (normalizeKey(peer.fingerprint) === key) {
      const hit: TargetDeviceName = { alias: resolvedAlias(peer), fromRegistry: true };
      return hit;
    }
  }
  let best: HistoryEntryRecord | null = null;
  for (const record of history) {
    if (normalizeKey(record.peerFingerprint) !== key) {
      continue;
    }
    if (best === null || record.finishedAtMs > best.finishedAtMs) {
      best = record;
    }
  }
  if (best !== null && best.peerAlias !== '') {
    const fromHistory: TargetDeviceName = { alias: best.peerAlias, fromRegistry: false };
    return fromHistory;
  }
  const unresolved: TargetDeviceName = { alias: '', fromRegistry: false };
  return unresolved;
}

/** 版本行连点窗口（相邻间隔 ≤ 此值计同轮，ms）。 */
export const VERSION_TAP_WINDOW_MS: number = 1000;
/** 版本行连点触发次数（第 5 次进入开发自检台）。 */
export const VERSION_TAP_TRIGGER: number = 5;

/**
 * 版本行连点计数演进：首点/清零态/超窗/防御输入一律返 1（本轮第 1 次）；
 * 窗口内递增；prevCount=4 且窗口内返 5（触发形态，调用方清零并进台）。
 * 调用方契约：versionTapCount 持久值域 {0..4}（5 触发即清零，永不存 5）。
 */
export function nextVersionTapCount(prevCount: number, elapsedMs: number): number {
  if (prevCount <= 0 || prevCount >= VERSION_TAP_TRIGGER || elapsedMs > VERSION_TAP_WINDOW_MS) {
    return 1;
  }
  return prevCount + 1;
}

@ObservedV2
export class SettingsViewModel {
  @Trace renameVisible: boolean = false;
  @Trace licenseVisible: boolean = false;
  /** S09 取消信任危险确认挂起指纹（''=无挂起）。 */
  @Trace pendingUntrust: string = '';
  /** S12 关闭 PIN 危险确认挂起。 */
  @Trace disableConfirmVisible: boolean = false;
  /** S03 目标设备选择器挂起域（''=无挂起；single 受信任单选两目标行共用）。 */
  @Trace pickerTarget: '' | 'clipboard' | 'screenshot' = '';
  /** S03 Web 分享关闭危险确认挂起（停监听释放端口）。 */
  @Trace webOffConfirmVisible: boolean = false;
  /** S03 Web 口令关闭危险确认挂起（免口令后果明示，S11 同源交互）。 */
  @Trace pinOffConfirmVisible: boolean = false;

  /** 当前设置快照（无快照回退默认档——渲染全量回读）。 */
  settings(model: AppViewModel): SettingsSnapshot {
    const snapshot = model.snapshot;
    return snapshot !== null ? snapshot.settings : defaultSettings();
  }

  /**
   * 全量设置写基底（生产构造面产出完整字段）：五域扩展字段 ?? 默认档兜底，
   * 单域开关写不冲掉其余域持久值。
   */
  private fullSettings(base: SettingsSnapshot): SettingsSnapshot {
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
      webShareToken: base.webShareToken ?? '',
      publicDownloadUri: base.publicDownloadUri ?? '',
      appearance: base.appearance ?? 'system',
      galleryAutoSave: base.galleryAutoSave ?? true,
      galleryKeepDownloadCopy: base.galleryKeepDownloadCopy ?? true,
      galleryPermissionRequested: base.galleryPermissionRequested ?? false
    };
    return next;
  }

  /** 图库自动保存开关持久（D5；beginSession 快照消费，在途不受中途切换）。 */
  setGalleryAutoSave(model: AppViewModel, dispatch: AppDispatch | null, value: boolean): void {
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.galleryAutoSave = value;
    dispatch.saveSettings(next);
  }

  /** 下载副本保留开关持久（D3；关＝媒体图库成功后后置清理，仅入图库）。 */
  setGalleryKeepDownloadCopy(model: AppViewModel, dispatch: AppDispatch | null, value: boolean): void {
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.galleryKeepDownloadCopy = value;
    dispatch.saveSettings(next);
  }

  /**
   * 接收 PIN 开启态（null 提交恒过 ⟺ 未开启，与 S01 页脚同口径）。快照读取为
   * 刷新锚：PIN 存于 asset 缓存非快照字段，config_changed 事件驱动快照替换，
   * 渲染侧经快照依赖触发本查询重读。
   */
  ownPinEnabled(model: AppViewModel, dispatch: AppDispatch | null): boolean {
    const anchor: AppSnapshot | null = model.snapshot;
    if (anchor === null && dispatch === null) {
      return false;
    }
    return dispatch !== null ? !dispatch.pinGate(null) : false;
  }

  /** 门卫四档即点即切（config_changed 事件驱动快照与 S01 页脚联动）。 */
  setGate(dispatch: AppDispatch | null, gate: AccessGate): void {
    if (dispatch !== null) {
      dispatch.setGate(gate);
    }
  }

  /** 通知开关独立持久（全量快照写，扩展域原样承载）。 */
  setNotify(model: AppViewModel, dispatch: AppDispatch | null,
    field: 'notifyRequest' | 'notifyComplete' | 'notifyFail', value: boolean): void {
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    if (field === 'notifyRequest') {
      next.notifyRequest = value;
    } else if (field === 'notifyComplete') {
      next.notifyComplete = value;
    } else {
      next.notifyFail = value;
    }
    dispatch.saveSettings(next);
  }

  /** 本机改名（A 稿 5.4 本机场景：announce 别名联动，设置档持久）。 */
  renameSelf(model: AppViewModel, dispatch: AppDispatch | null, newName: string): void {
    this.renameVisible = false;
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.alias = newName;
    dispatch.saveSettings(next);
  }

  /** 语言切换持久（应用偏好语言即时生效由页面侧 i18n 面承担）。 */
  setLanguage(model: AppViewModel, dispatch: AppDispatch | null, language: 'zh_CN' | 'en_US'): void {
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.language = language;
    dispatch.saveSettings(next);
  }

  /** 外观档持久（fullSettings 全量基底；生效经快照 appearance 投影，MVI 同构零旁路）。 */
  setAppearance(model: AppViewModel, dispatch: AppDispatch | null, value: AppearanceSetting): void {
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.appearance = value;
    dispatch.saveSettings(next);
  }

  /** 剪贴板收向写回类型开关持久（双开关分类型，写回另受配对目标门槛 P1）。 */
  setClipboardSync(model: AppViewModel, dispatch: AppDispatch | null,
    field: 'clipboardTextSync' | 'clipboardImageSync', value: boolean): void {
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    if (field === 'clipboardTextSync') {
      next.clipboardTextSync = value;
    } else {
      next.clipboardImageSync = value;
    }
    dispatch.saveSettings(next);
  }

  /** 剪贴板写回配对对端持久（P1：仅该受信任目标的负载自动写回；''=未选择）。 */
  setClipboardTarget(model: AppViewModel, dispatch: AppDispatch | null, fingerprint: string): void {
    this.pickerTarget = '';
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.clipboardTarget = fingerprint;
    dispatch.saveSettings(next);
  }

  /** 截图监视开关持久（引擎 saveSettings 联动 watcher 启停）。 */
  setScreenshotWatch(model: AppViewModel, dispatch: AppDispatch | null, value: boolean): void {
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.screenshotWatch = value;
    dispatch.saveSettings(next);
  }

  /** 截图自动发送目标持久（单设备+必须 trusted，screenshotSendTarget 门槛消费）。 */
  setScreenshotTarget(model: AppViewModel, dispatch: AppDispatch | null, fingerprint: string): void {
    this.pickerTarget = '';
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.screenshotTarget = fingerprint;
    dispatch.saveSettings(next);
  }

  /** Web 口令关闭落定（令牌清空链接变裸形态；免口令后果危险确认先行）。 */
  confirmPinOff(model: AppViewModel, dispatch: AppDispatch | null): void {
    this.pinOffConfirmVisible = false;
    if (dispatch === null) {
      return;
    }
    const next: SettingsSnapshot = this.fullSettings(this.settings(model));
    next.webShareToken = '';
    dispatch.saveSettings(next);
  }

  /** S12 保存：校验先行（错误键名返回供 Toast 拦截），成功入 Asset 并清空输入。 */
  saveOwnPin(dispatch: AppDispatch | null, newPin: string, confirmPin: string): string {
    const error: string = pinInputError(newPin, confirmPin);
    if (error !== '' || dispatch === null) {
      return error;
    }
    dispatch.saveOwnPin(newPin);
    return '';
  }

  /** S12 关闭：已关态返回 false（页面 Toast「已是关闭状态」分支）；开启态弹危险确认。 */
  requestDisable(model: AppViewModel, dispatch: AppDispatch | null): boolean {
    if (!this.ownPinEnabled(model, dispatch)) {
      return false;
    }
    this.disableConfirmVisible = true;
    return true;
  }

  confirmDisable(dispatch: AppDispatch | null): void {
    this.disableConfirmVisible = false;
    if (dispatch !== null) {
      dispatch.deleteOwnPin();
    }
  }

  /** S09 信任 Toggle 关=危险确认挂起（同 S08 语义：PIN 记忆保留）。 */
  requestUntrust(fingerprint: string): void {
    this.pendingUntrust = fingerprint;
  }

  confirmUntrust(dispatch: AppDispatch | null): void {
    const fingerprint: string = this.pendingUntrust;
    this.pendingUntrust = '';
    if (dispatch !== null && fingerprint !== '') {
      dispatch.setTrusted(fingerprint, false);
    }
  }

  cancelUntrust(): void {
    this.pendingUntrust = '';
  }

  /** S09 PIN 清除：缓存+asset 双删（引擎动作面），值永不显示。 */
  clearPeerPin(dispatch: AppDispatch | null, fingerprint: string): void {
    if (dispatch !== null) {
      dispatch.deletePeerPin(fingerprint);
    }
  }
}