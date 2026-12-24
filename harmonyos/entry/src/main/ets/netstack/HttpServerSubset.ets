/**
 * 传输服务器子集（LocalSend v2.2 传输面，netstack 设备 API 薄壳）：
 * TLSSocketServer bind 0.0.0.0:53317 + isBidirectionalAuthentication 强制对端
 * 出示证书，getRemoteCertificate 提取指纹；逐连接按字节收拢完整请求
 * （Content-Length 定长，二进制 upload body 不经文本解码），五端点路由
 * info/register/prepare-upload/upload/cancel；Connection: close 逐请求即关。
 * 安全门判序消费 HttpWire.routePrepareUploadSecurity（403 指纹先于 401 PIN），
 * 门卫决策委托 handler.authorize（其内合成 evaluateAccess 四档）；AWAIT_DECISION
 * 经 decisionResolver 注入交互决策，awaitDecisionOutcome 60s 竞态单源收尾
 * （超时/拒绝→declined 403）。会话建立经 onSessionEstablished 通知 handler
 * （即时放行与决策完成双路径同点），失败/空闲回收摘表终态一次性。
 * 门卫拒/用户拒绝/决策超时经 onDeclined 通知入史（declined/decision_timeout
 * 纯历史无会话机器；安全预检拒不入史，母本 finishDeclined 仅用户决策同语义）。
 * 日志经注入回调（netstack 零 PocLog 直依），请求日志 path 经 sanitizeLogPath
 * 遮蔽 pin query 值（Constraint 3 PIN 零外露）。运行时互操作挂真机（模拟器
 * TLSSocketServer connect 回调平台缺陷）。
 */
import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DeviceInfo, TRANSFER_PORT, deviceInfoFromJson } from '../core/discovery/DeviceInfo';
import { PeerRegistry } from '../core/discovery/PeerRegistry';
import { IdentitySource } from '../core/identity/IdentitySource';
import { fingerprintsMatch } from '../core/identity/Fingerprint';
import { FileMetadata, PrepareUploadRequest, parsePrepareUploadRequest, generateToken } from '../core/transfer/ProtocolMessages';
import { StagingResult } from '../core/transfer/Staging';
import { InboundUploadStream, UploadStreamResult } from '../core/transfer/InboundUploadStream';
import { IncomingTransferHandler, IncomingRequest, AuthorizationDecision, AuthorizationResult,
  SavedFileSummary } from '../policy/IncomingTransferHandler';
import { TransferMachine, TransferEventKind } from '../core/session/TransferMachine';
import { INCOMING_DECISION_TIMEOUT_SECS, decisionTimedOut, retryFailureReason } from '../core/session/RetrySpec';
import { decodeUtf8 } from '../core/Text';
import { CryptoDigestSource, fingerprintOfEncodingBlob } from './CertDigest';
import { DeviceStagingEnv } from './DeviceStagingEnv';
import { isSafeUploadFileName } from '../runtime/WebShareLogic';
import { buildHttpResponse, V2_API_PREFIX, UploadRoute, uploadRequestRoute,
  cancelRequestRoute, RouteSecurityInputs, routePrepareUploadSecurity, PreparedResponse,
  buildPrepareUploadResponse, buildRegisterResponse, uploadTokenValid, awaitFingerprintFailClosed,
  contentLengthAcceptable, isInfoRequestPath, HTTP_BODY_LIMIT_BYTES } from './HttpWire';

const JSON_CONTENT_TYPE = 'application/json';
const TEXT_CONTENT_TYPE = 'text/plain; charset=utf-8';
const HEADER_END = '\r\n\r\n';
const CONTENT_LENGTH_KEY = 'content-length:';
// 指纹就绪等待上限：超时置空走 403（fail-closed），防 getRemoteCertificate 挂起拖死请求
const FINGERPRINT_WAIT_TIMEOUT_MS = 5000;
// 入站会话空闲过期钉值：接受后 300s 未 upload 即回收（failed 终态 session_idle_timeout）
export const INBOUND_SESSION_IDLE_TIMEOUT_SECS = 300;
// 空闲会话回收扫描周期
const IDLE_RECLAIM_SCAN_INTERVAL_MS = 60000;

interface ConnBuffer {
  chunks: Uint8Array[];
  totalBytes: number;
  headerEnd: number;
  contentLength: number;
  method: string;
  path: string;
  fingerprintPending: Promise<string>;
  processed: boolean;
  upload: InboundUploadStream | null;
}

interface InboundSession {
  request: IncomingRequest;
  files: FileMetadata[];
  completed: Map<string, SavedFileSummary>;
  acceptedAtMs: number;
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
 * 入站会话空闲过期判定：接受后 now-accepted >= 300s 即过期（超时=failed 终态
 * session_idle_timeout，无对端意志表达不入 cancelled）。
 */
export function inboundSessionExpired(acceptedAtMs: number, nowMs: number): boolean {
  return nowMs - acceptedAtMs >= INBOUND_SESSION_IDLE_TIMEOUT_SECS * 1000;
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
  private idleReclaimTimer: number = -1;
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
   */
  async start(identity: IdentitySource, handler: IncomingTransferHandler, registry: PeerRegistry,
    pinGate: (submittedPin: string | null) => boolean, deviceModel: string,
    ownInfoPayload: (fingerprint: string, model: string, announce: boolean) => string,
    log: (line: string) => void,
    decisionResolver: ((sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>) | null,
    onSessionEstablished: ((sessionId: string, request: IncomingRequest) => void) | null,
    onDeclined: ((request: IncomingRequest, reason: string) => void) | null = null): Promise<void> {
    if (this.running) {
      return;
    }
    const server: socket.TLSSocketServer = socket.constructTLSSocketServerInstance();
    server.on('connect', (conn: socket.TLSSocketConnection) => {
      this.handleConnect(conn);
    });
    server.on('error', (err: BusinessError) => {
      this.log(`error: ${(err as Error).message}`);
    });
    const secure: socket.TLSSecureOptions = {
      cert: identity.certPem,
      key: identity.keyPem,
      isBidirectionalAuthentication: true
    };
    const listenOptions: socket.TLSConnectOptions = {
      address: { address: '0.0.0.0', port: TRANSFER_PORT },
      secureOptions: secure
    };
    await server.listen(listenOptions);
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
    this.running = true;
    this.idleReclaimTimer = setInterval((): void => {
      this.reclaimIdleSessions();
    }, IDLE_RECLAIM_SCAN_INTERVAL_MS);
    this.log(`listen 0.0.0.0:${TRANSFER_PORT} 双向认证=强制客户端证书`);
  }

  isRunning(): boolean {
    return this.running;
  }

  stop(): void {
    if (this.idleReclaimTimer >= 0) {
      clearInterval(this.idleReclaimTimer);
      this.idleReclaimTimer = -1;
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
    this.running = false;
    this.log('已停止');
  }

  /**
   * 空闲会话回收扫描：接受后 300s 未 upload 的会话过期→failed 终态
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
      if (inboundSessionExpired(session.acceptedAtMs, now)) {
        this.activeTokens.delete(sessionId);
        this.sessions.delete(sessionId);
        if (handler !== null) {
          handler.onFailed(sessionId, 'session_idle_timeout');
        }
      }
    }
  }

  private handleConnect(conn: socket.TLSSocketConnection): void {
    const state: ConnBuffer = {
      chunks: [],
      totalBytes: 0,
      headerEnd: -1,
      contentLength: -1,
      method: '',
      path: '',
      fingerprintPending: Promise.resolve(''),
      processed: false,
      upload: null
    };
    this.conns.set(conn.clientId, state);
    this.log(`conn#${conn.clientId} 接入`);
    // 指纹提取 Promise 挂连接态：prepare-upload 入口 await 就绪，消除
    // 「请求先于指纹 resolve 到达→空指纹误 403」竞态
    state.fingerprintPending = this.extractRemoteFingerprint(conn);
    conn.on('message', (info: socket.SocketMessageInfo) => {
      this.handleMessage(conn, state, info.message);
    });
    conn.on('close', () => {
      if (state.upload !== null) {
        state.upload.abort();
      }
      this.conns.delete(conn.clientId);
    });
    conn.on('error', (err: BusinessError) => {
      this.log(`conn#${conn.clientId} error: ${(err as Error).message}`);
      if (state.upload !== null) {
        state.upload.abort();
      }
      this.conns.delete(conn.clientId);
    });
  }

  /**
   * 提取对端证书指纹（E2 接收侧强制）：取证书失败显式打点呈报（安全面降级
   * 禁静默），指纹置空使 prepare-upload 安全门恒 403。
   */
  private async extractRemoteFingerprint(conn: socket.TLSSocketConnection): Promise<string> {
    try {
      const raw: socket.X509CertRawData = await conn.getRemoteCertificate();
      const fingerprint: string = await fingerprintOfEncodingBlob(raw, new CryptoDigestSource());
      this.log(`conn#${conn.clientId} 远端证书指纹 ${fingerprint.slice(0, 16)}…`);
      return fingerprint;
    } catch (err) {
      this.log(`conn#${conn.clientId} 取远端证书失败（指纹置空，prepare-upload 将 403）: ${(err as Error).message}`);
      return '';
    }
  }

  /**
   * 按字节收拢请求：头区（ASCII）解析一次定 method/path/Content-Length。
   * upload 头区定长即启动逐块流式落盘（InboundUploadStream，二进制 body 不经
   * 文本解码保 sha256 原样，不全量 concat）；其余端点按 Content-Length 定长收拢
   * 完整 body 再路由。Content-Length 非法（NaN/负/超上限）立即 400 断；body
   * 总量超上限守卫拒收（恶意无限 body 撑爆防护）。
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
      for (let i = 1; i < lines.length; i++) {
        const lower: string = lines[i].toLowerCase();
        if (lower.startsWith(CONTENT_LENGTH_KEY)) {
          const parsed: number = Number(lower.substring(CONTENT_LENGTH_KEY.length).trim());
          if (contentLengthAcceptable(parsed)) {
            state.contentLength = parsed;
          } else {
            clInvalid = true;
          }
        }
      }
      // 头区为 ASCII，字符偏移即字节偏移
      state.headerEnd = boundary + 4;
      if (clInvalid) {
        state.processed = true;
        this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
        return;
      }
      // upload 流式分支：头区定长即启动逐块落盘（token/会话闸前置）
      if (this.tryStartUploadStream(conn, state)) {
        if (state.upload !== null) {
          const full: Uint8Array = concatChunks(state.chunks);
          const leftover: Uint8Array = full.subarray(state.headerEnd);
          state.chunks = [];
          state.upload.feed(leftover);
        }
        return;
      }
      this.completeNonUpload(conn, state);
      return;
    }
    // 头区已解析：upload 逐块喂入流式落盘
    if (state.upload !== null) {
      state.upload.feed(chunk);
      return;
    }
    state.chunks.push(chunk);
    this.completeNonUpload(conn, state);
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
    await conn.send(buildHttpResponse(status, contentType, body));
    await conn.close();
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
    const expectedSize: number = state.contentLength < 0 ? 0 : state.contentLength;
    const stream: InboundUploadStream = new InboundUploadStream(new DeviceStagingEnv(), dir, meta.fileName,
      meta.sha256, expectedSize, HTTP_BODY_LIMIT_BYTES,
      (result: UploadStreamResult): void => {
        this.settleUpload(conn, uploadRoute, inbound, meta, expectedSize, result);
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
   */
  private settleUpload(conn: socket.TLSSocketConnection, route: UploadRoute, session: InboundSession,
    fileMeta: FileMetadata, expectedSize: number, result: UploadStreamResult): void {
    const handler = this.handler;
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
        const remote: socket.NetAddress = await conn.getRemoteAddress();
        registry.upsert(info, remote.address);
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
    // 入口 await 指纹就绪（超时/失败置空走既有 403，fail-closed 方向不变）
    const remoteFingerprint: string = await awaitFingerprintFailClosed(state.fingerprintPending, FINGERPRINT_WAIT_TIMEOUT_MS);
    const parsed: PrepareUploadRequest | null = parsePrepareUploadRequest(decodeUtf8(bodyBytes));
    const submittedPin: string | null = extractPin(state.path);
    const pinOk: boolean = this.pinGate !== null ? this.pinGate(submittedPin) : true;
    const senderFingerprint: string = parsed !== null ? parsed.info.fingerprint : '';
    const securityInputs: RouteSecurityInputs = {
      fingerprintMatches: fingerprintsMatch(remoteFingerprint, senderFingerprint),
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
   * sessions.set 前）+建会话（acceptedAtMs 计时锚）；非 200（拒绝/空接受集）→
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
        acceptedAtMs: Date.now()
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
