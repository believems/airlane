/**
 * 传输底座桥事件粘合层·入站路由器（ArkTS 侧语义归位，零 kit import——host
 * 可测）：request 事件→五端点路由（指纹闸 403 fail-closed→PIN 门 401 判序
 * 零改动（HttpWire.routePrepareUploadSecurity 单源）→决策流（respondControl＋
 * registerSession 回传，fileName 门卫 isSafeUploadFileName 单源沿用））；
 * uploadSettled→handler 六方法终态映射（completed/oversize/error×reason 族，
 * reason 底座单源）；uploadProgress→onProgress 直转（步进/99 钳归 C++）；
 * sessionIdleTimeout→onFailed(session_idle_timeout)；decisionTimeout→
 * onDeclined 入史（decision_timeout；403 已由底座 60s 决策界写回）。
 * 出站事件（outboundOutcome/exchangeFlowCredit/outboundProgress）归
 * NativeOutboundClient 自有监听面（经桥 onEvent 扇出共存）。PIN 值仅经 request
 * 事件 submittedPin 字段供给（脱敏归 requestLogLine 打点侧），不入任何日志/事件/方法参数。
 */
import { DeviceInfo, deviceInfoFromJson } from '../core/discovery/DeviceInfo';
import { PeerRegistry } from '../core/discovery/PeerRegistry';
import { FileMetadata, PrepareUploadRequest, parsePrepareUploadRequest, generateToken } from '../core/transfer/ProtocolMessages';
import { IncomingTransferHandler, IncomingRequest, AuthorizationDecision, AuthorizationResult,
  SavedFileSummary } from '../policy/IncomingTransferHandler';
import { retryFailureReason } from '../core/session/RetrySpec';
import { TransportBridge, TransportEvent, TransportRequestEvent, TransportUploadSettledEvent,
  TransportServerConfig, TransportSessionFile } from './TransportBridge';
import { V2_API_PREFIX, isInfoRequestPath, cancelRequestRoute, RouteSecurityInputs,
  routePrepareUploadSecurity, PreparedResponse, buildPrepareUploadResponse, buildRegisterResponse,
  registerPayloadRejectStatus, requestLogLine, declinedReasonForAuthorization } from './HttpWire';
import { isSafeUploadFileName } from '../runtime/WebShareLogic';

const JSON_CONTENT_TYPE = 'application/json';
const TEXT_CONTENT_TYPE = 'text/plain; charset=utf-8';

/** glue 侧会话登记项（C++ 会话/令牌表的 ArkTS 镜像——终态映射与摘表面）。 */
interface GlueSession {
  request: IncomingRequest;
  files: FileMetadata[];
  completed: Map<string, SavedFileSummary>;
  expectedCount: number;
}

export interface TransportGlueOptions {
  bridge: TransportBridge;
  handler: IncomingTransferHandler;
  registry: PeerRegistry;
  /** 本机指纹（/info 与 register 双向回包 payload 供给）。 */
  fingerprintHex: string;
  deviceModel: string;
  /** 本机 DeviceInfo 构造器（alias/port 配置单源在调用方）。 */
  ownInfoPayload: (fingerprint: string, model: string, announce: boolean) => string;
  log: (line: string) => void;
  /** PIN 门（401 判定责任单源在 ArkTS 安全门；null=免门形态）。 */
  pinGate: ((submittedPin: string | null) => boolean) | null;
  /** AWAIT_DECISION 交互决策注入（null=纯超时形态——60s 决策界归底座单源）。 */
  decisionResolver: ((sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>) | null;
  onSessionEstablished: ((sessionId: string, request: IncomingRequest) => void) | null;
  onDeclined: ((request: IncomingRequest, reason: string) => void) | null;
  onRegisterReceived: ((info: DeviceInfo, remoteAddress: string) => void) | null;
  /** acceptor 致命判死呈现（引擎 error 态，可走重启路径）。 */
  onServerFatal: ((errorText: string) => void) | null;
}

export class TransportGlue {
  private readonly bridge: TransportBridge;
  private readonly handler: IncomingTransferHandler;
  private readonly registry: PeerRegistry;
  private readonly fingerprintHex: string;
  private readonly deviceModel: string;
  private readonly ownInfoPayload: (fingerprint: string, model: string, announce: boolean) => string;
  private readonly log: (line: string) => void;
  private readonly pinGate: ((submittedPin: string | null) => boolean) | null;
  private readonly decisionResolver: ((sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>) | null;
  private readonly onSessionEstablished: ((sessionId: string, request: IncomingRequest) => void) | null;
  private readonly onDeclined: ((request: IncomingRequest, reason: string) => void) | null;
  private readonly onRegisterReceived: ((info: DeviceInfo, remoteAddress: string) => void) | null;
  private readonly onServerFatal: ((errorText: string) => void) | null;
  private sessions: Map<string, GlueSession> = new Map();
  /** AWAIT 决策待决表（reqId 键——decisionTimeout 事件回查底座侧已收口者）。 */
  private pendingDecisions: Map<number, IncomingRequest> = new Map();

  constructor(options: TransportGlueOptions) {
    this.bridge = options.bridge;
    this.handler = options.handler;
    this.registry = options.registry;
    this.fingerprintHex = options.fingerprintHex;
    this.deviceModel = options.deviceModel;
    this.ownInfoPayload = options.ownInfoPayload;
    this.log = options.log;
    this.pinGate = options.pinGate;
    this.decisionResolver = options.decisionResolver;
    this.onSessionEstablished = options.onSessionEstablished;
    this.onDeclined = options.onDeclined;
    this.onRegisterReceived = options.onRegisterReceived;
    this.onServerFatal = options.onServerFatal;
    this.bridge.onEvent((event: TransportEvent): void => {
      this.dispatch(event);
    });
  }

  /** 底座起停透传（装配面归 NativeServerGlue）。 */
  async startServer(config: TransportServerConfig): Promise<void> {
    await this.bridge.startServer(config);
  }

  stopServer(): void {
    this.bridge.stopServer();
    this.sessions.clear();
    this.pendingDecisions.clear();
  }

  private dispatch(event: TransportEvent): void {
    switch (event.kind) {
      case 'log':
        this.log(event.line);
        break;
      case 'request':
        this.routeRequest(event);
        break;
      case 'uploadProgress':
        this.handler.onProgress(event.sessionId, event.fileId, event.percent);
        break;
      case 'uploadSettled':
        this.settleUpload(event);
        break;
      case 'sessionIdleTimeout':
        this.reapIdleSession(event.sessionId);
        break;
      case 'decisionTimeout':
        this.expireDecision(event.reqId);
        break;
      case 'serverFatal':
        this.log(`serverFatal: ${event.errorText}`);
        {
          const fatal = this.onServerFatal;
          if (fatal !== null) {
            fatal(event.errorText);
          }
        }
        break;
      default:
        break;
    }
  }

  private routeRequest(event: TransportRequestEvent): void {
    this.log(requestLogLine(event.reqId, event.method, event.path, event.bodyText.length));
    if (event.method === 'GET' && isInfoRequestPath(event.path)) {
      const payload: string = this.ownInfoPayload(this.fingerprintHex, this.deviceModel, false);
      this.bridge.respondControl(event.reqId, 200, JSON_CONTENT_TYPE, payload);
      return;
    }
    if (event.method === 'POST' && event.path === V2_API_PREFIX + 'register') {
      this.serveRegister(event);
      return;
    }
    if (event.method === 'POST' && event.path.startsWith(V2_API_PREFIX + 'prepare-upload')) {
      this.servePrepareUpload(event).catch((err: Error): void => {
        this.log(`prepare-upload 处理异常: ${err.message}`);
      });
      return;
    }
    if (event.method === 'POST' && event.path.startsWith(V2_API_PREFIX + 'cancel')) {
      this.serveCancel(event);
      return;
    }
    this.bridge.respondControl(event.reqId, 404, TEXT_CONTENT_TYPE, '');
  }

  private serveRegister(event: TransportRequestEvent): void {
    const info: DeviceInfo | null = deviceInfoFromJson(event.bodyText);
    const ownPayload: string = this.ownInfoPayload(this.fingerprintHex, this.deviceModel, false);
    if (info !== null) {
      // 应用层 payload 身份闸先于 upsert 与事件发射：身份取 payload 自述指纹，
      // 空 fail-closed 403（防把缺失当吻合）
      if (registerPayloadRejectStatus(info.fingerprint) !== 0) {
        this.log(`register 指纹闸拒 ${info.alias}（payload 指纹空）`);
        this.bridge.respondControl(event.reqId, 403, TEXT_CONTENT_TYPE, '');
        return;
      }
      this.registry.upsert(info, event.remoteAddress);
      const received = this.onRegisterReceived;
      if (received !== null) {
        received(info, event.remoteAddress);
      }
      this.log(`register ${info.alias} fp=${info.fingerprint.slice(0, 8)}… from ${event.remoteAddress}`);
    }
    const prepared: PreparedResponse = buildRegisterResponse(info, ownPayload);
    this.bridge.respondControl(event.reqId, prepared.statusCode,
      prepared.statusCode === 200 ? JSON_CONTENT_TYPE : TEXT_CONTENT_TYPE, prepared.body);
  }

  private serveCancel(event: TransportRequestEvent): void {
    const sessionId: string | null = cancelRequestRoute(event.path);
    // 会话在表→摘表+通知；不在表（已终态摘表/未知）→幂等跳过不通知
    // （空闲回收/失败摘表后对端迟到 cancel 静默容错）
    if (sessionId !== null && this.sessions.has(sessionId)) {
      this.bridge.cancelSession(sessionId);
      this.sessions.delete(sessionId);
      this.handler.onCancelled(sessionId);
    }
    this.bridge.respondControl(event.reqId, 204, TEXT_CONTENT_TYPE, '');
  }

  private async servePrepareUpload(event: TransportRequestEvent): Promise<void> {
    const parsed: PrepareUploadRequest | null = parsePrepareUploadRequest(event.bodyText);
    const submittedPin: string | null = event.submittedPin === '' ? null : event.submittedPin;
    const pinOk: boolean = this.pinGate !== null ? this.pinGate(submittedPin) : true;
    const senderFingerprint: string = parsed !== null ? parsed.info.fingerprint : '';
    const securityInputs: RouteSecurityInputs = {
      // payload 身份：钉扎取 payload 自述指纹非空（空 fail-closed 403）
      fingerprintPresent: senderFingerprint.trim() !== '',
      pinOk: pinOk,
      parsedRequest: parsed,
      bodyBytes: event.bodyText.length
    };
    const rejectStatus: number = routePrepareUploadSecurity(securityInputs);
    if (rejectStatus !== 0 || parsed === null) {
      this.bridge.respondControl(event.reqId, rejectStatus !== 0 ? rejectStatus : 400, TEXT_CONTENT_TYPE, '');
      return;
    }
    const request: IncomingRequest = {
      sender: parsed.info,
      remoteAddress: event.remoteAddress,
      files: parsed.files,
      submittedPin: submittedPin
    };
    this.registry.upsert(request.sender, event.remoteAddress);
    const sessionId: string = generateToken();
    const authorization: AuthorizationResult = this.handler.authorize(request);
    if (authorization.decision === AuthorizationDecision.AWAIT_DECISION) {
      // 待决登记（decisionTimeout 事件回查；60s 决策界归底座单源收口）
      this.pendingDecisions.set(event.reqId, request);
      const resolver = this.decisionResolver;
      if (resolver === null) {
        return;
      }
      const outcome: AuthorizationResult | null = await resolver(sessionId, request);
      if (!this.pendingDecisions.has(event.reqId)) {
        // 决策窗已收口（底座 403 已回＋onDeclined 已入史）——迟到决策静默容错
        return;
      }
      this.pendingDecisions.delete(event.reqId);
      if (outcome === null) {
        this.notifyDeclined(request, retryFailureReason(true));
        this.bridge.respondControl(event.reqId, 403, TEXT_CONTENT_TYPE, '');
        return;
      }
      this.establishSession(event.reqId, sessionId, request, outcome);
      return;
    }
    this.establishSession(event.reqId, sessionId, request, authorization);
  }

  /**
   * 会话建立与响应（即时放行与决策完成双路径同点）：200→fileName 门卫
   * （isSafeUploadFileName 单源——决策通过后、registerSession 回传前，不
   * 合法 fileName 回 400 不落盘不登记会话）＋registerSession 回传（staging
   * 根取 handler.stagingPath 首文件位现势）＋onSessionEstablished 通知＋
   * glue 会话镜像登记；非 200→onDeclined 入史（REJECT 经
   * declinedReasonForAuthorization 单源判定；空接受集与安全预检拒不入史）。
   */
  private establishSession(reqId: number, sessionId: string, request: IncomingRequest,
    authorization: AuthorizationResult): void {
    const prepared: PreparedResponse = buildPrepareUploadResponse(authorization, sessionId);
    if (prepared.statusCode === 200) {
      const files: TransportSessionFile[] = [];
      for (const accepted of authorization.acceptedFiles) {
        let meta: FileMetadata | null = null;
        for (const file of request.files) {
          if (file.id === accepted.fileId) {
            meta = file;
            break;
          }
        }
        if (meta === null) {
          continue;
        }
        if (!isSafeUploadFileName(meta.fileName)) {
          this.log(`prepare fileName 门卫拒 ${meta.fileName}`);
          this.bridge.respondControl(reqId, 400, TEXT_CONTENT_TYPE, '');
          return;
        }
        files.push({
          fileId: accepted.fileId,
          fileName: meta.fileName,
          sha256: meta.sha256 !== null ? meta.sha256 : '',
          size: meta.size,
          token: accepted.token
        });
      }
      const stagingDir: string = this.handler.stagingPath(request,
        files.length > 0 ? files[0].fileId : '');
      this.bridge.registerSession(sessionId, files, stagingDir);
      const established = this.onSessionEstablished;
      if (established !== null) {
        established(sessionId, request);
      }
      this.sessions.set(sessionId, {
        request: request,
        files: request.files,
        completed: new Map<string, SavedFileSummary>(),
        expectedCount: files.length
      });
    } else {
      const declinedReason: string | null = declinedReasonForAuthorization(authorization);
      if (declinedReason !== null) {
        this.notifyDeclined(request, declinedReason);
      }
    }
    this.bridge.respondControl(reqId, prepared.statusCode, JSON_CONTENT_TYPE, prepared.body);
  }

  /**
   * upload 终态映射（reason/状态码底座单源——204/422/400/500 已由底座写回）：
   * completed 且 sha256 符→onProgress(100)＋累计 SavedFileSummary（fileName
   * 取请求元数据）＋全文件齐→onCompleted＋摘表；completed 不符（422）/
   * oversize（400）/error×reason 族（500）→onFailed＋摘表（终态一次性：
   * 摘表后的迟到终态 no-op）。
   */
  private settleUpload(event: TransportUploadSettledEvent): void {
    const session: GlueSession | undefined = this.sessions.get(event.sessionId);
    if (session === undefined) {
      return;
    }
    if (event.outcome === 'completed' && event.sha256Matched) {
      let fileName: string = '';
      for (const file of session.files) {
        if (file.id === event.fileId) {
          fileName = file.fileName;
          break;
        }
      }
      const saved: SavedFileSummary = {
        fileId: event.fileId,
        fileName: fileName,
        finalPath: event.finalPath,
        size: event.size,
        sha256Hex: event.sha256Hex
      };
      session.completed.set(event.fileId, saved);
      this.handler.onProgress(event.sessionId, event.fileId, 100);
      if (session.completed.size >= session.expectedCount) {
        this.handler.onCompleted(event.sessionId, Array.from(session.completed.values()));
        this.sessions.delete(event.sessionId);
      }
      return;
    }
    this.sessions.delete(event.sessionId);
    this.handler.onFailed(event.sessionId, event.reason);
  }

  /** 空闲回收终态（300s 底座单源判定＋摘表；glue 镜像摘表＋onFailed 入史）。 */
  private reapIdleSession(sessionId: string): void {
    this.sessions.delete(sessionId);
    this.handler.onFailed(sessionId, 'session_idle_timeout');
  }

  /** 决策超时收口（403 已由底座写回）：待决表回查→onDeclined 入史。 */
  private expireDecision(reqId: number): void {
    const request: IncomingRequest | undefined = this.pendingDecisions.get(reqId);
    if (request === undefined) {
      return;
    }
    this.pendingDecisions.delete(reqId);
    this.notifyDeclined(request, retryFailureReason(true));
  }

  /** 拒绝入史通知（钩未注入静默跳过）：reason 为常量码值，零 PIN 值。 */
  private notifyDeclined(request: IncomingRequest, reason: string): void {
    const declined = this.onDeclined;
    if (declined !== null) {
      declined(request, reason);
    }
  }
}
