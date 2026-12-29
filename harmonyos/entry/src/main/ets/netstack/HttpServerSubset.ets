/**
 * 传输服务器子集（LocalSend v2.2 传输面，netstack 设备 API 薄壳）：
 * TLSSocketServer bind 0.0.0.0:53317，isBidirectionalAuthentication=false
 * （SSL_VERIFY_NONE，macOS 母本语义）——netstack 服务端二档约束：TWO_WAY 按系统
 * 预置 CA 验客户端证书链自签必拒、NONE 不索取证书，无「强制呈现＋免链校验」中间档，
 * ca 仅预置信任锚首触对端不可知；身份钉扎归应用层 payload 自述指纹（空 fail-closed
 * 403），出向经 clientCert 呈现保 Win 应用层闸互操作（protocol.md 注记）。
 * 逐连接按字节收拢完整请求（Content-Length 定长／Transfer-Encoding:chunked 增量分块
 * 双框，chunked 优先 CL 忽略防 smuggling；二进制 upload body 不经文本解码），
 * 五端点路由 info/register/prepare-upload/upload/cancel；Connection: close 逐请求即关。
 * upload 停摆 15s 快速失败（fail-fast）：在途 upload 链内推进停摆 ≥15s 且定长
 * 未收满→直接写回 500（upload_stalled 同族终态）——响应写本身即写通道探测
 * （netstack 尾损竞态实证「读死写活」形态，勿另发 ping 破坏协议流）；写成功＝
 * 尾损确诊＋sender 立即收失败信号，写抛异常＝连接全死走 connection_lost 终态；
 * 请求体未收完先回响应为 HTTP/1.1 合法形态（服务器先答后关连接）。
 * 安全门判序消费 HttpWire.routePrepareUploadSecurity（403 指纹空先于 401 PIN），
 * 门卫决策委托 handler.authorize（其内合成 evaluateAccess 四档）；AWAIT_DECISION
 * 经 decisionResolver 注入交互决策，awaitDecisionOutcome 60s 竞态单源收尾
 * （超时/拒绝→declined 403）。会话建立经 onSessionEstablished 通知 handler
 * （即时放行与决策完成双路径同点），失败/空闲回收摘表终态一次性。
 * 门卫拒/用户拒绝/决策超时经 onDeclined 通知入史（declined/decision_timeout
 * 纯历史无会话机器；安全预检拒不入史，母本 finishDeclined 仅用户决策同语义）。
 * 日志经注入回调（netstack 零 PocLog 直依），请求日志 path 经 sanitizeLogPath
 * 遮蔽 pin query 值（Constraint 3 PIN 零外露）。connect/error 事件订阅于 listen
 * 成功后注册（d.ts TLSSocketServer.on('connect') 契约：先 listen 后 on，listen 前
 * 注册不生效致接入回调静默丢失）。
 */
import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DeviceInfo, TRANSFER_PORT, deviceInfoFromJson } from '../core/discovery/DeviceInfo';
import { PeerRegistry } from '../core/discovery/PeerRegistry';
import { IdentitySource } from '../core/identity/IdentitySource';
import { FileMetadata, PrepareUploadRequest, parsePrepareUploadRequest, generateToken } from '../core/transfer/ProtocolMessages';
import { StagingResult } from '../core/transfer/Staging';
import { InboundUploadStream, UploadStreamResult, uploadProgressPercent,
  uploadFeedStalled } from '../core/transfer/InboundUploadStream';
import { IncomingTransferHandler, IncomingRequest, AuthorizationDecision, AuthorizationResult,
  SavedFileSummary } from '../policy/IncomingTransferHandler';
import { TransferMachine, TransferEventKind } from '../core/session/TransferMachine';
import { INCOMING_DECISION_TIMEOUT_SECS, decisionTimedOut, retryFailureReason } from '../core/session/RetrySpec';
import { decodeUtf8 } from '../core/Text';
import { DeviceStagingEnv } from './DeviceStagingEnv';
import { isSafeUploadFileName } from '../runtime/WebShareLogic';
import { buildHttpResponse, V2_API_PREFIX, UploadRoute, uploadRequestRoute,
  cancelRequestRoute, RouteSecurityInputs, routePrepareUploadSecurity, PreparedResponse,
  buildPrepareUploadResponse, buildRegisterResponse, registerPayloadRejectStatus, uploadTokenValid,
  contentLengthAcceptable, isInfoRequestPath, HTTP_BODY_LIMIT_BYTES, errorTextOf } from './HttpWire';
import { ChunkedState, BodyFraming, createChunkedState, feedChunked, transferEncodingIsChunked,
  resolveBodyFraming } from './ChunkedFraming';

const JSON_CONTENT_TYPE = 'application/json';
const TEXT_CONTENT_TYPE = 'text/plain; charset=utf-8';
const HEADER_END = '\r\n\r\n';
const CONTENT_LENGTH_KEY = 'content-length:';
const TRANSFER_ENCODING_KEY = 'transfer-encoding:';
// 入站会话空闲过期钉值：最后活动后 300s 无 upload 喂入即回收（failed 终态
// session_idle_timeout）——锚为喂入刷新的最后活动时刻（慢传会话不误摘）
export const INBOUND_SESSION_IDLE_TIMEOUT_SECS = 300;
// 空闲会话回收扫描周期
const IDLE_RECLAIM_SCAN_INTERVAL_MS = 60000;
// 停摆 fail-fast 扫描周期（1s：15s 阈值＋扫描粒度＋写回 RTT ≈ 20s 明确失败）
const UPLOAD_STALL_SCAN_INTERVAL_MS = 1000;

interface ConnBuffer {
  /** 连接引用（停摆 fail-fast 写回探测消费：扫描定时器经此直发 500 响应）。 */
  conn: socket.TLSSocketConnection;
  chunks: Uint8Array[];
  totalBytes: number;
  headerEnd: number;
  contentLength: number;
  method: string;
  path: string;
  processed: boolean;
  upload: InboundUploadStream | null;
  /** 在途 upload 会话（''=无）：连接断开/错误收尾按此摘表+通知终态。 */
  uploadSessionId: string;
  /** 在途 upload 已收尾（完成/失败/超长任一 settle 即置位）：断开不再二次处置。 */
  uploadSettled: boolean;
  /** Transfer-Encoding:chunked 框（与 Content-Length 双框，chunked 优先 CL 忽略）。 */
  transferChunked: boolean;
  /** chunked 增量解码状态（头区解析后建，跨 message 续接）。 */
  chunkedState: ChunkedState | null;
  /** 非 upload chunked 解码 body 收拢（complete 时拼接路由）。 */
  chunkedDecoded: Uint8Array[];
}

interface InboundSession {
  request: IncomingRequest;
  files: FileMetadata[];
  completed: Map<string, SavedFileSummary>;
  /** 最后活动时刻（upload 喂入刷新）：空闲回收计时锚。 */
  lastActivityAtMs: number;
}

function concatChunks(chunks: Uint8Array[]): Uint8Array {
  let total: number = 0;
  for (const chunk of chunks) {
    total += chunk.length;
  }
  const out: Uint8Array = new Uint8Array(total);
  let offset: number = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.length;
  }
  return out;
}

/**
 * prepare-upload 查询参数 pin 提取（PIN 值永不入日志，仅透传门卫判定）。
 */
function extractPin(path: string): string | null {
  const qIndex: number = path.indexOf('?');
  if (qIndex < 0) {
    return null;
  }
  const pairs: string[] = path.substring(qIndex + 1).split('&');
  for (const pair of pairs) {
    if (pair.startsWith('pin=')) {
      const value: string = pair.substring(4);
      try {
        return decodeURIComponent(value);
      } catch (err) {
        return value;
      }
    }
  }
  return null;
}

/**
 * 日志路径脱敏单源（Constraint 3 PIN 零外露）：query 中 pin 参数值遮蔽为
 * ***（大小写不敏感，多 pin 参数全遮蔽，参数名原大小写保留），路径与其余
 * 诊断 query（sessionId/fileId 等）原样保留。pin 仅作参数名边界匹配
 * （spin= 不误遮蔽）。
 */
export function sanitizeLogPath(path: string): string {
  return path.replace(/([?&])(pin=)[^&]*/gi, '$1$2***');
}

/**
 * 请求日志行单源（serveRequest 消费）：path 经 sanitizeLogPath 脱敏，
 * PIN 值永不入日志；连接号/方法/路径/body 字节数诊断信息保留。
 */
export function requestLogLine(clientId: number, method: string, path: string, bodyBytes: number): string {
  return `conn#${clientId} ${method} ${sanitizeLogPath(path)}（body ${bodyBytes}B）`;
}

export interface UploadFailureNotice {
  statusCode: number;
  notifyFailed: boolean;
  reason: string;
}

/**
 * 拒绝入史判定单源（establishSession 非 200 分支消费）：仅 REJECT（门卫拒/
 * 用户拒绝）产 declined 原因入史；ACCEPT/部分收/AWAIT 与空接受集不产
 * （null）。安全预检（指纹 403/PIN 401/超限 400）在 request 构造前返回，
 * 不经此判定不入史——母本 admitUpload 守卫先于 register、finishDeclined
 * 仅用户决策路径同语义；空载荷拒收不进史（母本同语义）。
 */
export function declinedReasonForAuthorization(authorization: AuthorizationResult): string | null {
  if (authorization.decision === AuthorizationDecision.REJECT) {
    return retryFailureReason(false);
  }
  return null;
}

/**
 * 入站会话空闲过期判定：最后活动后 now-lastActivity >= 300s 即过期（超时=failed
 * 终态 session_idle_timeout，无对端意志表达不入 cancelled）——锚为喂入刷新的
 * 最后活动时刻（慢传会话不误摘）。
 */
export function inboundSessionExpired(lastActivityAtMs: number, nowMs: number): boolean {
  return nowMs - lastActivityAtMs >= INBOUND_SESSION_IDLE_TIMEOUT_SECS * 1000;
}

/**
 * AWAIT 决策竞态单源：resolver 与超时 Promise.race，先到者定值。resolver
 * resolve(null)/超时先到/reject（catch→null，异常不外溢炸请求路径）均归 null
 * （declined 语义）。超时计时锚=race 起点即本函数调用时刻（不消费机器
 * enteredAwaitingAtMs）；timeoutMs 由调用方注入（生产=INCOMING_DECISION_TIMEOUT_SECS*1000）。
 */
export async function awaitDecisionOutcome(resolver: () => Promise<AuthorizationResult | null>,
  timeoutMs: number): Promise<AuthorizationResult | null> {
  let timerId: number = -1;
  const timeout: Promise<AuthorizationResult | null> = new Promise<AuthorizationResult | null>(
    (resolve: (value: AuthorizationResult | null) => void): void => {
      timerId = setTimeout((): void => {
        resolve(null);
      }, timeoutMs);
    });
  let guarded: Promise<AuthorizationResult | null>;
  try {
    guarded = resolver().catch((): AuthorizationResult | null => null);
  } catch (err) {
    guarded = Promise.resolve<AuthorizationResult | null>(null);
  }
  try {
    return await Promise.race([guarded, timeout]);
  } finally {
    if (timerId >= 0) {
      clearTimeout(timerId);
    }
  }
}

/**
 * upload 失败通知判定单源：completed+sha256 不符→422 通知 sha256_mismatch；
 * completed+符→204 不通知；oversize→400 通知 upload_oversize；error→500 通知
 * reason=errorText 透传（诊断不丢失）。oversize/error 不看 sha256。失败会话
 * 一次性终态收尾（通知+摘表），不依赖空闲回收兜底。
 */
export function uploadFailureNotice(outcome: 'completed' | 'oversize' | 'error',
  sha256Matched: boolean, errorText: string): UploadFailureNotice {
  if (outcome === 'completed') {
    if (sha256Matched) {
      const ok: UploadFailureNotice = { statusCode: 204, notifyFailed: false, reason: '' };
      return ok;
    }
    const mismatch: UploadFailureNotice = { statusCode: 422, notifyFailed: true, reason: 'sha256_mismatch' };
    return mismatch;
  }
  if (outcome === 'oversize') {
    const oversize: UploadFailureNotice = { statusCode: 400, notifyFailed: true, reason: 'upload_oversize' };
    return oversize;
  }
  const error: UploadFailureNotice = { statusCode: 500, notifyFailed: true, reason: errorText };
  return error;
}

/**
 * 连接断开需终态失败判定单源（abandonUpload 消费）：在途 upload 未收尾且会话
 * 仍在表即需 failed（connection_lost）终态——已收尾（settleUpload 已走终态/响应）
 * 或无会话登记零动作（幂等防二次收尾）。
 */
export function connectionLostNeedsFailure(uploadSettled: boolean, uploadSessionId: string,
  sessionPresent: boolean): boolean {
  return !uploadSettled && uploadSessionId !== '' && sessionPresent;
}

/** 停摆 fail-fast 判定输入（uploadStallFailFastDue 消费，host 可验矩阵）。 */
export interface UploadStallInputs {
  /** 在途 upload 服务器侧收尾簿记（settle/probe/close 任一收尾即置位）。 */
  uploadSettled: boolean;
  sessionId: string;
  sessionPresent: boolean;
  written: number;
  expectedSize: number;
  /** feed 链最后活动时刻（InboundUploadStream.lastActivityAt）。 */
  lastActivityAtMs: number;
  nowMs: number;
}

/**
 * upload 停摆快速失败判定单源（scanForStalledUploads 消费）：在途未收尾＋
 * 会话在表＋定长未收满（written≥expected＝fsync/摘要收尾窗，非停摆）＋
 * 链内推进停摆 ≥15s（uploadFeedStalled 单源）——四守卫全过才触发写回探测。
 * 慢速传输链内持续推进即刷新锚不触发；已收尾/会话已摘表幂等跳过。
 */
export function uploadStallFailFastDue(inputs: UploadStallInputs): boolean {
  if (inputs.uploadSettled) {
    return false;
  }
  if (inputs.sessionId === '' || !inputs.sessionPresent) {
    return false;
  }
  if (inputs.written >= inputs.expectedSize) {
    return false;
  }
  return uploadFeedStalled(inputs.lastActivityAtMs, inputs.nowMs);
}

/**
 * 停摆写回探测终态判定单源（probeStalledUpload 消费）：响应写成功＝读死
 * 写活确诊（netstack 尾损竞态形态）→onFailed(upload_stalled)（settle_error
 * 同族 500 终态语义）；响应写抛异常＝连接全死→onFailed(connection_lost)
 * （既有断连终态同语义）。
 */
export function stallProbeTerminalReason(responseWritten: boolean): string {
  return responseWritten ? 'upload_stalled' : 'connection_lost';
}

export class HttpServerSubset {
  private server: socket.TLSSocketServer | null = null;
  private conns: Map<number, ConnBuffer> = new Map();
  private identity: IdentitySource | null = null;
  private handler: IncomingTransferHandler | null = null;
  private registry: PeerRegistry | null = null;
  private pinGate: ((submittedPin: string | null) => boolean) | null = null;
  private deviceModel: string = '';
  private ownInfoPayload: ((fingerprint: string, model: string, announce: boolean) => string) | null = null;
  private log: (line: string) => void = (): void => {};
  private running: boolean = false;
  private decisionResolver: ((sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>) | null = null;
  private onSessionEstablished: ((sessionId: string, request: IncomingRequest) => void) | null = null;
  private onDeclined: ((request: IncomingRequest, reason: string) => void) | null = null;
  private onRegisterReceived: ((info: DeviceInfo, remoteAddress: string) => void) | null = null;
  private idleReclaimTimer: number = -1;
  private stallScanTimer: number = -1;
  // 接受后会话/token 表：cancel/全文件完成/失败终态/空闲回收摘表（终态一次性）
  private activeTokens: Map<string, Map<string, string>> = new Map();
  private sessions: Map<string, InboundSession> = new Map();

  /**
   * ownInfoPayload 注入本机 DeviceInfo 构造器（alias/port 配置单源在调用方，
   * 与 MulticastAnnouncer.announcePayload 同构）——/info 端点据此回本机信息。
   * decisionResolver/onSessionEstablished 两 null=纯超时零会话通知形态（自检台兼容）；
   * 非 null 时 AWAIT 决策经 resolver 注入、会话建立经 onSessionEstablished 通知 handler。
   * onDeclined 拒绝入史钩（追加参，缺省 null=不入史形态）：门卫拒/用户拒绝
   * （declined）与决策超时（decision_timeout）出口通知，纯历史无会话机器。
   * onRegisterReceived register 接收事件钩（追加参，缺省 null=零通知形态）：
   * 指纹闸过闸后 upsert 同点发射（闸拒/解析拒不发射），供 UI 层接线消费。
   */
  async start(identity: IdentitySource, handler: IncomingTransferHandler, registry: PeerRegistry,
    pinGate: (submittedPin: string | null) => boolean, deviceModel: string,
    ownInfoPayload: (fingerprint: string, model: string, announce: boolean) => string,
    log: (line: string) => void,
    decisionResolver: ((sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>) | null,
    onSessionEstablished: ((sessionId: string, request: IncomingRequest) => void) | null,
    onDeclined: ((request: IncomingRequest, reason: string) => void) | null = null,
    onRegisterReceived: ((info: DeviceInfo, remoteAddress: string) => void) | null = null): Promise<void> {
    if (this.running) {
      return;
    }
    const server: socket.TLSSocketServer = socket.constructTLSSocketServerInstance();
    const secure: socket.TLSSecureOptions = {
      cert: identity.certPem,
      key: identity.keyPem,
      // macOS 母本语义：不索取客户端证书（SSL_VERIFY_NONE）。netstack 服务端
      // 二档约束——TWO_WAY 按系统预置 CA 验链自签必拒（unknown_ca）、NONE 不索取，
      // 无「强制呈现＋免链校验」中间档（skipRemoteValidation 服务端 TLS1.2 不消费）；
      // 身份钉扎归应用层 payload 自述指纹闸，出向 clientCert 呈现保 Win 应用层闸互操作。
      isBidirectionalAuthentication: false
    };
    const listenOptions: socket.TLSConnectOptions = {
      address: { address: '0.0.0.0', port: TRANSFER_PORT },
      secureOptions: secure
    };
    await server.listen(listenOptions);
    // connect/error 事件订阅须 listen 成功后注册（d.ts TLSSocketServer.on('connect')
    // 契约：先 listen 后 on；listen 前注册不生效，native onConnectCallback_ 恒 null
    // 致接入回调静默丢失）。
    server.on('connect', (conn: socket.TLSSocketConnection) => {
      this.handleConnect(conn);
    });
    server.on('error', (err: BusinessError) => {
      this.log(`error: ${errorTextOf(err as Error)}`);
    });
    this.server = server;
    this.identity = identity;
    this.handler = handler;
    this.registry = registry;
    this.pinGate = pinGate;
    this.deviceModel = deviceModel;
    this.ownInfoPayload = ownInfoPayload;
    this.log = log;
    this.decisionResolver = decisionResolver;
    this.onSessionEstablished = onSessionEstablished;
    this.onDeclined = onDeclined;
    this.onRegisterReceived = onRegisterReceived;
    this.running = true;
    this.idleReclaimTimer = setInterval((): void => {
      this.reclaimIdleSessions();
    }, IDLE_RECLAIM_SCAN_INTERVAL_MS);
    this.stallScanTimer = setInterval((): void => {
      this.scanForStalledUploads();
    }, UPLOAD_STALL_SCAN_INTERVAL_MS);
    this.log(`listen 0.0.0.0:${TRANSFER_PORT} 单向 TLS＝不索取客户端证书（payload 指纹闸）`);
  }

  isRunning(): boolean {
    return this.running;
  }

  stop(): void {
    if (this.idleReclaimTimer >= 0) {
      clearInterval(this.idleReclaimTimer);
      this.idleReclaimTimer = -1;
    }
    if (this.stallScanTimer >= 0) {
      clearInterval(this.stallScanTimer);
      this.stallScanTimer = -1;
    }
    const server = this.server;
    if (server !== null) {
      server.off('connect');
      server.off('error');
      server.close().catch((err: BusinessError) => {
        this.log(`close 失败: ${(err as Error).message}`);
      });
    }
    this.conns.clear();
    this.activeTokens.clear();
    this.sessions.clear();
    this.server = null;
    this.identity = null;
    this.handler = null;
    this.registry = null;
    this.pinGate = null;
    this.ownInfoPayload = null;
    this.decisionResolver = null;
    this.onSessionEstablished = null;
    this.onDeclined = null;
    this.onRegisterReceived = null;
    this.running = false;
    this.log('已停止');
  }

  /**
   * 空闲会话回收扫描：最后活动后 300s 无 upload 喂入的会话过期→failed 终态
   * session_idle_timeout 通知+摘表（activeTokens/sessions 同删）。回收前查会话
   * 仍在表——已摘表（失败终态/cancel/完成）跳过，终态一次性防二次触发。
   */
  private reclaimIdleSessions(): void {
    const handler = this.handler;
    const now: number = Date.now();
    const sessionIds: string[] = Array.from(this.sessions.keys());
    for (const sessionId of sessionIds) {
      const session: InboundSession | undefined = this.sessions.get(sessionId);
      if (session === undefined) {
        continue;
      }
      if (inboundSessionExpired(session.lastActivityAtMs, now)) {
        this.activeTokens.delete(sessionId);
        this.sessions.delete(sessionId);
        if (handler !== null) {
          handler.onFailed(sessionId, 'session_idle_timeout');
        }
      }
    }
  }

  /** 会话活动锚刷新（喂入即活）：空闲回收以最后喂入时刻计时，慢传不误摘。 */
  private touchSessionActivity(sessionId: string): void {
    const session: InboundSession | undefined = this.sessions.get(sessionId);
    if (session !== undefined) {
      session.lastActivityAtMs = Date.now();
    }
  }

  /**
   * 停摆 fail-fast 扫描（1s 周期，快速层；300s 空闲回收保留保底层）：在途
   * upload 经 uploadStallFailFastDue 四守卫判定（未收尾＋会话在表＋定长未收满
   * ＋链内推进停摆 ≥15s）——触发即写回探测（probeStalledUpload）。正常流
   * 零扰动：守卫不全过零动作（慢传链内持续推进即刷新锚，收尾窗 written 已达
   * 定长不误触）。
   */
  private scanForStalledUploads(): void {
    if (!this.running) {
      return;
    }
    const now: number = Date.now();
    this.conns.forEach((state: ConnBuffer, clientId: number): void => {
      const stream: InboundUploadStream | null = state.upload;
      if (stream === null) {
        return;
      }
      const inputs: UploadStallInputs = {
        uploadSettled: state.uploadSettled,
        sessionId: state.uploadSessionId,
        sessionPresent: this.sessions.has(state.uploadSessionId),
        written: stream.bytesWritten(),
        expectedSize: stream.expectedBytes(),
        lastActivityAtMs: stream.lastActivityAt(),
        nowMs: now
      };
      if (!uploadStallFailFastDue(inputs)) {
        return;
      }
      this.log(`conn#${clientId} upload 停摆 fail-fast（written ${stream.bytesWritten()}/${stream.expectedBytes()}B ` +
        `停摆 ${now - stream.lastActivityAt()}ms）→ 写回 500 探测`);
      this.probeStalledUpload(state).catch((err: BusinessError): void => {
        this.log(`conn#${clientId} 停摆写回探测异常: ${errorTextOf(err as Error)}`);
      });
    });
  }

  /**
   * 停摆写回探测（fail-fast 核心）：停摆确诊的在途 upload 直接写回 500
   * （uploadFailureNotice 'error' 族，reason=upload_stalled）——响应写本身即
   * 写通道探测，勿另发 ping 破坏协议流（读死写活实证形态）。写成功＝尾损
   * 确诊＋sender 立即收失败信号（LocalSend 客户端 500 呈失败可重发）→
   * onFailed(upload_stalled) 终态＋闸释放＋关连接；写抛异常＝连接全死→
   * onFailed(connection_lost)（既有断连终态同语义）。置位 uploadSettled 先于
   * 写回（幂等闸：扫描重入/迟到 close 事件不二次处置终态）。
   */
  private async probeStalledUpload(state: ConnBuffer): Promise<void> {
    const conn: socket.TLSSocketConnection = state.conn;
    const sessionId: string = state.uploadSessionId;
    const stream: InboundUploadStream | null = state.upload;
    if (stream === null) {
      return;
    }
    state.uploadSettled = true;
    stream.abort();
    // 写回响应即 upload_stalled 族终态形态（500）：写通道探测与 sender 失败
    // 信号一体，勿另发 ping 破坏协议流
    const notice: UploadFailureNotice = uploadFailureNotice('error', false, stallProbeTerminalReason(true));
    let responseWritten: boolean = false;
    try {
      await conn.send(buildHttpResponse(notice.statusCode, TEXT_CONTENT_TYPE, ''));
      responseWritten = true;
    } catch (err) {
      // 写通道亦死：连接全死形态，走 connection_lost 终态
      responseWritten = false;
    }
    this.conns.delete(conn.clientId);
    const reason: string = stallProbeTerminalReason(responseWritten);
    if (sessionId !== '' && this.sessions.has(sessionId)) {
      this.activeTokens.delete(sessionId);
      this.sessions.delete(sessionId);
      const handler = this.handler;
      if (handler !== null) {
        try {
          handler.onFailed(sessionId, reason);
        } catch (nestedErr) {
          // 终态通知异常不外溢——连接关闭仍执行
        }
      }
    }
    conn.close().catch((err: BusinessError): void => {
      // 响应已送达（写活）或连接已死（写死），close 失败良性静默
    });
  }

  private handleConnect(conn: socket.TLSSocketConnection): void {
    const state: ConnBuffer = {
      conn: conn,
      chunks: [],
      totalBytes: 0,
      headerEnd: -1,
      contentLength: -1,
      method: '',
      path: '',
      processed: false,
      upload: null,
      uploadSessionId: '',
      uploadSettled: false,
      transferChunked: false,
      chunkedState: null,
      chunkedDecoded: []
    };
    this.conns.set(conn.clientId, state);
    this.log(`conn#${conn.clientId} 接入`);
    conn.on('message', (info: socket.SocketMessageInfo) => {
      this.handleMessage(conn, state, info.message);
    });
    conn.on('close', () => {
      this.abandonUpload(state);
      this.conns.delete(conn.clientId);
    });
    conn.on('error', (err: BusinessError) => {
      this.log(`conn#${conn.clientId} error: ${errorTextOf(err as Error)}`);
      this.abandonUpload(state);
      this.conns.delete(conn.clientId);
    });
  }

  /**
   * 连接中途断开/错误收尾（WebShareServer.abortUpload 同语义）：在途流 abort
   * 清 .part 残件；未收尾 upload（头部已定在喂入中）→会话 failed（connection_lost）
   * 终态一次性——onFailed 入史+闸释放（activeTokens/sessions 同摘），僵尸会话
   * 不滞留。已收尾（settleUpload 已走终态/响应）或无在途 upload 零动作。
   */
  private abandonUpload(state: ConnBuffer): void {
    if (state.upload === null) {
      return;
    }
    state.upload.abort();
    const sessionId: string = state.uploadSessionId;
    if (!connectionLostNeedsFailure(state.uploadSettled, sessionId, this.sessions.has(sessionId))) {
      return;
    }
    state.uploadSettled = true;
    this.activeTokens.delete(sessionId);
    this.sessions.delete(sessionId);
    const handler = this.handler;
    if (handler !== null) {
      handler.onFailed(sessionId, 'connection_lost');
    }
  }

  /**
   * 按字节收拢请求：头区（ASCII）解析一次定 method/path/Content-Length/
   * Transfer-Encoding。body 双框——Content-Length 定长收拢与 Transfer-Encoding:
   * chunked 增量分块收拢（ChunkedFraming）；二者共存 chunked 优先 CL 忽略
   * （RFC 7230 §3.3.3 防 request smuggling）。upload 头区定即启动逐块流式落盘
   * （InboundUploadStream，二进制 body 不经文本解码保 sha256 原样，不全量 concat；
   * chunked upload 以元数据 size 为定长喂解码字节）；其余端点收拢完整 body 再路由。
   * Content-Length 非法（NaN/负/超上限）立即 400 断；chunked malformed（非法 hex/
   * 缺 CRLF/解码超上限）fail-closed 400；body 总量超上限守卫拒收（防无限 body 撑爆）。
   */
  private handleMessage(conn: socket.TLSSocketConnection, state: ConnBuffer, message: ArrayBuffer): void {
    const chunk: Uint8Array = new Uint8Array(message);
    state.totalBytes += chunk.length;
    // 总量上限守卫：头区未终结按已收字节计（防无限头区），头区后按 body 字节计
    const bodyBytesSoFar: number = state.headerEnd < 0 ? state.totalBytes : state.totalBytes - state.headerEnd;
    if (bodyBytesSoFar > HTTP_BODY_LIMIT_BYTES) {
      if (!state.processed) {
        state.processed = true;
        this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
      }
      return;
    }
    if (state.headerEnd < 0) {
      state.chunks.push(chunk);
      const text: string = decodeUtf8(concatChunks(state.chunks));
      const boundary: number = text.indexOf(HEADER_END);
      if (boundary < 0) {
        return;
      }
      const lines: string[] = text.substring(0, boundary).split('\r\n');
      const requestLine: string[] = lines[0].split(' ');
      state.method = requestLine.length > 0 ? requestLine[0] : '';
      state.path = requestLine.length > 1 ? requestLine[1] : '';
      state.contentLength = -1;
      let clInvalid: boolean = false;
      let teChunked: boolean = false;
      for (let i = 1; i < lines.length; i++) {
        const lower: string = lines[i].toLowerCase();
        if (lower.startsWith(CONTENT_LENGTH_KEY)) {
          const parsed: number = Number(lower.substring(CONTENT_LENGTH_KEY.length).trim());
          if (contentLengthAcceptable(parsed)) {
            state.contentLength = parsed;
          } else {
            clInvalid = true;
          }
        } else if (lower.startsWith(TRANSFER_ENCODING_KEY)) {
          if (transferEncodingIsChunked(lower.substring(TRANSFER_ENCODING_KEY.length))) {
            teChunked = true;
          }
        }
      }
      // 头区为 ASCII，字符偏移即字节偏移
      state.headerEnd = boundary + 4;
      // CL 共存优先序（resolveBodyFraming 单源）：chunked 优先 CL 忽略防 smuggling
      const framing: BodyFraming = resolveBodyFraming(teChunked, state.contentLength);
      state.transferChunked = framing.useChunked;
      state.contentLength = framing.contentLength;
      if (framing.useChunked) {
        clInvalid = false;
        state.chunkedState = createChunkedState();
        state.chunkedDecoded = [];
      }
      if (clInvalid) {
        state.processed = true;
        this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
        return;
      }
      const full: Uint8Array = concatChunks(state.chunks);
      const leftover: Uint8Array = full.subarray(state.headerEnd);
      if (teChunked) {
        // chunked 框：头区后原始字节（含分块框架）经增量解码喂入；chunks 不再累积
        state.chunks = [];
        if (this.tryStartUploadStream(conn, state)) {
          if (state.upload !== null && leftover.length > 0) {
            this.feedChunkedBody(conn, state, leftover);
          }
          return;
        }
        if (leftover.length > 0) {
          this.feedChunkedBody(conn, state, leftover);
        }
        return;
      }
      // Content-Length 框：upload 流式分支（头区定长即启动逐块落盘，token/会话闸前置）
      if (this.tryStartUploadStream(conn, state)) {
        if (state.upload !== null) {
          state.chunks = [];
          this.touchSessionActivity(state.uploadSessionId);
          state.upload.feed(leftover);
        }
        return;
      }
      this.completeNonUpload(conn, state);
      return;
    }
    // 头区已解析：chunked 增量解码喂入
    if (state.transferChunked) {
      this.feedChunkedBody(conn, state, chunk);
      return;
    }
    // Content-Length 框：upload 逐块喂入流式落盘
    if (state.upload !== null) {
      this.touchSessionActivity(state.uploadSessionId);
      state.upload.feed(chunk);
      return;
    }
    state.chunks.push(chunk);
    this.completeNonUpload(conn, state);
  }

  /**
   * chunked body 增量喂入（头区后原始字节）：feedChunked 推进解码——malformed
   * fail-closed 400（upload 在途则 abort）；upload 路由解码字节流式喂入落盘
   * （定长取元数据 size，settlement 经流回调）；非 upload 收拢解码字节，complete
   * （last-chunk+trailer 空行已消费）即拼接路由 serveRequest。终止符 0\r\n\r\n
   * 归 body 一部分消费，不当独立请求线（防终止符被误解析为新请求）。
   */
  private feedChunkedBody(conn: socket.TLSSocketConnection, state: ConnBuffer, raw: Uint8Array): void {
    const decoder: ChunkedState | null = state.chunkedState;
    if (decoder === null) {
      return;
    }
    const result = feedChunked(decoder, raw, HTTP_BODY_LIMIT_BYTES);
    if (result.status === 'malformed') {
      const hadUpload: boolean = state.upload !== null;
      if (hadUpload) {
        state.upload!.abort();
        state.upload = null;
      }
      if (!state.processed || hadUpload) {
        state.processed = true;
        this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
      }
      return;
    }
    if (state.upload !== null) {
      if (result.produced.length > 0) {
        this.touchSessionActivity(state.uploadSessionId);
        state.upload.feed(result.produced);
      }
      return;
    }
    if (result.produced.length > 0) {
      state.chunkedDecoded.push(result.produced);
    }
    if (result.status === 'complete' && !state.processed) {
      state.processed = true;
      const bodyBytes: Uint8Array = concatChunks(state.chunkedDecoded);
      this.serveRequest(conn, state, bodyBytes).catch((err: BusinessError) => {
        this.log(`conn#${conn.clientId} 响应失败: ${(err as Error).message}`);
      });
    }
  }

  /** 非 upload 端点：Content-Length 定长 body 满足即收拢路由（无 CL 视 body 空）。 */
  private completeNonUpload(conn: socket.TLSSocketConnection, state: ConnBuffer): void {
    const bodyReceived: number = state.totalBytes - state.headerEnd;
    const complete: boolean = state.contentLength < 0 ? true : bodyReceived >= state.contentLength;
    if (!complete || state.processed) {
      return;
    }
    state.processed = true;
    const full: Uint8Array = concatChunks(state.chunks);
    const bodyLen: number = state.contentLength < 0 ? 0 : state.contentLength;
    const bodyBytes: Uint8Array = full.subarray(state.headerEnd, state.headerEnd + bodyLen);
    this.serveRequest(conn, state, bodyBytes).catch((err: BusinessError) => {
      this.log(`conn#${conn.clientId} 响应失败: ${(err as Error).message}`);
    });
  }

  /** 同步上下文响应（火忘，异常入日志）。 */
  private respondAsync(conn: socket.TLSSocketConnection, status: number, contentType: string, body: string): void {
    this.respond(conn, status, contentType, body).catch((err: BusinessError): void => {
      this.log(`conn#${conn.clientId} 响应失败: ${(err as Error).message}`);
    });
  }

  private async respond(conn: socket.TLSSocketConnection, status: number, contentType: string,
    body: string): Promise<void> {
    // 对端先闭守卫（Connection:close 对端收请求即 FIN/RST）：native 摘连接表后
    // send/close 必回 TLS_ERR_SYS_EINVAL「Invalid system argument」（tls_socket_server
    // .cpp Send/Close clientId 查表失败语义）。连接已不在表＝对端已闭，响应无意义
    // 跳过；残余竞态（守卫后对端即闭）经 try/catch 静默——非己码错，平台 EINVAL 承袭。
    if (!this.conns.has(conn.clientId)) {
      return;
    }
    try {
      await conn.send(buildHttpResponse(status, contentType, body));
    } catch (err) {
      return;
    }
    try {
      await conn.close();
    } catch (err) {
      // send 后对端即闭致 close EINVAL：良性（响应已送达），静默不噪声
    }
  }

  /**
   * upload 流式启动：路由/token/会话/文件闸前置（头区定长即判，不等 body）。
   * 合法→建 InboundUploadStream 逐块落盘（settlement 回调收尾）；非法→即时
   * 400/403 拒。返回 true=upload 路由已处置（流式或拒），false=非 upload 路由。
   */
  private tryStartUploadStream(conn: socket.TLSSocketConnection, state: ConnBuffer): boolean {
    if (!(state.method === 'POST' && state.path.startsWith(V2_API_PREFIX + 'upload'))) {
      return false;
    }
    const handler = this.handler;
    const route: UploadRoute | null = uploadRequestRoute(state.path);
    if (route === null) {
      state.processed = true;
      this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
      return true;
    }
    const uploadRoute: UploadRoute = route;
    if (!uploadTokenValid(uploadRoute.sessionId, uploadRoute.fileId, uploadRoute.token, this.activeTokens)) {
      state.processed = true;
      this.respondAsync(conn, 403, TEXT_CONTENT_TYPE, '');
      return true;
    }
    const session: InboundSession | undefined = this.sessions.get(uploadRoute.sessionId);
    if (session === undefined || handler === null) {
      state.processed = true;
      this.respondAsync(conn, 403, TEXT_CONTENT_TYPE, '');
      return true;
    }
    const inbound: InboundSession = session;
    let fileMeta: FileMetadata | null = null;
    for (const file of inbound.files) {
      if (file.id === uploadRoute.fileId) {
        fileMeta = file;
        break;
      }
    }
    if (fileMeta === null) {
      state.processed = true;
      this.respondAsync(conn, 403, TEXT_CONTENT_TYPE, '');
      return true;
    }
    const meta: FileMetadata = fileMeta;
    // fileName 门卫（与 Web 上传共用 isSafeUploadFileName 单源）：staging joinPath
    // 直拼文件名，空串/独立 '.'/'..'/分隔符即穿越落盘根或 rename 失败→400 断连
    if (!isSafeUploadFileName(meta.fileName)) {
      state.processed = true;
      this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
      return true;
    }
    const dir: string = handler.stagingPath(inbound.request, uploadRoute.fileId);
    // chunked upload 无 Content-Length，定长取元数据 size（prepare-upload 自述）；
    // CL 框取 Content-Length（无 CL 视 0）
    const expectedSize: number = state.transferChunked ? meta.size :
      (state.contentLength < 0 ? 0 : state.contentLength);
    state.uploadSessionId = uploadRoute.sessionId;
    this.touchSessionActivity(uploadRoute.sessionId);
    const stream: InboundUploadStream = new InboundUploadStream(new DeviceStagingEnv(), dir, meta.fileName,
      meta.sha256, expectedSize, HTTP_BODY_LIMIT_BYTES,
      (result: UploadStreamResult): void => {
        state.uploadSettled = true;
        this.settleUpload(conn, uploadRoute, inbound, meta, expectedSize, result);
      },
      // 链内增量进度（写盘后回调，流内 ≥5% 步进闸控频）：99 钳，100 保留
      // settleUpload 收尾；事件级节流由 TransferMachine 既有 100ms 闸承载，
      // 零定长不报增量
      (written: number): void => {
        const progressHandler: IncomingTransferHandler | null = this.handler;
        if (progressHandler !== null) {
          progressHandler.onProgress(uploadRoute.sessionId, uploadRoute.fileId,
            uploadProgressPercent(written, expectedSize));
        }
      });
    state.upload = stream;
    state.processed = true;
    this.log(`conn#${conn.clientId} upload ${uploadRoute.fileId} 流式落盘定长 ${expectedSize}B`);
    return true;
  }

  /**
   * upload 流式收尾：completed 且 sha256 符→落盘摘要入会话+完成回调+204；
   * 失败判定经 uploadFailureNotice 单源（422 sha256 不符/400 超定长/500 写盘异常）
   * →摘表（activeTokens/sessions 同删，终态一次性防回收扫描二次触发）+通知
   * handler.onFailed+回对应状态码。校验不符不删落盘文件仅标记（B 稿 §2）。
   * 整体 try/catch 必达终态：收尾同步段异常（回调/表操作抛出）→摘表+onFailed
   * （settle_error）+500 响应必达——异常吞+204 永不发的吞没通道不设（收尾链
   * continuation 内 catch 已 settled no-op，须在此处封口）。
   */
  private settleUpload(conn: socket.TLSSocketConnection, route: UploadRoute, session: InboundSession,
    fileMeta: FileMetadata, expectedSize: number, result: UploadStreamResult): void {
    const handler = this.handler;
    try {
      if (result.outcome === 'completed' && result.staging !== null && result.staging.sha256Matched) {
        const staged: StagingResult = result.staging;
        const saved: SavedFileSummary = {
          fileId: fileMeta.id,
          fileName: fileMeta.fileName,
          finalPath: staged.finalPath,
          size: expectedSize,
          sha256Hex: staged.sha256Hex
        };
        session.completed.set(route.fileId, saved);
        if (handler !== null) {
          handler.onProgress(route.sessionId, route.fileId, 100);
          const tokenMap: Map<string, string> | undefined = this.activeTokens.get(route.sessionId);
          if (tokenMap !== undefined && session.completed.size === tokenMap.size) {
            handler.onCompleted(route.sessionId, Array.from(session.completed.values()));
            this.activeTokens.delete(route.sessionId);
            this.sessions.delete(route.sessionId);
          }
        }
        this.respondAsync(conn, 204, TEXT_CONTENT_TYPE, '');
        return;
      }
      const sha256Matched: boolean = result.staging !== null ? result.staging.sha256Matched : false;
      const notice: UploadFailureNotice = uploadFailureNotice(result.outcome, sha256Matched, result.errorText);
      if (notice.notifyFailed) {
        this.activeTokens.delete(route.sessionId);
        this.sessions.delete(route.sessionId);
        if (handler !== null) {
          handler.onFailed(route.sessionId, notice.reason);
        }
      }
      this.respondAsync(conn, notice.statusCode, TEXT_CONTENT_TYPE, '');
    } catch (err) {
      this.activeTokens.delete(route.sessionId);
      this.sessions.delete(route.sessionId);
      if (handler !== null) {
        try {
          handler.onFailed(route.sessionId, 'settle_error');
        } catch (nestedErr) {
          // 终态通知异常不外溢——500 响应仍必达
        }
      }
      this.respondAsync(conn, 500, TEXT_CONTENT_TYPE, '');
    }
  }

  private async serveRequest(conn: socket.TLSSocketConnection, state: ConnBuffer,
    bodyBytes: Uint8Array): Promise<void> {
    const identity = this.identity;
    const handler = this.handler;
    const registry = this.registry;
    if (identity === null || handler === null || registry === null) {
      return;
    }
    const method: string = state.method;
    const path: string = state.path;
    this.log(requestLogLine(conn.clientId, method, path, bodyBytes.length));
    if (method === 'GET' && isInfoRequestPath(path)) {
      const payload: string = this.ownInfoPayload !== null ?
        this.ownInfoPayload(identity.fingerprintHex, this.deviceModel, false) : '{}';
      await this.respond(conn, 200, JSON_CONTENT_TYPE, payload);
      return;
    }
    if (method === 'POST' && path === V2_API_PREFIX + 'register') {
      const info: DeviceInfo | null = deviceInfoFromJson(decodeUtf8(bodyBytes));
      const ownPayload: string = this.ownInfoPayload !== null ?
        this.ownInfoPayload(identity.fingerprintHex, this.deviceModel, false) : '{}';
      // 双向：回 200+本机 DeviceInfo JSON（protocol.md「双向」+ macOS 母本同形态）
      const prepared: PreparedResponse = buildRegisterResponse(info, ownPayload);
      if (info !== null) {
        // 应用层 payload 身份闸先于 upsert 与事件发射：不索取客户端证书，身份取
        // payload 自述指纹，空 fail-closed 403（防把缺失当吻合）。
        if (registerPayloadRejectStatus(info.fingerprint) !== 0) {
          this.log(`register 指纹闸拒 ${info.alias}（payload 指纹空）`);
          await this.respond(conn, 403, TEXT_CONTENT_TYPE, '');
          return;
        }
        const remote: socket.NetAddress = await conn.getRemoteAddress();
        registry.upsert(info, remote.address);
        const received = this.onRegisterReceived;
        if (received !== null) {
          received(info, remote.address);
        }
        this.log(`register ${info.alias} fp=${info.fingerprint.slice(0, 8)}… from ${remote.address}`);
      }
      await this.respond(conn, prepared.statusCode,
        prepared.statusCode === 200 ? JSON_CONTENT_TYPE : TEXT_CONTENT_TYPE, prepared.body);
      return;
    }
    if (method === 'POST' && path.startsWith(V2_API_PREFIX + 'prepare-upload')) {
      await this.servePrepareUpload(conn, state, handler, registry, bodyBytes);
      return;
    }
    if (method === 'POST' && path.startsWith(V2_API_PREFIX + 'cancel')) {
      const sessionId: string | null = cancelRequestRoute(path);
      // 会话在表→摘表+通知；不在表（已终态摘表/未知）→幂等跳过不通知
      // （空闲回收/失败摘表后对端迟到 cancel 静默容错，coordinator no-op 双保险）
      if (sessionId !== null && this.sessions.has(sessionId)) {
        this.activeTokens.delete(sessionId);
        this.sessions.delete(sessionId);
        handler.onCancelled(sessionId);
      }
      await this.respond(conn, 204, TEXT_CONTENT_TYPE, '');
      return;
    }
    await this.respond(conn, 404, TEXT_CONTENT_TYPE, '');
  }

  private async servePrepareUpload(conn: socket.TLSSocketConnection, state: ConnBuffer,
    handler: IncomingTransferHandler, registry: PeerRegistry, bodyBytes: Uint8Array): Promise<void> {
    const parsed: PrepareUploadRequest | null = parsePrepareUploadRequest(decodeUtf8(bodyBytes));
    const submittedPin: string | null = extractPin(state.path);
    const pinOk: boolean = this.pinGate !== null ? this.pinGate(submittedPin) : true;
    const senderFingerprint: string = parsed !== null ? parsed.info.fingerprint : '';
    const securityInputs: RouteSecurityInputs = {
      // payload 身份：不索取客户端证书，钉扎取 payload 自述指纹非空（空 fail-closed 403）
      fingerprintPresent: senderFingerprint.trim() !== '',
      pinOk: pinOk,
      parsedRequest: parsed,
      bodyBytes: bodyBytes.length
    };
    const rejectStatus: number = routePrepareUploadSecurity(securityInputs);
    if (rejectStatus !== 0 || parsed === null) {
      await this.respond(conn, rejectStatus !== 0 ? rejectStatus : 400, TEXT_CONTENT_TYPE, '');
      return;
    }
    const remote: socket.NetAddress = await conn.getRemoteAddress();
    const request: IncomingRequest = {
      sender: parsed.info,
      remoteAddress: remote.address,
      files: parsed.files,
      submittedPin: submittedPin
    };
    registry.upsert(request.sender, remote.address);
    const sessionId: string = generateToken();
    const authorization: AuthorizationResult = handler.authorize(request);
    if (authorization.decision === AuthorizationDecision.AWAIT_DECISION) {
      const resolver = this.decisionResolver;
      if (resolver === null) {
        await this.awaitDecisionTimeout(conn, sessionId, request);
        return;
      }
      const outcome: AuthorizationResult | null = await awaitDecisionOutcome(
        (): Promise<AuthorizationResult | null> => resolver(sessionId, request),
        INCOMING_DECISION_TIMEOUT_SECS * 1000);
      if (outcome === null) {
        // 决策超时（resolver 挂起超时/resolve null/reject 归一）→入史+403
        this.notifyDeclined(request, retryFailureReason(true));
        await this.respond(conn, 403, TEXT_CONTENT_TYPE, '');
        return;
      }
      await this.establishSession(conn, sessionId, request, outcome);
      return;
    }
    await this.establishSession(conn, sessionId, request, authorization);
  }

  /**
   * 会话建立与响应（即时放行与决策完成双路径同点）：buildPrepareUploadResponse
   * 200→登记 token 表+onSessionEstablished 通知 handler（机器登记唯一通知口，
   * sessions.set 前）+建会话（lastActivityAtMs 计时锚）；非 200（拒绝/空接受集）→
   * 403 不建会话不通知。REJECT（门卫拒/用户拒绝）经 declinedReasonForAuthorization
   * 单源判定通知 onDeclined 入史（declined 纯历史，与 N1 拒收事件并存）；
   * 空接受集与安全预检拒不入史（母本 finishDeclined 仅用户决策路径同语义）。
   */
  private async establishSession(conn: socket.TLSSocketConnection, sessionId: string,
    request: IncomingRequest, authorization: AuthorizationResult): Promise<void> {
    const prepared: PreparedResponse = buildPrepareUploadResponse(authorization, sessionId);
    if (prepared.statusCode === 200) {
      const tokenMap: Map<string, string> = new Map();
      for (const file of authorization.acceptedFiles) {
        tokenMap.set(file.fileId, file.token);
      }
      this.activeTokens.set(sessionId, tokenMap);
      const established = this.onSessionEstablished;
      if (established !== null) {
        established(sessionId, request);
      }
      const session: InboundSession = {
        request: request,
        files: request.files,
        completed: new Map(),
        lastActivityAtMs: Date.now()
      };
      this.sessions.set(sessionId, session);
    } else {
      const declinedReason: string | null = declinedReasonForAuthorization(authorization);
      if (declinedReason !== null) {
        this.notifyDeclined(request, declinedReason);
      }
    }
    await this.respond(conn, prepared.statusCode, JSON_CONTENT_TYPE, prepared.body);
  }

  /** 拒绝入史通知（钩子未注入静默跳过）：reason 为常量码值，零 PIN 值。 */
  private notifyDeclined(request: IncomingRequest, reason: string): void {
    const declined = this.onDeclined;
    if (declined !== null) {
      declined(request, reason);
    }
  }

  /**
   * AWAIT_DECISION 纯超时收尾（decisionResolver 未注入形态）：挂 awaiting_acceptance
   * 60s 超时→declined（decision_timeout）→onDeclined 入史+403。交互决策注入
   * 形态经 awaitDecisionOutcome 竞态单源收尾（见 servePrepareUpload）。
   */
  private async awaitDecisionTimeout(conn: socket.TLSSocketConnection, sessionId: string,
    request: IncomingRequest): Promise<void> {
    const machine: TransferMachine = new TransferMachine(sessionId,
      (kind: TransferEventKind, sequence: number, payload: string): void => {
        this.log(`await#${sessionId} ${kind} ${payload}`);
      }, null);
    await new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, INCOMING_DECISION_TIMEOUT_SECS * 1000);
    });
    if (decisionTimedOut(machine.enteredAwaitingAtMs(), Date.now())) {
      machine.finishDeclined(retryFailureReason(true));
      this.notifyDeclined(request, retryFailureReason(true));
    }
    await this.respond(conn, 403, TEXT_CONTENT_TYPE, '');
  }

}
