/**
 * S03/S12/S09 设置族 ViewModel：门卫档即点即切/通知三开关持久/本机改名与语言
 * 切换动作转发/接收 PIN 保存校验（纯函数 host 可验）/信任与 PIN 记忆管理动作。
 * 设置回读唯一经快照 settings 面（渲染时全量回读）；PIN 值仅经掩码输入→
 * dispatch.saveOwnPin 流向 AssetPinStore，不入状态文本/日志（Constraint 3）。
 */
import { AppViewModel } from '../AppModels';
import { AppDispatch } from './AppDispatch';
import { AccessGate } from '../../core/security/AccessPolicy';
import { AppSnapshot, PeerView, SettingsSnapshot } from '../../runtime/Snapshot';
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

@ObservedV2
export class SettingsViewModel {
  @Trace renameVisible: boolean = false;
  @Trace licenseVisible: boolean = false;
  /** S09 取消信任危险确认挂起指纹（''=无挂起）。 */
  @Trace pendingUntrust: string = '';
  /** S12 关闭 PIN 危险确认挂起。 */
  @Trace disableConfirmVisible: boolean = false;

  /** 当前设置快照（无快照回退默认档——渲染全量回读）。 */
  settings(model: AppViewModel): SettingsSnapshot {
    const snapshot = model.snapshot;
    return snapshot !== null ? snapshot.settings : defaultSettings();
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

  /** 通知开关独立持久（全量快照写）。 */
  setNotify(model: AppViewModel, dispatch: AppDispatch | null,
    field: 'notifyRequest' | 'notifyComplete' | 'notifyFail', value: boolean): void {
    if (dispatch === null) {
      return;
    }
    const base: SettingsSnapshot = this.settings(model);
    const next: SettingsSnapshot = {
      gate: base.gate,
      notifyRequest: field === 'notifyRequest' ? value : base.notifyRequest,
      notifyComplete: field === 'notifyComplete' ? value : base.notifyComplete,
      notifyFail: field === 'notifyFail' ? value : base.notifyFail,
      alias: base.alias,
      language: base.language
    };
    dispatch.saveSettings(next);
  }

  /** 本机改名（A 稿 5.4 本机场景：announce 别名联动，设置档持久）。 */
  renameSelf(model: AppViewModel, dispatch: AppDispatch | null, newName: string): void {
    this.renameVisible = false;
    if (dispatch === null) {
      return;
    }
    const base: SettingsSnapshot = this.settings(model);
    const next: SettingsSnapshot = {
      gate: base.gate,
      notifyRequest: base.notifyRequest,
      notifyComplete: base.notifyComplete,
      notifyFail: base.notifyFail,
      alias: newName,
      language: base.language
    };
    dispatch.saveSettings(next);
  }

  /** 语言切换持久（应用偏好语言即时生效由页面侧 i18n 面承担）。 */
  setLanguage(model: AppViewModel, dispatch: AppDispatch | null, language: 'zh_CN' | 'en_US'): void {
    if (dispatch === null) {
      return;
    }
    const base: SettingsSnapshot = this.settings(model);
    const next: SettingsSnapshot = {
      gate: base.gate,
      notifyRequest: base.notifyRequest,
      notifyComplete: base.notifyComplete,
      notifyFail: base.notifyFail,
      alias: base.alias,
      language: language
    };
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