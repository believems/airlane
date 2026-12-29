/**
 * S08 设备详情 ViewModel：单设备属性组动作（备注名/收藏/信任/PIN 记忆清除）+
 * PIN 记忆两态判定（D8 裁定甲：已记住/未知——对端开启态无协议预知端点不猜测）。
 * 设备视图取快照 peers 面（渲染全量回读）；PIN 记忆按指纹独立于信任面。
 * 备注名构造与两态判定落纯函数（host 可验）；装饰类仅持 @Trace UI 状态。
 */
import { AppViewModel } from '../AppModels';
import { AppDispatch } from './AppDispatch';
import { AppSnapshot, PeerView } from '../../runtime/Snapshot';
import { PeerNote } from '../../store/StoreSchema';

/**
 * 对端 PIN 记忆两态判定单源（D8）：指纹在记忆全集=已记住，否则未知。
 * 值永不暴露——仅判定态，不读取 PIN 内容。
 */
export function pinMemoryState(pinnedFingerprints: string[], fingerprint: string): 'remembered' | 'unknown' {
  return pinnedFingerprints.indexOf(fingerprint) >= 0 ? 'remembered' : 'unknown';
}

/**
 * 备注名改名构造单源：留空（trim 后空串）=清除恢复对端别名（noteAlias=null）；
 * manual/address/port 承袭设备视图（手动录入连接参数不因改名丢失）。
 */
export function peerNoteForRename(peer: PeerView, newName: string): PeerNote {
  const trimmed: string = newName.trim();
  const note: PeerNote = {
    fingerprint: peer.fingerprint,
    noteAlias: trimmed === '' ? null : trimmed,
    manual: peer.manual,
    address: peer.address,
    port: peer.port
  };
  return note;
}

@ObservedV2
export class DeviceDetailViewModel {
  @Trace renameVisible: boolean = false;
  /** 取消信任危险确认挂起（单设备页布尔态即可）。 */
  @Trace untrustConfirmVisible: boolean = false;
  /** 忘记设备危险确认挂起（遮罩点击=取消安全默认）。 */
  @Trace forgetConfirmVisible: boolean = false;

  /** 目标设备视图（快照 peers 面查找；未发现回落 null）。 */
  peer(model: AppViewModel, fingerprint: string): PeerView | null {
    const snapshot: AppSnapshot | null = model.snapshot;
    if (snapshot === null) {
      return null;
    }
    for (const peer of snapshot.peers) {
      if (peer.fingerprint === fingerprint) {
        return peer;
      }
    }
    return null;
  }

  /**
   * PIN 已记住态（快照读取为刷新锚：记忆存于 asset 缓存非快照字段，
   * config_changed 事件驱动快照替换，渲染侧经快照依赖触发本查询重读）。
   */
  pinRemembered(model: AppViewModel, dispatch: AppDispatch | null, fingerprint: string): boolean {
    const anchor: AppSnapshot | null = model.snapshot;
    if (anchor === null && dispatch === null) {
      return false;
    }
    if (dispatch === null) {
      return false;
    }
    return pinMemoryState(dispatch.listPinnedFingerprints(), fingerprint) === 'remembered';
  }

  /** 收藏即切（peers_changed 事件驱动 S01 置顶联动）。 */
  setFavorite(dispatch: AppDispatch | null, fingerprint: string, value: boolean): void {
    if (dispatch !== null) {
      dispatch.setFavorite(fingerprint, value);
    }
  }

  /** 信任 Toggle 关=危险确认挂起（PIN 记忆保留语义）。 */
  requestUntrust(): void {
    this.untrustConfirmVisible = true;
  }

  confirmUntrust(dispatch: AppDispatch | null, fingerprint: string): void {
    this.untrustConfirmVisible = false;
    if (dispatch !== null) {
      dispatch.setTrusted(fingerprint, false);
    }
  }

  cancelUntrust(): void {
    this.untrustConfirmVisible = false;
  }

  /** 忘记设备危险确认挂起。 */
  requestForget(): void {
    this.forgetConfirmVisible = true;
  }

  cancelForget(): void {
    this.forgetConfirmVisible = false;
  }

  /** 忘记设备（彻底忘记）：确认关闭＋转发引擎三清；pop 回列表由页面承担。 */
  forgetPeer(dispatch: AppDispatch | null, fingerprint: string): void {
    this.forgetConfirmVisible = false;
    if (dispatch !== null) {
      dispatch.forgetPeer(fingerprint);
    }
  }

  /** 备注名保存（本地显示层；留空清除恢复对端别名；manual 连接参数承袭）。 */
  saveNote(model: AppViewModel, dispatch: AppDispatch | null, fingerprint: string, newName: string): void {
    this.renameVisible = false;
    const peer: PeerView | null = this.peer(model, fingerprint);
    if (dispatch === null || peer === null) {
      return;
    }
    dispatch.upsertNote(peerNoteForRename(peer, newName));
  }

  /** PIN 记忆清除：缓存+asset 双删（值永不显示）。 */
  clearPeerPin(dispatch: AppDispatch | null, fingerprint: string): void {
    if (dispatch !== null) {
      dispatch.deletePeerPin(fingerprint);
    }
  }
}
