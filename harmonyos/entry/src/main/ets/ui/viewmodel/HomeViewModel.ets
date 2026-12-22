/**
 * S01 设备首页 ViewModel：多选态/手动添加探测编排/本机改名动作/下拉刷新
 * 快照重建（D10：registry 快照重建，online 阈值判定随快照投影即时刷新）。
 * 判定逻辑落本文件纯函数（host 可验）；装饰类仅持 @Trace UI 状态与转发，
 * 引擎依赖经方法入参注入（构造零依赖，页面 @Local 持有）。
 */
import { AppViewModel } from '../AppModels';
import { AppDispatch } from './AppDispatch';
import { PeerView, SettingsSnapshot } from '../../runtime/Snapshot';
import { ManualPeerOutcome } from '../../runtime/EngineRuntime';
import { defaultSettings } from '../../store/SettingsStore';

/**
 * S01 排序单源（A 稿：收藏置顶，其余按发现序；离线沉底）：在线/离线两分区
 * 各自收藏优先，分区内保持发现序（稳定）。离线 62% 透明度由列表层承载。
 */
export function sortedPeerViews(peers: PeerView[]): PeerView[] {
  const onlineFavorite: PeerView[] = [];
  const onlineRest: PeerView[] = [];
  const offlineFavorite: PeerView[] = [];
  const offlineRest: PeerView[] = [];
  for (const peer of peers) {
    if (peer.online) {
      if (peer.favorite) {
        onlineFavorite.push(peer);
      } else {
        onlineRest.push(peer);
      }
    } else {
      if (peer.favorite) {
        offlineFavorite.push(peer);
      } else {
        offlineRest.push(peer);
      }
    }
  }
  return onlineFavorite.concat(onlineRest).concat(offlineFavorite).concat(offlineRest);
}

/**
 * D7 手动添加三字段格式校验单源：IP（IPv4 点分四段各 0-255）/端口（1-65535
 * 整数）/完整指纹（64 位十六进制）。返回首个错误资源键名，''=全合法。
 * 录入即声明预期指纹——register 探测 expectedFp 自比断连（E2 单档不破）。
 */
export function manualPeerInputError(address: string, portText: string, fingerprint: string): string {
  const ip: string = address.trim();
  const octets: string[] = ip.split('.');
  let ipValid: boolean = octets.length === 4;
  if (ipValid) {
    for (const octet of octets) {
      if (!/^\d{1,3}$/.test(octet) || Number(octet) > 255) {
        ipValid = false;
        break;
      }
    }
  }
  if (!ipValid) {
    return 'manual_err_address';
  }
  const port: string = portText.trim();
  if (!/^\d+$/.test(port) || Number(port) < 1 || Number(port) > 65535) {
    return 'manual_err_port';
  }
  if (!/^[0-9a-fA-F]{64}$/.test(fingerprint.trim())) {
    return 'manual_err_fingerprint';
  }
  return '';
}

@ObservedV2
export class HomeViewModel {
  @Trace multiSelect: boolean = false;
  @Trace selected: string[] = [];
  @Trace manualVisible: boolean = false;
  @Trace renameVisible: boolean = false;
  @Trace refreshing: boolean = false;
  @Trace manualBusy: boolean = false;

  enterMultiSelect(): void {
    this.multiSelect = true;
  }

  exitMultiSelect(): void {
    this.multiSelect = false;
    this.selected = [];
  }

  isSelected(fingerprint: string): boolean {
    return this.selected.indexOf(fingerprint) >= 0;
  }

  /** 多选勾选/取消（离线不可选由页面分档拦截）。 */
  toggleSelected(fingerprint: string): void {
    const next: string[] = [];
    let removed: boolean = false;
    for (const fp of this.selected) {
      if (fp === fingerprint) {
        removed = true;
      } else {
        next.push(fp);
      }
    }
    if (!removed) {
      next.push(fingerprint);
    }
    this.selected = next;
  }

  /**
   * D10 下拉刷新=快照重建：getSnapshot 即时重建（online 阈值判定随投影刷新），
   * applySnapshot stale 守卫保 R1（迟到/同序快照丢弃不覆盖）。
   */
  refresh(model: AppViewModel, dispatch: AppDispatch | null): void {
    this.refreshing = true;
    if (dispatch !== null) {
      model.applySnapshot(dispatch.getSnapshot());
    }
    this.refreshing = false;
  }

  openManual(): void {
    this.manualVisible = true;
  }

  closeManual(): void {
    this.manualVisible = false;
  }

  /**
   * 手动添加提交：格式校验先行（非法返回 null 不发探测）；探测成功关闭表单，
   * 失败保留表单供修正（Toast 错误呈现由页面承担，不入库语义在引擎侧）。
   */
  async submitManual(dispatch: AppDispatch | null, address: string, portText: string,
    fingerprint: string): Promise<ManualPeerOutcome | null> {
    if (dispatch === null || manualPeerInputError(address, portText, fingerprint) !== '') {
      return null;
    }
    this.manualBusy = true;
    const outcome: ManualPeerOutcome = await dispatch.addManualPeer(address.trim(), Number(portText.trim()),
      fingerprint.trim().toLowerCase());
    this.manualBusy = false;
    if (outcome.ok) {
      this.manualVisible = false;
    }
    return outcome;
  }

  /** 本机改名（A 稿 5.4 本机场景）：设置档持久，announce 别名随快照联动。 */
  renameSelf(model: AppViewModel, dispatch: AppDispatch | null, newName: string): void {
    this.renameVisible = false;
    if (dispatch === null) {
      return;
    }
    const base: SettingsSnapshot = model.snapshot !== null ? model.snapshot.settings : defaultSettings();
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
}
