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

/**
 * 外观三档字面量联合（system=跟随系统/light/dark 手动覆盖；类型定义落
 * runtime 层，ui 层 re-export 供设置域消费面——import 方向 ui→runtime 单向）。
 */
export type AppearanceSetting = 'system' | 'light' | 'dark';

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
 * 非秘密设置快照（门卫档/三通知开关/本机别名/语言＋剪贴板/截图/Web 分享/
 * 下载目录/外观五域）——快照模型 settings 面。持久化壳（defaultSettings/
 * parseSettings/SettingsStore）消费此形。五域扩展字段一律可选（存量字面量
 * 构造零破裂）：消费侧 ?? 兜底（boolean→默认档/string→''/数组→[]/
 * appearance→'system'），生产构造面（parseSettings/装配面）产出完整字段。
 */
export interface SettingsSnapshot {
  gate: AccessGate;
  notifyRequest: boolean;
  notifyComplete: boolean;
  notifyFail: boolean;
  alias: string;
  language: 'zh_CN' | 'en_US';
  /** 剪贴板文本收向写回开关（默认 true）。 */
  clipboardTextSync?: boolean;
  /** 剪贴板图片收向写回开关（默认 true）。 */
  clipboardImageSync?: boolean;
  /** 剪贴板写回配对对端指纹（仅该受信任目标的负载自动写回；''=未选择，写回自动化不生效）。 */
  clipboardTarget?: string;
  /** 截图监视开关（默认 false）。 */
  screenshotWatch?: boolean;
  /** 截图自动发送目标指纹（单设备+必须 trusted；''=未选择）。 */
  screenshotTarget?: string;
  /** 截图 glob 排除规则表（零规则=全发，单条 '*'=事实关停；默认 []）。 */
  screenshotRules?: string[];
  /** Web 分享开关（默认 false；监听生命周期=开启期间）。 */
  webShare?: boolean;
  /** Web 分享口令令牌（''=口令关；非空=口令开，链接携 /t/<token>；日志一律脱敏 /t/<redacted>）。 */
  webShareToken?: string;
  /** 停机坪存档目录 URI（DOWNLOAD 模式自带持久化授权；''=未取到待前台确保，沙箱兜底 filesDir/Download/AirLane；探针失效清键自愈）。 */
  publicDownloadUri?: string;
  /** 外观三档（默认 system 跟随系统；消费侧 ?? 'system' 兜底）。 */
  appearance?: AppearanceSetting;
  /** 图库自动保存开关（默认 true；关＝纯下载形态，beginSession 快照入会话）。 */
  galleryAutoSave?: boolean;
  /** 下载副本保留开关（默认 true＝双落；关＝媒体图库成功后后置清理副本，仅入图库）。 */
  galleryKeepDownloadCopy?: boolean;
  /** 图库权限已请求持久标记（默认 false；重启不重弹，权限三态机消费）。 */
  galleryPermissionRequested?: boolean;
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
