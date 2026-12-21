/**
 * 传输服务器子集（LocalSend v2.2 传输面，netstack 设备 API 薄壳）：
 * TLSSocketServer bind 0.0.0.0:53317 + isBidirectionalAuthentication 强制对端
 * 出示证书，getRemoteCertificate 提取指纹；逐连接按字节收拢完整请求
 * （Content-Length 定长，二进制 upload body 不经文本解码），五端点路由
 * info/register/prepare-upload/upload/cancel；Connection: close 逐请求即关。
 * 安全门判序消费 HttpWire.routePrepareUploadSecurity（403 指纹先于 401 PIN），
 * 门卫决策委托 handler.authorize（其内合成 evaluateAccess 四档）；AWAIT_DECISION
 * 挂 awaiting_acceptance 60s 超时链路（交互式接受/拒绝决策注入归阶段 3 UI 装配）。
 * 日志经注入回调（netstack 零 PocLog 直依）。运行时互操作挂真机（模拟器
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
  // 接受后会话/token 的超时清理归阶段 3 接线（当前仅 cancel 与全文件完成时摘表，
  // 接受后长期未 upload 的会话无超时回收——M4 阶段 3 消除）
  private activeTokens: Map<string, Map<string, string>> = new Map();
  private sessions: Map<string, InboundSession> = new Map();

  /**
   * ownInfoPayload 注入本机 DeviceInfo 构造器（alias/port 配置单源在调用方，
   * 与 MulticastAnnouncer.announcePayload 同构）——/info 端点据此回本机信息。
   */
  async start(identity: IdentitySource, handler: IncomingTransferHandler, registry: PeerRegistry,
    pinGate: (submittedPin: string | null) => boolean, deviceModel: string,
    ownInfoPayload: (fingerprint: string, model: string, announce: boolean) => string,
    log: (line: string) => void): Promise<void> {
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
    this.running = true;
    this.log(`listen 0.0.0.0:${TRANSFER_PORT} 双向认证=强制客户端证书`);
  }

  isRunning(): boolean {
    return this.running;
  }

  stop(): void {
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
    this.running = false;
    this.log('已停止');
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
   * 不符→422（不删文件仅标记）；超定长/上限→400；写盘异常→onFailed+500。
   */
  private settleUpload(conn: socket.TLSSocketConnection, route: UploadRoute, session: InboundSession,
    fileMeta: FileMetadata, expectedSize: number, result: UploadStreamResult): void {
    const handler = this.handler;
    if (result.outcome === 'completed' && result.staging !== null) {
      const staged: StagingResult = result.staging;
      if (!staged.sha256Matched) {
        // 校验不符不删文件仅标记，422 由路由层回（B 稿 §2）；422 的
        // handler.onFailed 通知归阶段 3 接线（M3 阶段 3 消除，当前仅回 422）
        this.respondAsync(conn, 422, TEXT_CONTENT_TYPE, '');
        return;
      }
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
    if (result.outcome === 'oversize') {
      this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
      return;
    }
    if (handler !== null) {
      handler.onFailed(route.sessionId, result.errorText);
    }
    this.respondAsync(conn, 500, TEXT_CONTENT_TYPE, '');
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
    this.log(`conn#${conn.clientId} ${method} ${path}（body ${bodyBytes.length}B）`);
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
      if (sessionId !== null) {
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
      await this.awaitDecision(conn, sessionId);
      return;
    }
    const prepared: PreparedResponse = buildPrepareUploadResponse(authorization, sessionId);
    if (prepared.statusCode === 200) {
      const tokenMap: Map<string, string> = new Map();
      for (const file of authorization.acceptedFiles) {
        tokenMap.set(file.fileId, file.token);
      }
      this.activeTokens.set(sessionId, tokenMap);
      const session: InboundSession = {
        request: request,
        files: request.files,
        completed: new Map()
      };
      this.sessions.set(sessionId, session);
    }
    await this.respond(conn, prepared.statusCode, JSON_CONTENT_TYPE, prepared.body);
  }

  /**
   * AWAIT_DECISION 挂 awaiting_acceptance 60s 超时链路：超时=declined
   * （原因 decision_timeout）→403。交互式接受/拒绝决策注入归阶段 3 UI 装配
   * （handler 同步契约下当前可实装面为超时收尾）。M5 交互盲区：等待期间
   * 无接受/拒绝决策注入面，用户无法主动放行，仅能超时 declined——阶段 3 消除。
   */
  private async awaitDecision(conn: socket.TLSSocketConnection, sessionId: string): Promise<void> {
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
    }
    await this.respond(conn, 403, TEXT_CONTENT_TYPE, '');
  }

}
