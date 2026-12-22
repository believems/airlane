/**
 * 进程内单例总装配（runtime 装配编排层收口）：件全注入——设备侧 EntryAbility/
 * AppHost 组装真实件、host 组装 fake 件，零设备 API 直依。装配链内序：持久态
 * 装载（设置/备注/历史镜像/PIN 预载）→接收协调器（门卫档查询+信任合成）→
 * 出站协调器（executor/入史编排/PIN 弹窗桥/本次 PIN 临时面）→serverStart
 * 会话生命周期三钩注入（decisionResolver+onSessionEstablished+onDeclined，
 * C1 装配闭环）→announcerStart→hub 订阅事件驱动 refresh。
 *
 * history 内存镜像（I6/R5）：saveHistory 同步更新镜像+异步落库，终态摘活跃
 * 表在镜像更新之后——终态瞬间快照不出现「既不在活跃也无历史」空洞；活跃投影
 * 过滤终态机器（接收协调器终态留表容错，投影侧摘除）。
 *
 * refresh 编排（R1/Constraint 15）：hub 事件→脏标记微任务级合并→快照重建
 * （sequence=hub.lastSequence 引擎级单源）→staleSnapshot 守卫迟到丢弃→
 * onSnapshot 分发；peers online 判定消费 PEER_ONLINE_TIMEOUT_MS 单源；
 * heartbeat 10s 周期门进程存活契约。
 *
 * PIN 安全（Constraint 3）：pinGate 桥消费 AssetPinStore 统一内存缓存（不设
 * 第二缓存），PIN 值不入日志/事件/快照；动作面事件 payload 零 PIN 值。
 */
import { IdentitySource } from '../core/identity/IdentitySource';
import { PeerRegistry, PeerRecord } from '../core/discovery/PeerRegistry';
import { EventHub, EventKind, EngineEvent, HEARTBEAT_PERIOD_SECS } from '../core/session/EventHub';
import { OutboundExecutor, OutboundSpec, CancelOutcome } from '../core/transfer/OutboundQueue';
import { IncomingRequest, AuthorizationResult } from '../policy/IncomingTransferHandler';
import { AccessGate } from '../core/security/AccessPolicy';
import { checkReceiverPin, PinCheckInputs } from '../core/security/ReceiverPinGate';
import { PeerPinMemory } from '../core/security/PeerPinMemory';
import { HistoryEntryRecord, pruneRecent, HISTORY_LIMIT_PER_DIRECTION } from '../core/history/HistoryPrune';
import { DeviceInfo, makeOwnDeviceInfo, deviceInfoFromJson, TRANSFER_PORT } from '../core/discovery/DeviceInfo';
import { fingerprintsMatch } from '../core/identity/Fingerprint';
import { TransferMachine, isTerminalSessionState } from '../core/session/TransferMachine';
import { isRetryableFailure } from '../core/session/RetrySpec';
import { ReceiveCoordinator, ReceiveDeps } from './ReceiveCoordinator';
import { OutboundCoordinator, OutboundDeps, SessionPinSlot, PinPromptOutcome } from './OutboundCoordinator';
import { HistoryStore } from '../store/HistoryStore';
import { PeerStore } from '../store/PeerStore';
import { SettingsStore, defaultSettings } from '../store/SettingsStore';
import { AssetPinStore } from '../store/AssetPinStore';
import { PeerNote } from '../store/StoreSchema';
import { AppSnapshot, PeerView, TransferView, BatchView, SettingsSnapshot, mergeSnapshot,
  staleSnapshot, transferViewFromMachine, PEER_ONLINE_TIMEOUT_MS } from './Snapshot';
import { ExchangeOutcome } from '../netstack/TlsOutboundClient';

/** 决策桥签名单源（服务器/装配/协调器三处共用，与 pendingDecision 前两参同形）。 */
export type DecisionResolver = (sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>;

/** 引擎状态：error 携 runtimeError（组播 bind 失败容错不崩，S01 空态+引擎错误行）。 */
export type RuntimeStatus = 'idle' | 'running' | 'error';

/**
 * 引擎件注入面：identity 就绪由装配侧先行装载；announcerStart/serverStart
 * 闭包承载设备侧真实启动（serverStart 三钩由本装配注入）；executor/registry/
 * hub/三库/pinStore/sessionPin 全注入（host fake 同形可观测）。
 */
export interface EngineParts {
  identity: IdentitySource;
  announcerStart: () => Promise<void>;
  serverStart: (decisionResolver: DecisionResolver,
    onSessionEstablished: (sessionId: string, request: IncomingRequest) => void,
    onDeclined: (request: IncomingRequest, reason: string) => void) => Promise<void>;
  executor: OutboundExecutor;
  registry: PeerRegistry;
  hub: EventHub;
  history: HistoryStore;
  notes: PeerStore;
  settings: SettingsStore;
  pinStore: AssetPinStore;
  sessionPin: SessionPinSlot;
}

/** UI 决策桥（半模态/对话框异步面；60s 决策超时唯一协议源在服务器 awaitDecisionOutcome）。 */
export interface EngineHooks {
  incomingDecide: (request: IncomingRequest) => Promise<boolean | null>;
  pinPrompt: (targetAlias: string, targetFingerprint: string) => Promise<PinPromptOutcome | null>;
}

/** 手动添加单播 register 探测结果（异步网络动作，I9 与同步动作面分类）。 */
export interface ManualPeerOutcome {
  ok: boolean;
  errorText: string;
}

/** HTTP 响应体提取（头体分隔单源，register 探测响应解析消费）。 */
function responseBodyOf(responseText: string): string {
  const headerEnd: number = responseText.indexOf('\r\n\r\n');
  return headerEnd >= 0 ? responseText.substring(headerEnd + 4) : '';
}

export class EngineRuntime {
  private parts: EngineParts;
  private hooks: EngineHooks;
  private clock: () => number;
  private statusValue: RuntimeStatus = 'idle';
  private runtimeError: string = '';
  private settingsValue: SettingsSnapshot = defaultSettings();
  private notesMirror: Map<string, PeerNote> = new Map();
  private historyMirror: HistoryEntryRecord[] = [];
  private incomingSessions: Map<string, IncomingRequest> = new Map();
  private outgoingSpecs: Map<string, OutboundSpec> = new Map();
  private receiveCoordinator: ReceiveCoordinator | null = null;
  private outboundCoordinator: OutboundCoordinator | null = null;
  private snapshotHandlers: ((snapshot: AppSnapshot) => void)[] = [];
  private retiredHandlers: ((sessionId: string) => void)[] = [];
  private lastDispatched: AppSnapshot | null = null;
  private refreshScheduled: boolean = false;
  private hubHandler: (event: EngineEvent) => void;
  private heartbeatTimer: number = -1;
  private stagingRootValue: string = 'Download/AirLane';
  private registerProbe: ((address: string, port: number, own: DeviceInfo,
    expectedFingerprint: string) => Promise<ExchangeOutcome>) | null = null;

  constructor(parts: EngineParts, hooks: EngineHooks, clock: (() => number) | null) {
    this.parts = parts;
    this.hooks = hooks;
    this.clock = clock !== null ? clock : (): number => Date.now();
    this.hubHandler = (event: EngineEvent): void => {
      this.scheduleRefresh();
    };
  }

  /**
   * 装配启动：持久态装载→协调器装配→网络件双钩启动→事件订阅+心跳周期。
   * 网络件失败容错为 error 态（不崩，快照仍可用）；重复 start 幂等。
   */
  async start(): Promise<void> {
    if (this.statusValue !== 'idle') {
      return;
    }
    try {
      await this.loadPersistentState();
      this.assembleCoordinators();
      await this.startNetworkParts();
    } catch (err) {
      this.failStart((err as Error).message);
    }
    this.parts.hub.subscribe(this.hubHandler);
    this.heartbeatTimer = setInterval((): void => {
      this.heartbeatTick();
    }, HEARTBEAT_PERIOD_SECS * 1000);
    this.statusValue = this.runtimeError === '' ? 'running' : 'error';
  }

  /** 运行收尾：心跳周期清除+事件退订（进程存活契约）。 */
  stop(): void {
    if (this.heartbeatTimer >= 0) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
    this.parts.hub.unsubscribe(this.hubHandler);
    this.statusValue = 'idle';
  }

  status(): RuntimeStatus {
    return this.statusValue;
  }

  /**
   * 全量快照重建（UI 单请求数据面）：sequence=hub.lastSequence 引擎级单源；
   * 活跃投影过滤终态机器；history/settings 取内存镜像（同步真值面）。
   */
  getSnapshot(): AppSnapshot {
    return mergeSnapshot(this.parts.hub.lastSequence(), this.peerViews(), this.activeViews(),
      this.currentBatch(), this.historyMirror, this.settingsValue, this.runtimeError);
  }

  onSnapshot(handler: (snapshot: AppSnapshot) => void): void {
    this.snapshotHandlers.push(handler);
  }

  /**
   * 会话终态退役订阅（进程级内存清理一体化联动钩子）：活跃投影摘除终态会话时
   * 逐 sessionId 通知——接收协调器会话条目/出站规格索引/全终态批次同步清理，
   * 装配侧（AppHost）据此清 savedRefs/incomingRequests。通知在终态入史镜像
   * 同步之后（R5 无空洞）；重试会话活跃期不通知（投影承接不断档）。
   */
  onSessionRetired(handler: (sessionId: string) => void): void {
    this.retiredHandlers.push(handler);
  }

  /** 接收协调器暴露面（装配侧 serverStart 闭包注入 handler 参数消费）。 */
  receiveHandler(): ReceiveCoordinator | null {
    return this.receiveCoordinator;
  }

  /** 出站协调器暴露面（装配侧 onUploadProgress 桥与 readFileChunk 数据源查询消费）。 */
  outboundHandler(): OutboundCoordinator | null {
    return this.outboundCoordinator;
  }

  /**
   * 接收 PIN 门桥（server pinGate 同步契约）：消费 AssetPinStore 统一内存
   * 缓存（ownPin 写后即时生效，不设第二缓存）；未设置恒放行快路径，启用以
   * 缓存值同步比对（checkReceiverPin 三分支单源）。
   */
  pinGate(submittedPin: string | null): boolean {
    const stored: string | null = this.parts.pinStore.ownPin();
    const inputs: PinCheckInputs = {
      pinEnabled: stored !== null && stored !== '',
      storedPin: stored,
      submittedPin: submittedPin
    };
    return checkReceiverPin(inputs);
  }

  /** 心跳周期门驱动（10s 进程存活契约；假时钟可推验）。 */
  heartbeatTick(): void {
    this.parts.hub.heartbeatTick(this.clock());
  }

  /** 落盘根注入（装配侧供给沙箱绝对路径；默认相对根为 MVP 钉值目录）。 */
  setStagingRoot(root: string): void {
    this.stagingRootValue = root;
  }

  /** 手动添加 register 探测注入（设备侧=TlsOutboundClient.register，host fake）。 */
  setRegisterProbe(probe: (address: string, port: number, own: DeviceInfo,
    expectedFingerprint: string) => Promise<ExchangeOutcome>): void {
    this.registerProbe = probe;
  }

  /** 单台出站：fileId→数据源映射随 spec 全程携带（I5），登记投影规格索引。 */
  sendOutbound(spec: OutboundSpec, fileSources: Record<string, string>): string {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return '';
    }
    const sessionId: string = coordinator.enqueueOutbound(spec, fileSources);
    this.outgoingSpecs.set(sessionId, spec);
    return sessionId;
  }

  /** 群发：逐台入队同批归组，共享 fileSources 映射。 */
  sendBatch(specs: OutboundSpec[], fileSources: Record<string, string>): string[] {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return [];
    }
    const ids: string[] = coordinator.enqueueBatch(specs, fileSources);
    for (let i = 0; i < ids.length; i++) {
      this.outgoingSpecs.set(ids[i], specs[i]);
    }
    return ids;
  }

  cancelOutbound(sessionId: string): CancelOutcome {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      const rejected: CancelOutcome = { removedFromQueue: false, sentRemoteCancel: false };
      return rejected;
    }
    return coordinator.cancelOutbound(sessionId);
  }

  /** 重试：新会话继承原 spec 投影索引（原 spec+fileSources 由协调器重入队）。 */
  retryOutbound(sessionId: string): string | null {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return null;
    }
    const newId: string | null = coordinator.retryOutbound(sessionId);
    if (newId !== null) {
      const spec: OutboundSpec | undefined = this.outgoingSpecs.get(sessionId);
      if (spec !== undefined) {
        this.outgoingSpecs.set(newId, spec);
      }
    }
    return newId;
  }

  /**
   * 历史失败行重试可达性查询（S02 重试钮使能判定源）：仅出站失败且失败码可重试
   * 的记录参与匹配；规格表为进程内存面（重启表空→null，重试钮禁用如实呈现）。
   * 返回可重试会话 id（null=无规格）；重试消费经 retryOutbound。
   */
  retrySessionForHistory(record: HistoryEntryRecord): string | null {
    if (record.direction !== 'outgoing' || record.terminalState !== 'failed' ||
      !isRetryableFailure(record.reason)) {
      return null;
    }
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return null;
    }
    return coordinator.retrySessionFor(record.peerFingerprint, record.fileName, record.reason);
  }

  setGate(gate: AccessGate): void {
    this.settingsValue.gate = gate;
    this.persistSettings();
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:gate');
  }

  setTrusted(fingerprint: string, trusted: boolean): void {
    this.parts.registry.setTrusted(fingerprint, trusted);
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:trusted`);
  }

  setFavorite(fingerprint: string, favorite: boolean): void {
    this.parts.registry.setFavorite(fingerprint, favorite);
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:favorite`);
  }

  /** 备注持久：镜像同步更新+异步落库（快照 noteAlias/manual 位即时联动）。 */
  upsertNote(note: PeerNote): void {
    this.notesMirror.set(note.fingerprint, note);
    this.parts.notes.upsertNote(note).catch((): void => {
      // 落库异常静默兜底（镜像真值面已生效）
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${note.fingerprint}:note`);
  }

  removeManual(fingerprint: string): void {
    this.notesMirror.delete(fingerprint);
    this.parts.notes.removeNote(fingerprint).catch((): void => {
      // 落库异常静默兜底
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:removed`);
  }

  saveSettings(snapshot: SettingsSnapshot): void {
    this.settingsValue = snapshot;
    this.persistSettings();
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:settings');
  }

  /** 本机 PIN 写：统一缓存即时刷新（storeOwnPin 同步段更新缓存），值不入事件。 */
  saveOwnPin(pin: string): void {
    this.parts.pinStore.storeOwnPin(pin).catch((): void => {
      // 落库异常静默兜底（缓存真值面已生效）
    });
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:ownpin');
  }

  deleteOwnPin(): void {
    this.parts.pinStore.deleteOwnPin().catch((): void => {
      // 落库异常静默兜底
    });
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:ownpin');
  }

  /** 方向化清空：镜像同步过滤+异步落库删除（仅当前方向）。 */
  clearHistory(direction: 'incoming' | 'outgoing'): void {
    this.historyMirror = this.historyMirror.filter(
      (record: HistoryEntryRecord): boolean => record.direction !== direction);
    this.parts.history.deleteEntries(direction).catch((): void => {
      // 落库异常静默兜底
    });
    this.parts.hub.emit(EventKind.HISTORY_CHANGED, `history:cleared:${direction}`);
  }

  deletePeerPin(fingerprint: string): void {
    this.parts.pinStore.delete(fingerprint);
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, `config:peerpin:${fingerprint}`);
  }

  /** 已记住 PIN 的对端指纹全集（S03 信任行右值/S09 记忆组/S08 已记住态判定源；值不暴露）。 */
  listPinnedFingerprints(): string[] {
    return this.parts.pinStore.listFingerprints();
  }

  listPeers(): PeerView[] {
    return this.peerViews();
  }

  /**
   * 手动添加（异步网络动作，I9 单独归类）：单播 register 探测——D7 完整指纹
   * expectedFp 自比断连（E2 单档不破，探测链内失配即断开不发送）；成功→
   * registry upsert+manual note 入库；失败→错误呈现不入库。
   */
  async addManualPeer(address: string, port: number, fingerprint: string): Promise<ManualPeerOutcome> {
    const probe: ((address: string, port: number, own: DeviceInfo,
      expectedFingerprint: string) => Promise<ExchangeOutcome>) | null = this.registerProbe;
    if (probe === null) {
      const unavailable: ManualPeerOutcome = { ok: false, errorText: 'register_probe_unavailable' };
      return unavailable;
    }
    const own: DeviceInfo = makeOwnDeviceInfo(this.parts.identity.fingerprintHex, '', false,
      this.settingsValue.alias, TRANSFER_PORT);
    let outcome: ExchangeOutcome;
    try {
      outcome = await probe(address, port, own, fingerprint);
    } catch (err) {
      const failed: ManualPeerOutcome = { ok: false, errorText: (err as Error).message };
      return failed;
    }
    if (!outcome.ok || outcome.statusCode !== 200 || !outcome.fingerprintMatches) {
      const reason: string = outcome.errorText !== '' ? outcome.errorText : `HTTP ${outcome.statusCode}`;
      const failed: ManualPeerOutcome = { ok: false, errorText: reason };
      return failed;
    }
    const info: DeviceInfo | null = deviceInfoFromJson(responseBodyOf(outcome.responseText));
    if (info === null || !fingerprintsMatch(info.fingerprint, fingerprint)) {
      const invalid: ManualPeerOutcome = { ok: false, errorText: 'invalid_register_response' };
      return invalid;
    }
    this.parts.registry.upsert(info, address);
    const note: PeerNote = { fingerprint: fingerprint, noteAlias: null, manual: true, address: address, port: port };
    this.notesMirror.set(fingerprint, note);
    this.parts.notes.upsertNote(note).catch((): void => {
      // 落库异常静默兜底（镜像真值面已生效）
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:manual`);
    const ok: ManualPeerOutcome = { ok: true, errorText: '' };
    return ok;
  }

  /** 持久态装载：设置/备注镜像/历史两方向镜像/PIN 预载（启动一次性）。 */
  private async loadPersistentState(): Promise<void> {
    this.settingsValue = await this.parts.settings.load();
    const notes: PeerNote[] = await this.parts.notes.queryNotes();
    for (const note of notes) {
      this.notesMirror.set(note.fingerprint, note);
    }
    const incoming: HistoryEntryRecord[] = await this.parts.history.queryRecent('incoming', HISTORY_LIMIT_PER_DIRECTION);
    const outgoing: HistoryEntryRecord[] = await this.parts.history.queryRecent('outgoing', HISTORY_LIMIT_PER_DIRECTION);
    this.historyMirror = incoming.concat(outgoing);
    await this.parts.pinStore.preload();
  }

  /** 协调器装配：门卫档查询+信任合成/入史编排/PIN 弹窗桥直通/临时面共享。 */
  private assembleCoordinators(): void {
    const receiveDeps: ReceiveDeps = {
      gate: (): AccessGate => this.settingsValue.gate,
      stagingRoot: (): string => this.stagingRootValue,
      saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => this.saveHistory(entries),
      onEngineEvent: (payload: string): void => {
        // 机器事件文法进度前缀单源映射引擎事件种（会话级序号不透传）
        const kind: EventKind = payload.startsWith('progress:') ?
          EventKind.TRANSFER_PROGRESS : EventKind.TRANSFER_CHANGED;
        this.parts.hub.emit(kind, payload);
      }
    };
    this.receiveCoordinator = new ReceiveCoordinator(receiveDeps, this.clock);
    this.receiveCoordinator.setTrustedLookup((fingerprint: string): boolean =>
      this.parts.registry.isTrusted(fingerprint));
    const outboundDeps: OutboundDeps = {
      hub: this.parts.hub,
      pinMemory: new PeerPinMemory(this.parts.pinStore),
      sessionPin: this.parts.sessionPin,
      saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => this.saveHistory(entries),
      pinPrompt: this.hooks.pinPrompt,
      clock: this.clock
    };
    this.outboundCoordinator = new OutboundCoordinator(this.parts.executor, outboundDeps);
    // 活跃投影索引承接收编内部入队（401 自动重试新会话不经装配动作面）
    this.outboundCoordinator.setEnrollObserver((sessionId: string, spec: OutboundSpec): void => {
      this.outgoingSpecs.set(sessionId, spec);
    });
  }

  /**
   * 网络件启动（C1 装配闭环）：serverStart 三钩注入——decisionResolver 桥接
   * pendingDecision（UI 决策桥直通），onSessionEstablished 桥接 beginSession
   * （机器登记唯一入口，引擎侧会话索引同步登记供活跃投影），onDeclined 桥接
   * recordDeclined（拒绝/决策超时纯历史，镜像同步入史无活跃机器）。失败容错不崩。
   */
  private async startNetworkParts(): Promise<void> {
    const resolver: DecisionResolver = (sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> => {
      const coordinator: ReceiveCoordinator | null = this.receiveCoordinator;
      if (coordinator === null) {
        return Promise.resolve(null);
      }
      return coordinator.pendingDecision(sessionId, request, this.hooks.incomingDecide);
    };
    const established: (sessionId: string, request: IncomingRequest) => void =
      (sessionId: string, request: IncomingRequest): void => {
        this.incomingSessions.set(sessionId, request);
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinator;
        if (coordinator !== null) {
          coordinator.beginSession(sessionId, request);
        }
      };
    const declined: (request: IncomingRequest, reason: string) => void =
      (request: IncomingRequest, reason: string): void => {
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinator;
        if (coordinator !== null) {
          coordinator.recordDeclined(request, reason);
        }
      };
    try {
      await this.parts.serverStart(resolver, established, declined);
    } catch (err) {
      this.failStart((err as Error).message);
    }
    try {
      await this.parts.announcerStart();
    } catch (err) {
      this.failStart((err as Error).message);
    }
  }

  /**
   * 入史编排单源（注入两协调器）：同步更新镜像+剪枝→history_changed 事件→
   * 异步落库。终态摘活跃表在镜像更新之后（R5：终态瞬间快照无空洞）。
   */
  private saveHistory(entries: HistoryEntryRecord[]): Promise<void> {
    for (const entry of entries) {
      this.historyMirror.push(entry);
    }
    this.historyMirror = pruneRecent(this.historyMirror, HISTORY_LIMIT_PER_DIRECTION);
    this.parts.hub.emit(EventKind.HISTORY_CHANGED, 'history:appended');
    return this.parts.history.insertEntries(entries).catch((): void => {
      // 落库异常静默兜底（镜像真值面已更新）
    });
  }

  /** 设备投影：registry 快照+备注镜像合成，online 阈值单源判定。 */
  private peerViews(): PeerView[] {
    const now: number = this.clock();
    const views: PeerView[] = [];
    const records: PeerRecord[] = this.parts.registry.snapshot();
    for (const record of records) {
      const note: PeerNote | undefined = this.notesMirror.get(record.info.fingerprint);
      const view: PeerView = {
        fingerprint: record.info.fingerprint,
        alias: record.info.alias,
        noteAlias: note !== undefined ? note.noteAlias : null,
        deviceModel: record.info.deviceModel,
        deviceType: record.info.deviceType,
        address: record.address,
        port: record.info.port,
        online: now - record.lastSeenMs <= PEER_ONLINE_TIMEOUT_MS,
        trusted: record.trusted,
        favorite: record.favorite,
        lastSeenMs: record.lastSeenMs,
        manual: note !== undefined ? note.manual : false
      };
      views.push(view);
    }
    return views;
  }

  /**
   * 活跃传输投影：接收侧引擎会话索引（request 原文供 fileIds/对端身份）+
   * 出站侧规格索引；终态机器过滤，接收终态会话摘索引（镜像已先行同步更新）。
   * 进程级内存清理一体化联动钩子：摘索引同时释放接收协调器终态会话条目、出站
   * 规格索引与全终态批次，并逐 sessionId 退役通知装配侧（savedRefs/incomingRequests）
   * ——清理在终态入史镜像同步之后（R5 无空洞），重试会话活跃期不清（投影承接不断档）。
   */
  private activeViews(): TransferView[] {
    const views: TransferView[] = [];
    const retired: string[] = [];
    const receiver: ReceiveCoordinator | null = this.receiveCoordinator;
    if (receiver !== null) {
      const terminal: string[] = [];
      this.incomingSessions.forEach((request: IncomingRequest, sessionId: string): void => {
        const machine: TransferMachine | null = receiver.machineOf(sessionId);
        if (machine === null || isTerminalSessionState(machine.sessionState())) {
          terminal.push(sessionId);
          return;
        }
        const fileIds: string[] = [];
        for (const file of request.files) {
          fileIds.push(file.id);
        }
        views.push(transferViewFromMachine(sessionId, 'incoming', request.sender.alias,
          request.sender.fingerprint, fileIds, machine));
      });
      for (const sessionId of terminal) {
        this.incomingSessions.delete(sessionId);
        receiver.releaseSession(sessionId);
        retired.push(sessionId);
      }
    }
    const sender: OutboundCoordinator | null = this.outboundCoordinator;
    if (sender !== null) {
      const terminalOut: string[] = [];
      this.outgoingSpecs.forEach((spec: OutboundSpec, sessionId: string): void => {
        const machine: TransferMachine | null = sender.machineOf(sessionId);
        if (machine === null || isTerminalSessionState(machine.sessionState())) {
          terminalOut.push(sessionId);
          return;
        }
        const fileIds: string[] = [];
        for (const file of spec.files) {
          fileIds.push(file.id);
        }
        views.push(transferViewFromMachine(sessionId, 'outgoing', spec.targetAlias,
          spec.targetFingerprint, fileIds, machine));
      });
      for (const sessionId of terminalOut) {
        this.outgoingSpecs.delete(sessionId);
        retired.push(sessionId);
      }
      sender.pruneTerminalBatches();
    }
    for (const sessionId of retired) {
      this.notifyRetired(sessionId);
    }
    return views;
  }

  /** 退役通知分发（订阅者快照切片遍历，回调异常不炸投影路径）。 */
  private notifyRetired(sessionId: string): void {
    const handlers: ((sessionId: string) => void)[] = this.retiredHandlers.slice();
    for (const handler of handlers) {
      handler(sessionId);
    }
  }

  /** 最新批次视图（最近入队批；无批 null）。 */
  private currentBatch(): BatchView | null {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return null;
    }
    const views: BatchView[] = coordinator.batchViews();
    return views.length > 0 ? views[views.length - 1] : null;
  }

  /** 脏标记微任务级合并：同 tick 多事件恰一次 refresh。 */
  private scheduleRefresh(): void {
    if (this.refreshScheduled) {
      return;
    }
    this.refreshScheduled = true;
    Promise.resolve().then((): void => {
      this.refreshScheduled = false;
      this.refresh();
    });
  }

  /** refresh 收尾（R1）：staleSnapshot 守卫迟到丢弃，新快照分发订阅者。 */
  private refresh(): void {
    const snapshot: AppSnapshot = this.getSnapshot();
    const applied: AppSnapshot | null = this.lastDispatched;
    if (applied !== null && staleSnapshot(applied, snapshot)) {
      return;
    }
    this.lastDispatched = snapshot;
    const handlers: ((snapshot: AppSnapshot) => void)[] = this.snapshotHandlers.slice();
    for (const handler of handlers) {
      handler(snapshot);
    }
  }

  private failStart(message: string): void {
    this.runtimeError = this.runtimeError === '' ? message : `${this.runtimeError}; ${message}`;
  }

  private persistSettings(): void {
    this.parts.settings.save(this.settingsValue).catch((): void => {
      // 落库异常静默兜底（内存真值面已生效）
    });
  }
}