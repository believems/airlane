/**
 * 二级页路由参数契约单源（A 稿 §2 导航流：NavPathStack.pushPath 携带，
 * navDestination 宿主按名分发并解参）。发起页与目的页共认本文件接口，
 * 路由名与 pages 屏名同文法（ComposePage/BatchPage/ReceiveProgressPage/
 * DonePage/DeviceDetailPage）。
 */
import { SavedFileSummary } from '../../policy/IncomingTransferHandler';

/**
 * Want 回链路由参数键单源：通知/实况窗/卡片点击的 want.parameters 携此键，
 * EntryAbility.onNewWant 经 AppHost 分发为导航意图（通知发布侧与回链消费侧共认）。
 */
export const WANT_ROUTE_KEY: string = 'airlaneRoute';

/**
 * 回链导航意图（route 三值：session→S05 批次/receive→S06 接收进度/history→S02
 * 历史页签；sessionId 空=目的页按快照首会话兜底）。AppViewModel 持呈现态，
 * Index 宿主消费后清除。
 */
export interface NavIntent {
  route: 'session' | 'receive' | 'history';
  sessionId: string;
}

/** 通知决策确认卡候选（sessionId 精确匹配键+指纹回退键）。 */
export interface ConfirmCandidate {
  sessionId: string;
  fingerprint: string;
}

/**
 * 通知动作钮决策确认卡匹配（纯函数 host 可验）：sessionId 精确优先——同设备
 * 并发多 Ask 按 sessionId 命中唯一确认卡不串；sessionId 空/无命中才按指纹回退
 * 首个挂起确认卡。返回候选索引（-1=无匹配）。
 */
export function matchConfirmCandidate(candidates: ConfirmCandidate[], sessionId: string,
  fingerprint: string): number {
  if (sessionId !== '') {
    for (let i = 0; i < candidates.length; i++) {
      if (candidates[i].sessionId === sessionId) {
        return i;
      }
    }
  }
  for (let i = 0; i < candidates.length; i++) {
    if (candidates[i].fingerprint === fingerprint) {
      return i;
    }
  }
  return -1;
}

/** 接收回链导航动作：push 入栈 / replace 原位替换（栈顶已在 S06 去重）。 */
export type ReceiveNavAction = 'push' | 'replace';

/**
 * 接收回链导航去重判定（纯函数 host 可验）：栈顶已为 ReceiveProgressPage→replace
 * 原位更新参数不叠 push（通知体已推 S06 再点接受不再压第二页，DonePage replacePath
 * 只替栈顶不留僵尸）；其余→push。
 */
export function receiveNavAction(pathNames: string[]): ReceiveNavAction {
  if (pathNames.length > 0 && pathNames[pathNames.length - 1] === 'ReceiveProgressPage') {
    return 'replace';
  }
  return 'push';
}

/** S01→S04：目标指纹集（单目标=设备行点击，多目标=selbar 群发）。 */
export interface ComposeNavParam {
  targets: string[];
}

/** S01→S08：设备详情目标指纹。 */
export interface DeviceDetailNavParam {
  fingerprint: string;
}

/** 批次会话种子（S04 发送时登记：会话 id+目标身份，批次页逐台投影锚）。 */
export interface BatchSessionSeed {
  sessionId: string;
  fingerprint: string;
  alias: string;
}

/** S04→S05：批次会话集+文件总字节（速度计算数据源）+发起时刻（终态历史匹配窗）。 */
export interface BatchNavParam {
  sessions: BatchSessionSeed[];
  totalBytes: number;
  startedAtMs: number;
}

/** S07 失败态出站重试种子（单会话场景；批次多台重试在 S05 逐台承载）。 */
export interface DoneRetrySeed {
  sessionId: string;
  fingerprint: string;
  alias: string;
  totalBytes: number;
}

/** S06/S05→S07：完成态参数（saved 供冲突重命名说明判定——Minor5 终名/原名对比）。 */
export interface DoneNavParam {
  direction: 'incoming' | 'outgoing';
  outcome: 'completed' | 'failed';
  peerAlias: string;
  failureReason: string;
  fileCount: number;
  saved: SavedFileSummary[];
  retry: DoneRetrySeed | null;
}
