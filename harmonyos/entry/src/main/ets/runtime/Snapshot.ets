/**
 * 运行时快照模型与合并纯函数（B 稿 §5 MVI：事件→静默 refresh→快照投影）：
 * 活跃传输/设备/历史/设置合并为 AppSnapshot——UI 单请求全量数据面。
 * 纯投影零副作用零设备 API 直依，依赖全经入参注入，host 单测可验。
 */
import { TransferMachine } from '../core/session/TransferMachine';
import { SendBatchOutcomeKind } from '../core/transfer/OutboundQueue';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { AccessGate } from '../core/security/AccessPolicy';

/**
 * S01 离线沉底判定单源：3×慢 announce 周期（30s，nextAnnounceIntervalMs 有对端档）。
 * now-lastSeenMs 超此阈值即 online=false；快照重建消费，UI 不自定阈值。
 */
export const PEER_ONLINE_TIMEOUT_MS = 90000;

export interface PeerView {
  fingerprint: string;
  alias: string;
  noteAlias: string | null;
  deviceModel: string;
  deviceType: string;
  address: string;
  port: number;
  online: boolean;
  trusted: boolean;
  favorite: boolean;
  lastSeenMs: number;
  manual: boolean;
}

export interface FileLineView {
  fileId: string;
  fileName: string;
  progress: number;
  state: string;
}

export interface TransferView {
  sessionId: string;
  direction: 'incoming' | 'outgoing';
  peerAlias: string;
  peerFingerprint: string;
  state: string;
  sessionProgress: number;
  fileCount: number;
  files: FileLineView[];
  failureReason: string;
}

export interface BatchView {
  sessionIdList: string[];
  outcome: SendBatchOutcomeKind | null;
  succeeded: number;
  total: number;
}

/**
 * 非秘密设置快照（门卫档/三通知开关/本机别名/语言）——快照模型 settings 面。
 * 持久化壳（defaultSettings/parseSettings/SettingsStore）消费此形。
 */
export interface SettingsSnapshot {
  gate: AccessGate;
  notifyRequest: boolean;
  notifyComplete: boolean;
  notifyFail: boolean;
  alias: string;
  language: 'zh_CN' | 'en_US';
}

export interface AppSnapshot {
  sequence: number;
  peers: PeerView[];
  activeTransfers: TransferView[];
  batch: BatchView | null;
  history: HistoryEntryRecord[];
  settings: SettingsSnapshot;
  runtimeError: string;
}

/** 别名优先级：备注名非空优先，空（null/空串）回落对端别名。 */
export function resolvedAlias(view: PeerView): string {
  const note: string | null = view.noteAlias;
  return note !== null && note !== '' ? note : view.alias;
}

/**
 * 状态机→传输视图投影：读 sessionState/sessionProgress/fileCount 与逐文件
 * fileName/fileProgress/fileState。files 为私有 Map 无公开 ID 枚举面，故遍历
 * 文件序列由调用方传入 fileIds（接收侧 IncomingRequest.files[].id／出站侧
 * OutboundSpec.files[].id）。failureReason 机器无查询面，投影置空串——失败原因
 * 经事件尾与历史记录承载。
 */
export function transferViewFromMachine(sessionId: string, direction: 'incoming' | 'outgoing',
  peerAlias: string, peerFingerprint: string, fileIds: string[], machine: TransferMachine): TransferView {
  const files: FileLineView[] = [];
  for (const fileId of fileIds) {
    const line: FileLineView = {
      fileId: fileId,
      fileName: machine.fileName(fileId),
      progress: machine.fileProgress(fileId),
      state: machine.fileState(fileId)
    };
    files.push(line);
  }
  const view: TransferView = {
    sessionId: sessionId,
    direction: direction,
    peerAlias: peerAlias,
    peerFingerprint: peerFingerprint,
    state: machine.sessionState(),
    sessionProgress: machine.sessionProgress(),
    fileCount: machine.fileCount(),
    files: files,
    failureReason: ''
  };
  return view;
}

/** 七输入合并为全量快照（纯组装，引用透传不复制）。 */
export function mergeSnapshot(sequence: number, peers: PeerView[], active: TransferView[],
  batch: BatchView | null, history: HistoryEntryRecord[], settings: SettingsSnapshot,
  runtimeError: string): AppSnapshot {
  const snapshot: AppSnapshot = {
    sequence: sequence,
    peers: peers,
    activeTransfers: active,
    batch: batch,
    history: history,
    settings: settings,
    runtimeError: runtimeError
  };
  return snapshot;
}

/** R1 迟到快照丢弃判定：incoming.sequence<=applied.sequence→true（丢弃不覆盖）。 */
export function staleSnapshot(applied: AppSnapshot, incoming: AppSnapshot): boolean {
  return incoming.sequence <= applied.sequence;
}
