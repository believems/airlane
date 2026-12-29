/**
 * S01 设备首页 ViewModel：多选态/手动添加探测编排/离线对端单点重探（引擎
 * probePeer seam，单飞重入忽略）/本机改名动作/真下拉刷新（dispatch.rescan
 * 主动重扫——announce burst＋发现事件驱动快照链，转圈有界：动作 Promise 与
 * 2.5s 上限竞态，重入忽略；收尾快照重建 online 阈值重投影，settled 抬序由
 * 引擎侧发，VM 零 hub 依赖）。
 * 判定逻辑落本文件纯函数（host 可验）；装饰类仅持 @Trace UI 状态与转发，
 * 引擎依赖经方法入参注入（计时面可选构造注入，缺省系统计时器——页面
 * @Local 零参持有，host 假时钟可推竞态）。
 */
import { AppViewModel } from '../AppModels';
import { AppDispatch } from './AppDispatch';
import { PeerView, SettingsSnapshot } from '../../runtime/Snapshot';
import { ManualPeerOutcome } from '../../runtime/EngineRuntime';
import { defaultSettings } from '../../store/SettingsStore';

/** 下拉转圈上限（ms）：动作 Promise 迟于此即收尾（迟到发现经正常事件链呈现）。 */
export const REFRESH_MAX_MS = 2500;

/** 刷新计时面（host 假时钟注入契约：schedule 登记/cancel 撤销，id 句柄）。 */
export interface RefreshTimer {
  schedule: (callback: () => void, ms: number) => number;
  cancel: (id: number) => void;
}

/** 系统计时器缺省实现（页面零参构造消费）。 */
const systemRefreshTimer: RefreshTimer = {
  schedule: (callback: () => void, ms: number): number => {
    return setTimeout(callback, ms);
  },
  cancel: (id: number): void => {
    clearTimeout(id);
  }
};

/**
 * 刷新收尾竞态单源（纯函数 host 可验）：动作 Promise 与上限计时竞态，
 * 先到先收尾恰一次（上限收尾撤销在途动作的等待语义——动作迟到完成不再
 * 二次收尾）；动作异常亦收尾（转圈不卡死，重扫失败不阻断 UI）。
 */
export function refreshSettle(action: Promise<void>, capMs: number, timer: RefreshTimer): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    let settled: boolean = false;
    let timerId: number = -1;
    const finish: () => void = (): void => {
      if (settled) {
        return;
      }
      settled = true;
      if (timerId >= 0) {
        timer.cancel(timerId);
      }
      resolve();
    };
    timerId = timer.schedule(finish, capMs);
    action.then(finish, finish);
  });
}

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
  @Trace probeBusy: boolean = false;
  private timer: RefreshTimer;

  constructor(timer: RefreshTimer | null = null) {
    this.timer = timer !== null ? timer : systemRefreshTimer;
  }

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
   * 真下拉刷新（下拉/空态重扫/头部刷新三入口同源）：重入忽略（转圈在途
   * 再触发不叠发）→dispatch.rescan 主动重扫（announce burst＋发现事件或
   * 短 grace，引擎侧收尾发 settled 抬序）→与 2.5s 上限竞态收尾→快照重建
   * （online 阈值重投影；settled 抬序使同序重建过 stale 守卫，R1 不破）。
   * 上限收尾后迟到发现经正常事件链呈现；转圈单向显式 true/false（异步
   * 跨 tick，Refresh 壳渲染真实时长）。
   */
  async refresh(model: AppViewModel, dispatch: AppDispatch | null): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    if (dispatch !== null) {
      try {
        await refreshSettle(dispatch.rescan(), REFRESH_MAX_MS, this.timer);
        model.applySnapshot(dispatch.getSnapshot());
      } finally {
        this.refreshing = false;
      }
    } else {
      this.refreshing = false;
    }
  }

  openManual(): void {
    this.manualVisible = true;
  }

  closeManual(): void {
    this.manualVisible = false;
  }

  /**
   * 离线对端单点重探（S01 离线行点击实动作）：既有单播探测 seam（引擎
   * probePeer——成功 registry upsert 复通+事件刷新，备注保留）；重入忽略
   * （单飞在途不叠发）；dispatch 缺席返回 null（零动作）。成功/失败呈现
   * （Toast/卡片复通）由页面承担。
   */
  async probePeer(dispatch: AppDispatch | null, address: string, port: number,
    fingerprint: string): Promise<ManualPeerOutcome | null> {
    if (dispatch === null || this.probeBusy) {
      return null;
    }
    this.probeBusy = true;
    try {
      return await dispatch.probePeer(address, port, fingerprint);
    } finally {
      this.probeBusy = false;
    }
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

  /** 左滑删除转发（彻底忘记）：确认对话框与 Toast 呈现由页面承担。 */
  forgetPeer(dispatch: AppDispatch | null, fingerprint: string): void {
    if (dispatch !== null) {
      dispatch.forgetPeer(fingerprint);
    }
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
