/**
 * 接收策略生产实现（IncomingTransferHandler 装配）：门卫四档授权（拒收事件源）
 * +M5 决策流转发（超时单源在服务器）+会话登记与懒迁移数据链+终态容错入史编排
 * +拒绝/决策超时纯历史（recordDeclined，无会话机器）。
 * 零设备 API 直依——门卫档/落盘根/入史/引擎事件全经 ReceiveDeps 注入，host 可验。
 */
import { IncomingTransferHandler, IncomingRequest, AuthorizationResult, AuthorizationDecision,
  AcceptedFile, SavedFileSummary } from '../policy/IncomingTransferHandler';
import { AccessGate, AccessDecision, evaluateAccess } from '../core/security/AccessPolicy';
import { TransferMachine, TransferSessionState, TransferEventKind,
  isTerminalSessionState } from '../core/session/TransferMachine';
import { generateToken } from '../core/transfer/ProtocolMessages';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { historyEntriesFromIncoming, historyEntriesFromIncomingFailure } from './HistoryRecorder';
import { GallerySessionSnapshot } from './GallerySavePlan';

/**
 * 接收协调器依赖注入面：设置门卫档与落盘根经回调查询（快照一致性由事件驱动），
 * saveHistory 入史编排（引擎侧同步镜像+异步落库），onEngineEvent 引擎事件桥，
 * clipboardSink 剪贴板收向写回钩子＋gallerySink 图库落地钩子（可选——null/缺省=零行为
 * 兼容既有语义），gallerySettings 两开关现势 getter（beginSession 快照数据源）。
 */
export interface ReceiveDeps {
  gate: () => AccessGate;
  stagingRoot: () => string;
  saveHistory: (entries: HistoryEntryRecord[]) => Promise<void>;
  onEngineEvent: (payload: string) => void;
  /** 剪贴板写回钩子：onCompleted 入史编排后 fire-and-forget 调用（异常吞，不阻断终态收尾）；携 sessionId 供计数闸落定报告。 */
  clipboardSink?: ((request: IncomingRequest, saved: SavedFileSummary[], sessionId: string) => void) | null;
  /** 图库落地钩子：clipboardSink 同构并列第二 sink（fire-and-forget 异常吞）；携会话快照消费。 */
  gallerySink?: ((request: IncomingRequest, saved: SavedFileSummary[], sessionId: string,
    snapshot: GallerySessionSnapshot | null) => void) | null;
  /** 图库两开关现势 getter（beginSession 快照入会话，在途不受中途切换）。 */
  gallerySettings?: (() => GallerySessionSnapshot) | null;
  /** 会话终态直发退役钩（可选——缺省 null=退役仍由快照投影扫描承载）：
   *  终态机收尾+入史镜像同步后即调（退役脱离 refresh 驱动），实现侧幂等。 */
  onSessionTerminal?: ((sessionId: string) => void) | null;
}

interface IncomingSession {
  machine: TransferMachine;
  request: IncomingRequest;
  gallerySnapshot: GallerySessionSnapshot | null;
}

export class ReceiveCoordinator implements IncomingTransferHandler {
  private deps: ReceiveDeps;
  private clock: () => number;
  private sessions: Map<string, IncomingSession> = new Map();
  private trustedLookup: (fingerprint: string) => boolean = (): boolean => false;

  constructor(deps: ReceiveDeps, clock: (() => number) | null) {
    this.deps = deps;
    this.clock = clock !== null ? clock : (): number => Date.now();
  }

  /**
   * 门卫四档授权：REJECT 发拒收事件（RejectBubble 触发链唯一事件源，文法恰两段
   * `reject:<fingerprint>`——authorize 签名仅持 request 无 sessionId，事件零会话段
   * 零 PIN，每请求恰一次，UI 侧按指纹去重）；ALLOW 全文件逐文件 token；
   * AWAIT_DECISION 进待确认（决策流由 pendingDecision 承接）。
   */
  authorize(request: IncomingRequest): AuthorizationResult {
    const trusted: boolean = this.trustedLookup(request.sender.fingerprint);
    const decision: AccessDecision = evaluateAccess(this.deps.gate(), trusted);
    if (decision === AccessDecision.REJECT) {
      this.deps.onEngineEvent(`reject:${request.sender.fingerprint}`);
      const rejected: AuthorizationResult = {
        decision: AuthorizationDecision.REJECT,
        acceptedFiles: []
      };
      return rejected;
    }
    if (decision === AccessDecision.ALLOW) {
      const accepted: AuthorizationResult = {
        decision: AuthorizationDecision.ACCEPT,
        acceptedFiles: this.acceptAllFiles(request)
      };
      return accepted;
    }
    const awaiting: AuthorizationResult = {
      decision: AuthorizationDecision.AWAIT_DECISION,
      acceptedFiles: []
    };
    return awaiting;
  }

  /** 信任查询注入（引擎侧接 PeerRegistry.isTrusted+PeerStore 合成）。 */
  setTrustedLookup(lookup: (fingerprint: string) => boolean): void {
    this.trustedLookup = lookup;
  }

  /**
   * M5 决策流转发（与服务器 DecisionResolver 同形桥接）：仅转发 decide，零自设
   * 超时（60s 决策超时唯一源=服务器 awaitDecisionOutcome）；不构造机器不消费
   * enteredAwaitingAtMs（机器登记唯一经 beginSession，超时计时锚唯一为服务器 race
   * 起点——两语义分离）。decide true→ACCEPT 全 token／false→REJECT 空集／null→null
   * （declined 语义）／挂起即挂起（由服务器 race 收尾）。
   */
  async pendingDecision(sessionId: string, request: IncomingRequest,
    decide: (request: IncomingRequest) => Promise<boolean | null>): Promise<AuthorizationResult | null> {
    const outcome: boolean | null = await decide(request);
    if (outcome === null) {
      return null;
    }
    if (outcome === true) {
      const accepted: AuthorizationResult = {
        decision: AuthorizationDecision.ACCEPT,
        acceptedFiles: this.acceptAllFiles(request)
      };
      return accepted;
    }
    const rejected: AuthorizationResult = {
      decision: AuthorizationDecision.REJECT,
      acceptedFiles: []
    };
    return rejected;
  }

  /**
   * 机器登记唯一入口（S06 数据链唯一登记点）：构造 TransferMachine+transition(QUEUED)
   * （AWAITING→QUEUED 合法边）+addFile 逐项。由服务器 onSessionEstablished 驱动
   * （即时放行与决策完成两路径均经此）。机器事件经 onEngineEvent 桥接引擎级重编号，
   * 会话级序号不透传 UI。
   */
  beginSession(sessionId: string, request: IncomingRequest): void {
    const machine: TransferMachine = new TransferMachine(sessionId,
      (kind: TransferEventKind, sequence: number, payload: string): void => {
        this.deps.onEngineEvent(payload);
      }, this.clock);
    machine.transition(TransferSessionState.QUEUED);
    for (const file of request.files) {
      machine.addFile(file.id, file.fileName);
    }
    const settingsGetter: (() => GallerySessionSnapshot) | null = this.deps.gallerySettings ?? null;
    const gallerySnapshot: GallerySessionSnapshot | null = settingsGetter !== null ? settingsGetter() : null;
    const session: IncomingSession = { machine: machine, request: request, gallerySnapshot: gallerySnapshot };
    this.sessions.set(sessionId, session);
  }

  /**
   * 落盘目录单源：返回 stagingRoot() 目录，不拼文件名不分子目录——fileName 由
   * 服务器消费方传入 Staging 编排拼接+冲突重命名（目录消费契约）；剪贴板形态
   * 文件（clipboard.txt/clipboard.png 等）按普通文件落盘，写回剪贴板判定与
   * 抑制门归剪贴板功能域。
   */
  stagingPath(request: IncomingRequest, fileId: string): string {
    return this.deps.stagingRoot();
  }

  /**
   * 进度驱动：机器懒迁移至 TRANSFERRING（QUEUED→PREPARING→TRANSFERRING 顺流两跳，
   * 已 TRANSFERRING 直用，PAUSED→TRANSFERRING 恢复）→setFileProgress（进度事件经
   * 机器回调入引擎）。未知/已终态 sessionId 静默 no-op（C2 容错）。
   */
  onProgress(sessionId: string, fileId: string, progressPercent: number): void {
    const session: IncomingSession | undefined = this.sessions.get(sessionId);
    if (session === undefined) {
      return;
    }
    const machine: TransferMachine = session.machine;
    if (isTerminalSessionState(machine.sessionState())) {
      return;
    }
    this.driveToTransferring(machine);
    machine.setFileProgress(fileId, progressPercent);
  }

  /**
   * 完成收尾：finishCompleted+逐 saved 文件入史+剪贴板写回钩子。未知/已终态
   * 静默 no-op（C2）。入史先行后挂 sink（R5 时序锚：镜像同步更新先于写回编排，
   * sink fire-and-forget 异常吞不阻断终态收尾）；终态直发退役（onSessionTerminal，
   * 镜像同步后即调——退役脱离 refresh 驱动）。
   */
  onCompleted(sessionId: string, saved: SavedFileSummary[]): void {
    const session: IncomingSession | undefined = this.sessions.get(sessionId);
    if (session === undefined) {
      return;
    }
    const machine: TransferMachine = session.machine;
    if (isTerminalSessionState(machine.sessionState())) {
      return;
    }
    this.driveToTransferring(machine);
    machine.finishCompleted();
    const entries: HistoryEntryRecord[] = historyEntriesFromIncoming(session.request, saved, this.clock());
    this.recordHistory(entries);
    this.notifySessionTerminal(sessionId);
    const sink: ((request: IncomingRequest, saved: SavedFileSummary[], sessionId: string) => void) |
      null = this.deps.clipboardSink ?? null;
    if (sink !== null) {
      try {
        sink(session.request, saved, sessionId);
      } catch (err) {
        // 写回钩子异常静默兜底——终态收尾与入史不受阻断
      }
    }
    const gallery: ((request: IncomingRequest, saved: SavedFileSummary[], sessionId: string,
      snapshot: GallerySessionSnapshot | null) => void) | null = this.deps.gallerySink ?? null;
    if (gallery !== null) {
      try {
        gallery(session.request, saved, sessionId, session.gallerySnapshot);
      } catch (err) {
        // 图库钩子异常静默兜底——终态收尾与入史不受阻断（clipboardSink 同构）
      }
    }
  }

  /**
   * 失败收尾：finishFailed+reason 透传入史。未知/已终态静默 no-op（C2）。
   * 终态直发退役（镜像同步后即调）。
   */
  onFailed(sessionId: string, reason: string): void {
    const session: IncomingSession | undefined = this.sessions.get(sessionId);
    if (session === undefined) {
      return;
    }
    const machine: TransferMachine = session.machine;
    if (isTerminalSessionState(machine.sessionState())) {
      return;
    }
    machine.finishFailed(reason);
    const entries: HistoryEntryRecord[] = historyEntriesFromIncomingFailure(session.request, reason, this.clock());
    this.recordHistory(entries);
    this.notifySessionTerminal(sessionId);
  }

  /**
   * 取消收尾：finishCancelled+入史。未知/已终态静默 no-op（C2）。
   * 终态直发退役（镜像同步后即调）。
   */
  onCancelled(sessionId: string): void {
    const session: IncomingSession | undefined = this.sessions.get(sessionId);
    if (session === undefined) {
      return;
    }
    const machine: TransferMachine = session.machine;
    if (isTerminalSessionState(machine.sessionState())) {
      return;
    }
    machine.finishCancelled();
    const entries: HistoryEntryRecord[] = historyEntriesFromIncomingFailure(session.request, 'cancelled', this.clock());
    this.recordHistory(entries);
    this.notifySessionTerminal(sessionId);
  }

  /** 终态直发退役（钩未注入静默跳过；异常吞不阻断终态收尾路径）。 */
  private notifySessionTerminal(sessionId: string): void {
    const terminal = this.deps.onSessionTerminal ?? null;
    if (terminal === null) {
      return;
    }
    try {
      terminal(sessionId);
    } catch (err) {
      // 退役钩异常静默兜底（快照投影扫描兜底承载）
    }
  }

  /**
   * 拒绝/决策超时纯历史入史（服务器 onDeclined 出口消费）：门卫拒/用户拒绝
   * reason=declined、决策超时 reason=decision_timeout，逐 request.files 一条
   * declined 终态。不建机器不登记会话（拒绝无活跃传输，无 R5 空洞面），
   * 与 N1 拒收事件并存（authorize 事件源独立，入史为额外编排）。
   */
  recordDeclined(request: IncomingRequest, reason: string): void {
    const entries: HistoryEntryRecord[] = historyEntriesFromIncomingFailure(request, reason, this.clock());
    this.recordHistory(entries);
  }

  /** 快照投影消费：会话机器查询（未知会话 null）。 */
  machineOf(sessionId: string): TransferMachine | null {
    const session: IncomingSession | undefined = this.sessions.get(sessionId);
    return session === undefined ? null : session.machine;
  }

  /**
   * 终态会话内存释放（引擎投影清理联动钩子消费）：仅终态条目可清——活跃会话
   * 恒保留（重试/在途投影不断档）；释放后迟到回调走未知会话静默 no-op（C2）。
   * 清理时机由装配侧保证在终态入史镜像同步之后（R5 无空洞）。
   */
  releaseSession(sessionId: string): void {
    const session: IncomingSession | undefined = this.sessions.get(sessionId);
    if (session === undefined || !isTerminalSessionState(session.machine.sessionState())) {
      return;
    }
    this.sessions.delete(sessionId);
  }

  private acceptAllFiles(request: IncomingRequest): AcceptedFile[] {
    const accepted: AcceptedFile[] = [];
    for (const file of request.files) {
      const entry: AcceptedFile = { fileId: file.id, token: generateToken() };
      accepted.push(entry);
    }
    return accepted;
  }

  /** 顺流驱动至 TRANSFERRING：逐段合法边迁移，已在 TRANSFERRING 直用。 */
  private driveToTransferring(machine: TransferMachine): void {
    if (machine.sessionState() === TransferSessionState.AWAITING_ACCEPTANCE) {
      machine.transition(TransferSessionState.QUEUED);
    }
    if (machine.sessionState() === TransferSessionState.QUEUED) {
      machine.transition(TransferSessionState.PREPARING);
    }
    if (machine.sessionState() === TransferSessionState.PREPARING) {
      machine.transition(TransferSessionState.TRANSFERRING);
    }
    if (machine.sessionState() === TransferSessionState.PAUSED) {
      machine.transition(TransferSessionState.TRANSFERRING);
    }
  }

  private recordHistory(entries: HistoryEntryRecord[]): void {
    this.deps.saveHistory(entries).catch((): void => {
      // 落库异常静默兜底，不炸回调路径（镜像同步更新由 saveHistory 实现承担）
    });
  }
}

/**
 * 拒收气泡首现判定（A 稿 5.6「每设备每会话一次」在 REJECT 事件无 sessionId
 * 段形态下的等价粒度——去重单源=fingerprint）：seen 为已呈现气泡的指纹集，
 * 首现 true（气泡），同指纹第二次起 false（降级 Toast）。纯查询零副作用——
 * seen 登记由调用方（装配侧气泡呈现后）承担。
 */
export function rejectBubbleEligible(seen: Set<string>, fingerprint: string): boolean {
  return !seen.has(fingerprint);
}
