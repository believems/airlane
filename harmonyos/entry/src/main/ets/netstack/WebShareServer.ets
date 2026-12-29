/**
 * Web 分享 53319 明文 HTTP 服务（netstack 设备薄壳，PocPlainHttpServer 转正）：
 * TCPSocketServer listen 0.0.0.0:53319 固定口（B 稿 §6，不配置）+每连接按字节
 * 收拢。Web 明文 HTTP+无客户端证书=协议规范形态（浏览器拒绝自签证书，
 * protocol.md 关键约束）——非 E2 降级；访问控制=口令/令牌门+接收门卫四档链路。
 *
 * 请求解析口径（I6）：非 upload 路由收完整请求（header+Content-Length 定长 body
 * 全量缓冲）后经 HttpWire.parseHttpRequest 一次成型（其为全请求解析器，body
 * 不完整恒 null，不可作流式驱动器）；upload 路由自行解析请求行+content-length
 * 头，body 分片流式喂 InboundUploadStream.feed 不全量缓冲（HttpServerSubset
 * handleMessage 同形态）；chunked→400（页面 JS ArrayBuffer 上传恒 Content-Length）。
 * 非流式响应经 buildHttpResponse；下载为文件流自构响应头+分块 send（长超时支持
 * 浏览器分钟级下载，B 稿 §8.3）。
 *
 * 门卫链路等价（C2-C4）：prepareUpload 经 deps.authorize（AppHost 桥两步——
 * decisionSessions 自登记+engine.webAuthorize 门卫四档评估先行）+awaitDecisionOutcome
 * 60s 决策超时单源；接受响应发出前 deps.establish（beginSession 登记 QUEUED 起步）；
 * upload 流式逐块 deps.progress，收尾 onProgress(100) 先行再 deps.settle；拒绝/
 * 超时 deps.declined 入史。会话簿 web- 前缀+逐文件令牌与 TLS 通道互不串。
 * 日志一律 /t/<redacted> 脱敏（Constraint 3，令牌本体不落日志）。
 * 运行时互操作挂真机（设备壳 host 不测，路由/门卫纯函数已钉死）。
 */
import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { SettingsSnapshot } from '../runtime/Snapshot';
import { WebShareFileView, WebSharePageInput, WebRoute, WebUploadRoute, WebTokenIndexRoute, WebDownloadRoute,
  webRouteOf, webPinAttempt, WebPinAttemptState, WebPinDecision, renderWebSharePageHtml, webPeerFingerprint,
  clampWebPinInput, WEB_SESSION_PREFIX, WEB_SHARE_PORT, takeWebAuthorizedToken, WebAuthorizedTokenTake,
  WebPageSessionEntry, pruneWebPageSessions, WEB_PAGE_SESSION_TTL_MS, WEB_PAGE_SESSION_MAX,
  pruneWebPinAttempts, pruneWebAuthorizedTokens, WEB_PIN_ATTEMPT_MAX, WEB_AUTHORIZED_TOKEN_MAX,
  isSafeUploadFileName } from '../runtime/WebShareLogic';
import { IncomingRequest, AuthorizationResult, AuthorizationDecision,
  SavedFileSummary } from '../policy/IncomingTransferHandler';
import { DeviceInfo } from '../core/discovery/DeviceInfo';
import { FileMetadata, makeFileMetadata, generateToken } from '../core/transfer/ProtocolMessages';
import { InboundUploadStream, UploadStreamResult } from '../core/transfer/InboundUploadStream';
import { StagingResult } from '../core/transfer/Staging';
import { DeviceStagingEnv } from './DeviceStagingEnv';
import { HttpRequestParts, parseHttpRequest, buildHttpResponse, contentLengthAcceptable,
  HTTP_BODY_LIMIT_BYTES, errorTextOf } from './HttpWire';
import { awaitDecisionOutcome, uploadFailureNotice, UploadFailureNotice } from './HttpServerSubset';
import { INCOMING_DECISION_TIMEOUT_SECS, retryFailureReason } from '../core/session/RetrySpec';
import { encodeUtf8, decodeUtf8 } from '../core/Text';

const JSON_CONTENT_TYPE = 'application/json';
const HTML_CONTENT_TYPE = 'text/html; charset=utf-8';
const TEXT_CONTENT_TYPE = 'text/plain; charset=utf-8';
const HEADER_END = '\r\n\r\n';
// 下载分块字节数（浏览器分钟级下载逐块 send，不全量缓冲）
const DOWNLOAD_CHUNK_BYTES = 65536;

/** Web 分享启停控制接口（引擎 EngineParts.webShare 件面消费）。 */
export interface WebShareControlFace {
  start(): Promise<void>;
  stop(): Promise<void>;
  isRunning(): boolean;
}

/** Web 上传收尾 completed 变体（saved 落盘摘要集，写回判定/入史同链）。 */
export interface WebShareSettleCompleted {
  kind: 'completed';
  saved: SavedFileSummary[];
}

/** Web 上传收尾 failed 变体（reason 失败码透传入史）。 */
export interface WebShareSettleFailed {
  kind: 'failed';
  reason: string;
}

/** Web 上传收尾判别联合（AppHost settle 桥按 kind 分流 onCompleted/onFailed）。 */
export type WebShareSettleOutcome = WebShareSettleCompleted | WebShareSettleFailed;

/**
 * Web 服务器依赖注入面（AppHost 装配闭包接引擎接收链）：authorize=decisionSessions
 * 自登记+engine.webAuthorize 两步桥（C2/C4）；establish/progress/declined=beginSession/
 * onProgress/recordDeclined 三钩（C3）；settle 按 kind 分流 onCompleted/onFailed；
 * recentFiles=stagingRoot 扫描 mtime 降序前 20（P2）；log 一律 /t/<redacted> 脱敏。
 */
export interface WebShareDeps {
  settings: () => SettingsSnapshot;
  recentFiles: () => WebShareFileView[];
  authorize: (sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>;
  establish: (sessionId: string, request: IncomingRequest) => void;
  progress: (sessionId: string, fileId: string, percent: number) => void;
  declined: (request: IncomingRequest, reason: string) => void;
  stagingPath: (request: IncomingRequest, fileId: string) => string;
  settle: (sessionId: string, outcome: WebShareSettleOutcome) => void;
  onEvent: (payload: string) => void;
  sha256Hex: (bytes: Uint8Array) => Promise<string>;
  clock: () => number;
  log: (line: string) => void;
}

/** 逐连接收拢态（upload 流式/非 upload 全量两形态共用）。 */
interface WebConnState {
  chunks: Uint8Array[];
  totalBytes: number;
  headerEnd: number;
  contentLength: number;
  expectedSize: number;
  method: string;
  path: string;
  headers: Record<string, string>;
  processed: boolean;
  upload: InboundUploadStream | null;
  uploadRoute: WebUploadRoute | null;
  uploadSession: WebUploadSession | null;
  bodyReceived: number;
  uploadSettled: boolean;
  remoteAddress: Promise<string>;
}

/** Web 上传会话簿条目（单文件一协商一令牌，web- 前缀与 TLS 通道隔离）。 */
interface WebUploadSession {
  request: IncomingRequest;
  fileId: string;
  fileName: string;
  size: number;
  sha256: string | null;
  token: string;
  ip: string;
}

/** 页面会话簿条目（渲染时下载列表快照+落盘根+渲染时刻戳，download 校验数据源；TTL+容量淘汰见 pruneWebPageSessions）。 */
interface WebPageSession extends WebPageSessionEntry {
  files: WebShareFileView[];
  dir: string;
}

/** prepare-web-upload 接受响应载荷（sessionId/fileId/token）。 */
interface WebPrepareResponse {
  sessionId: string;
  fileId: string;
  token: string;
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

function joinPath(dir: string, name: string): string {
  const separator: string = dir.endsWith('/') ? '' : '/';
  return `${dir}${separator}${name}`;
}

export class WebShareServer implements WebShareControlFace {
  private deps: WebShareDeps;
  private server: socket.TCPSocketServer | null = null;
  private conns: Map<number, WebConnState> = new Map();
  private running: boolean = false;
  // 口令/令牌尝试簿（错令牌与错口令同计数）+逐地址已授权令牌（令牌访客免输口令）
  private pinAttempts: Map<string, WebPinAttemptState> = new Map();
  private authorizedTokens: Map<string, string> = new Map();
  // 上传会话簿（逐文件令牌）+页面会话簿（下载列表快照，TTL+容量有界）
  private sessions: Map<string, WebUploadSession> = new Map();
  private pageSessions: Map<string, WebPageSession> = new Map();

  constructor(deps: WebShareDeps) {
    this.deps = deps;
  }

  async start(): Promise<void> {
    if (this.running) {
      return;
    }
    const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    server.on('connect', (conn: socket.TCPSocketConnection): void => {
      this.handleConnect(conn);
    });
    server.on('error', (err: BusinessError): void => {
      this.log(`error: ${errorTextOf(err as Error)}`);
    });
    const address: socket.NetAddress = { address: '0.0.0.0', port: WEB_SHARE_PORT };
    await server.listen(address);
    this.server = server;
    this.running = true;
    this.log(`listen 0.0.0.0:${WEB_SHARE_PORT} 明文 HTTP（协议规范形态）`);
  }

  isRunning(): boolean {
    return this.running;
  }

  /** 停止：off/close/会话簿清空（端口释放重绑语义）；close 异常容错不上抛。 */
  async stop(): Promise<void> {
    const server: socket.TCPSocketServer | null = this.server;
    if (server !== null) {
      server.off('connect');
      server.off('error');
      try {
        await server.close();
      } catch (err) {
        this.log(`close 失败: ${(err as Error).message}`);
      }
    }
    this.conns.clear();
    this.sessions.clear();
    this.pageSessions.clear();
    this.pinAttempts.clear();
    this.authorizedTokens.clear();
    this.server = null;
    this.running = false;
    this.log('已停止');
  }

  private handleConnect(conn: socket.TCPSocketConnection): void {
    const state: WebConnState = {
      chunks: [],
      totalBytes: 0,
      headerEnd: -1,
      contentLength: -1,
      expectedSize: 0,
      method: '',
      path: '',
      headers: {},
      processed: false,
      upload: null,
      uploadRoute: null,
      uploadSession: null,
      bodyReceived: 0,
      uploadSettled: false,
      remoteAddress: this.remoteAddressOf(conn)
    };
    this.conns.set(conn.clientId, state);
    conn.on('message', (info: socket.SocketMessageInfo): void => {
      this.handleMessage(conn, state, info.message);
    });
    conn.on('close', (): void => {
      this.abortUpload(state);
      this.conns.delete(conn.clientId);
    });
    conn.on('error', (err: BusinessError): void => {
      this.log(`conn#${conn.clientId} error: ${errorTextOf(err as Error)}`);
      this.abortUpload(state);
      this.conns.delete(conn.clientId);
    });
  }

  private async remoteAddressOf(conn: socket.TCPSocketConnection): Promise<string> {
    try {
      const remote: socket.NetAddress = await conn.getRemoteAddress();
      return remote.address;
    } catch (err) {
      return '';
    }
  }

  /**
   * 按字节收拢请求：头区解析一次定 method/path/Content-Length/transfer-encoding。
   * upload 头区定长即启动逐块流式落盘（不全量 concat）；其余路由按 Content-Length
   * 定长收拢完整 body 再经 parseHttpRequest 一次成型。chunked/非法 Content-Length→400；
   * body 总量超上限守卫拒收。
   */
  private handleMessage(conn: socket.TCPSocketConnection, state: WebConnState, message: ArrayBuffer): void {
    const chunk: Uint8Array = new Uint8Array(message);
    state.totalBytes += chunk.length;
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
      let chunked: boolean = false;
      for (let i = 1; i < lines.length; i++) {
        const colon: number = lines[i].indexOf(':');
        if (colon <= 0) {
          continue;
        }
        const key: string = lines[i].substring(0, colon).trim().toLowerCase();
        const value: string = lines[i].substring(colon + 1).trim();
        state.headers[key] = value;
        if (key === 'content-length') {
          const parsed: number = Number(value);
          if (contentLengthAcceptable(parsed)) {
            state.contentLength = parsed;
          } else {
            clInvalid = true;
          }
        }
        if (key === 'transfer-encoding' && value.toLowerCase() === 'chunked') {
          chunked = true;
        }
      }
      // 头区为 ASCII，字符偏移即字节偏移
      state.headerEnd = boundary + 4;
      // chunked→400（页面 JS ArrayBuffer 恒 Content-Length）；非法 Content-Length→400
      if (chunked || clInvalid) {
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
          state.bodyReceived += leftover.length;
          state.upload.feed(leftover);
          this.reportProgress(state);
        }
        return;
      }
      this.completeNonUpload(conn, state);
      return;
    }
    // 头区已解析：upload 逐块喂入流式落盘
    if (state.upload !== null) {
      state.bodyReceived += chunk.length;
      state.upload.feed(chunk);
      this.reportProgress(state);
      return;
    }
    state.chunks.push(chunk);
    this.completeNonUpload(conn, state);
  }

  /** 非 upload 路由：Content-Length 定长 body 满足即收拢，经 parseHttpRequest 一次成型路由。 */
  private completeNonUpload(conn: socket.TCPSocketConnection, state: WebConnState): void {
    const bodyReceived: number = state.totalBytes - state.headerEnd;
    const complete: boolean = state.contentLength < 0 ? true : bodyReceived >= state.contentLength;
    if (!complete || state.processed) {
      return;
    }
    state.processed = true;
    const full: Uint8Array = concatChunks(state.chunks);
    const bodyLen: number = state.contentLength < 0 ? 0 : state.contentLength;
    const requestText: string = decodeUtf8(full.subarray(0, state.headerEnd + bodyLen));
    const parts: HttpRequestParts | null = parseHttpRequest(requestText);
    if (parts === null) {
      this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
      return;
    }
    this.serveRequest(conn, state, parts).catch((err: BusinessError): void => {
      this.log(`conn#${conn.clientId} 响应失败: ${(err as Error).message}`);
    });
  }

  /**
   * upload 流式启动：路由/token/会话闸前置（头区定长即判，不等 body）。合法→建
   * InboundUploadStream 逐块落盘；非法→即时 400/403 拒。返回 true=upload 路由已处置。
   */
  private tryStartUploadStream(conn: socket.TCPSocketConnection, state: WebConnState): boolean {
    const route: WebUploadRoute | null = this.uploadRouteOf(state.path, state.method);
    if (route === null) {
      return false;
    }
    const uploadRoute: WebUploadRoute = route;
    const session: WebUploadSession | undefined = this.sessions.get(uploadRoute.sessionId);
    if (session === undefined || session.token !== uploadRoute.token || session.fileId !== uploadRoute.fileId) {
      state.processed = true;
      this.respondAsync(conn, 403, TEXT_CONTENT_TYPE, '');
      return true;
    }
    if (state.contentLength < 0) {
      state.processed = true;
      this.respondAsync(conn, 400, TEXT_CONTENT_TYPE, '');
      return true;
    }
    const inbound: WebUploadSession = session;
    const expectedSize: number = state.contentLength;
    const dir: string = this.deps.stagingPath(inbound.request, uploadRoute.fileId);
    const stream: InboundUploadStream = new InboundUploadStream(new DeviceStagingEnv(), dir, inbound.fileName,
      inbound.sha256, expectedSize, HTTP_BODY_LIMIT_BYTES,
      (result: UploadStreamResult): void => {
        state.uploadSettled = true;
        this.settleUpload(conn, uploadRoute, inbound, expectedSize, result);
      });
    state.upload = stream;
    state.uploadRoute = uploadRoute;
    state.uploadSession = inbound;
    state.expectedSize = expectedSize;
    state.processed = true;
    this.log(`conn#${conn.clientId} upload ${uploadRoute.fileId} 流式落盘定长 ${expectedSize}B`);
    return true;
  }

  /** upload 路由判别（仅 upload  kind 命中，其余路由归非流式面）。 */
  private uploadRouteOf(path: string, method: string): WebUploadRoute | null {
    const route: WebRoute | null = webRouteOf(path, method);
    if (route === null || route.kind !== 'upload') {
      return null;
    }
    return route as WebUploadRoute;
  }

  /** 流式逐块进度（C3）：按已收 body 字节推进，100 保留给收尾（sha256 校验后）。 */
  private reportProgress(state: WebConnState): void {
    const route: WebUploadRoute | null = state.uploadRoute;
    if (route === null || state.expectedSize <= 0) {
      return;
    }
    const percent: number = Math.min(99, Math.floor(state.bodyReceived * 100 / state.expectedSize));
    this.deps.progress(route.sessionId, route.fileId, percent);
  }

  /**
   * upload 流式收尾（C3 时序同构 settleUpload）：completed+sha256 符→onProgress(100)
   * 先行再 settle completed（saved 含 finalPath/size/sha256Hex）+访客上传事件+204；
   * 失败经 uploadFailureNotice 单源（422 sha256 不符/400 超定长/500 写盘异常）→
   * settle failed+摘表+对应状态码。
   */
  private settleUpload(conn: socket.TCPSocketConnection, route: WebUploadRoute, session: WebUploadSession,
    expectedSize: number, result: UploadStreamResult): void {
    if (result.outcome === 'completed' && result.staging !== null && result.staging.sha256Matched) {
      const staged: StagingResult = result.staging;
      const saved: SavedFileSummary = {
        fileId: session.fileId,
        fileName: session.fileName,
        finalPath: staged.finalPath,
        size: expectedSize,
        sha256Hex: staged.sha256Hex
      };
      this.deps.progress(route.sessionId, route.fileId, 100);
      const completed: WebShareSettleCompleted = { kind: 'completed', saved: [saved] };
      this.deps.settle(route.sessionId, completed);
      this.sessions.delete(route.sessionId);
      this.deps.onEvent(`web:visitor:${session.ip}:uploaded:1`);
      this.respondAsync(conn, 204, TEXT_CONTENT_TYPE, '');
      return;
    }
    const sha256Matched: boolean = result.staging !== null ? result.staging.sha256Matched : false;
    const notice: UploadFailureNotice = uploadFailureNotice(result.outcome, sha256Matched, result.errorText);
    if (notice.notifyFailed) {
      this.sessions.delete(route.sessionId);
      const failed: WebShareSettleFailed = { kind: 'failed', reason: notice.reason };
      this.deps.settle(route.sessionId, failed);
    }
    this.respondAsync(conn, notice.statusCode, TEXT_CONTENT_TYPE, '');
  }

  /** 连接中途断开/错误：清 .part 残件；未收尾会话 failed（connection_lost）终态一次性。 */
  private abortUpload(state: WebConnState): void {
    if (state.upload === null) {
      return;
    }
    state.upload.abort();
    if (!state.uploadSettled && state.uploadRoute !== null) {
      const route: WebUploadRoute = state.uploadRoute;
      this.sessions.delete(route.sessionId);
      const failed: WebShareSettleFailed = { kind: 'failed', reason: 'connection_lost' };
      this.deps.settle(route.sessionId, failed);
      state.uploadSettled = true;
    }
  }

  /** 非 upload 路由分发：锁定窗守卫+webRouteOf 五路由（upload 已在流式面处置）。 */
  private async serveRequest(conn: socket.TCPSocketConnection, state: WebConnState,
    parts: HttpRequestParts): Promise<void> {
    const ip: string = await state.remoteAddress;
    const now: number = this.deps.clock();
    // 入口有界治理：尝试簿删过期锁+容量 FIFO，授权簿容量 FIFO（当前地址恒保留）
    pruneWebPinAttempts(this.pinAttempts, now, WEB_PIN_ATTEMPT_MAX);
    pruneWebAuthorizedTokens(this.authorizedTokens, WEB_AUTHORIZED_TOKEN_MAX, ip);
    const method: string = parts.method;
    const path: string = parts.path;
    this.log(`conn#${conn.clientId} ${method} ${path}（body ${encodeUtf8(parts.body).length}B）`);
    // 锁定窗内请求一律 429（含正确口令，Constraint 5）
    if (this.isLocked(ip, now)) {
      await this.respond(conn, 429, TEXT_CONTENT_TYPE, '');
      return;
    }
    const route: WebRoute | null = webRouteOf(path, method);
    if (route === null) {
      await this.respond(conn, 404, TEXT_CONTENT_TYPE, '');
      return;
    }
    const expectedToken: string = this.deps.settings().webShareToken ?? '';
    const ua: string = state.headers['user-agent'] ?? '';
    if (route.kind === 'index') {
      await this.serveIndex(conn, ip, ua, expectedToken);
      return;
    }
    if (route.kind === 'tokenIndex') {
      await this.serveTokenIndex(conn, ip, ua, (route as WebTokenIndexRoute).token, expectedToken);
      return;
    }
    if (route.kind === 'prepareUpload') {
      await this.servePrepareUpload(conn, ip, ua, parts.body, expectedToken);
      return;
    }
    if (route.kind === 'download') {
      await this.serveDownload(conn, route as WebDownloadRoute);
      return;
    }
    await this.respond(conn, 404, TEXT_CONTENT_TYPE, '');
  }

  /** 根路径页：已授权令牌与当前令牌值相等访客免输口令；轮换后旧授权值比对失效，重新呈现口令表单。 */
  private async serveIndex(conn: socket.TCPSocketConnection, ip: string, ua: string,
    expectedToken: string): Promise<void> {
    const pinRequired: boolean = expectedToken !== '' &&
      takeWebAuthorizedToken(this.authorizedTokens, ip, expectedToken).token === null;
    await this.renderPage(conn, ip, ua, pinRequired);
  }

  /**
   * 令牌路径页：路径令牌经 webPinAttempt 同门验证（错令牌与错口令同计数）——命中
   * 记逐地址授权令牌+免输口令页；锁定 429；错令牌出表单页供当场改输。
   */
  private async serveTokenIndex(conn: socket.TCPSocketConnection, ip: string, ua: string,
    token: string, expectedToken: string): Promise<void> {
    const decision: WebPinDecision = webPinAttempt(this.pinAttempts, ip, token, expectedToken, this.deps.clock());
    if (decision.statusCode === 429) {
      await this.respond(conn, 429, TEXT_CONTENT_TYPE, '');
      return;
    }
    if (decision.allowed) {
      if (expectedToken !== '') {
        this.authorizedTokens.set(ip, expectedToken);
      }
      await this.renderPage(conn, ip, ua, false);
      return;
    }
    await this.renderPage(conn, ip, ua, expectedToken !== '');
  }

  /** 分享页渲染：sessionId 服务端生成内嵌+下载列表快照入页面会话簿（download 校验源）；每次渲染 TTL+容量淘汰保会话簿有界。 */
  private async renderPage(conn: socket.TCPSocketConnection, ip: string, ua: string,
    pinRequired: boolean): Promise<void> {
    const files: WebShareFileView[] = this.deps.recentFiles();
    const sessionId: string = WEB_SESSION_PREFIX + generateToken();
    const dir: string = this.deps.stagingPath(await this.makeWebRequest(ip, ua, []), '');
    const nowMs: number = this.deps.clock();
    const page: WebPageSession = { files: files, dir: dir, createdMs: nowMs };
    this.pageSessions.set(sessionId, page);
    pruneWebPageSessions(this.pageSessions, nowMs, WEB_PAGE_SESSION_TTL_MS, WEB_PAGE_SESSION_MAX);
    const input: WebSharePageInput = {
      files: files,
      pinRequired: pinRequired,
      sessionId: sessionId,
      peerAlias: this.deps.settings().alias
    };
    const html: string = renderWebSharePageHtml(input);
    await this.respond(conn, 200, HTML_CONTENT_TYPE, html);
  }

  /**
   * 上传协商（单文件一协商，P3）：口令门（body 口令或逐地址已授权令牌值比对——
   * 轮换残留旧授权 401 不经计数）→fileName 路径分隔符拒收→合成 Web 对端
   * IncomingRequest→web- 前缀 sessionId→deps.authorize（C2/C4 桥）+60s 决策
   * 超时单源→ACCEPT/部分收 establish 先行+200{sessionId,fileId,token}；REJECT/超时
   * 403+declined 入史。
   */
  private async servePrepareUpload(conn: socket.TCPSocketConnection, ip: string, ua: string,
    body: string, expectedToken: string): Promise<void> {
    let payload: Record<string, Object>;
    try {
      payload = JSON.parse(body) as Record<string, Object>;
    } catch (err) {
      await this.respond(conn, 400, TEXT_CONTENT_TYPE, '');
      return;
    }
    const pinRaw: Object | undefined = payload['pin'];
    let submitted: string | null = typeof pinRaw === 'string' ? clampWebPinInput(pinRaw as string) : null;
    if (submitted === null || submitted === '') {
      // 空口令回退仅认值相等的存储授权；轮换残留旧授权已清除，口令开时直接 401
      // 需口令不经错口令计数（不致误锁）；口令关时 stale 仅清除，webPinAttempt 恒放行
      const take: WebAuthorizedTokenTake = takeWebAuthorizedToken(this.authorizedTokens, ip, expectedToken);
      if (take.stale && expectedToken !== '') {
        await this.respond(conn, 401, TEXT_CONTENT_TYPE, '');
        return;
      }
      submitted = take.token;
    }
    const decision: WebPinDecision = webPinAttempt(this.pinAttempts, ip, submitted, expectedToken, this.deps.clock());
    if (!decision.allowed) {
      await this.respond(conn, decision.statusCode === 429 ? 429 : 401, TEXT_CONTENT_TYPE, '');
      return;
    }
    if (expectedToken !== '') {
      this.authorizedTokens.set(ip, expectedToken);
    } else {
      this.authorizedTokens.delete(ip);
    }
    const fileNameRaw: Object | undefined = payload['fileName'];
    const sizeRaw: Object | undefined = payload['size'];
    if (typeof fileNameRaw !== 'string' || typeof sizeRaw !== 'number') {
      await this.respond(conn, 400, TEXT_CONTENT_TYPE, '');
      return;
    }
    const fileName: string = fileNameRaw as string;
    const size: number = sizeRaw as number;
    if (fileName === '' || !isSafeUploadFileName(fileName) || !Number.isFinite(size) || size < 0 ||
      size > HTTP_BODY_LIMIT_BYTES) {
      await this.respond(conn, 400, TEXT_CONTENT_TYPE, '');
      return;
    }
    const sha256Raw: Object | undefined = payload['sha256'];
    const sha256: string | null = typeof sha256Raw === 'string' ? sha256Raw as string : null;
    const fileId: string = generateToken();
    const meta: FileMetadata = makeFileMetadata(fileId, fileName, size, 'application/octet-stream', sha256, null);
    const request: IncomingRequest = await this.makeWebRequest(ip, ua, [meta]);
    const sessionId: string = WEB_SESSION_PREFIX + generateToken();
    const authorization: AuthorizationResult | null = await awaitDecisionOutcome(
      (): Promise<AuthorizationResult | null> => this.deps.authorize(sessionId, request),
      INCOMING_DECISION_TIMEOUT_SECS * 1000);
    if (authorization === null) {
      this.deps.declined(request, retryFailureReason(true));
      await this.respond(conn, 403, TEXT_CONTENT_TYPE, '');
      return;
    }
    if (authorization.decision === AuthorizationDecision.REJECT || authorization.acceptedFiles.length === 0) {
      this.deps.declined(request, retryFailureReason(false));
      await this.respond(conn, 403, TEXT_CONTENT_TYPE, '');
      return;
    }
    // 接受即登记（C3）：响应发出前 establish（beginSession 机器 QUEUED 起步）
    const token: string = authorization.acceptedFiles[0].token;
    this.deps.establish(sessionId, request);
    const session: WebUploadSession = {
      request: request, fileId: fileId, fileName: fileName, size: size, sha256: sha256, token: token, ip: ip
    };
    this.sessions.set(sessionId, session);
    const resp: WebPrepareResponse = { sessionId: sessionId, fileId: fileId, token: token };
    await this.respond(conn, 200, JSON_CONTENT_TYPE, JSON.stringify(resp));
  }

  /**
   * 下载（文件流）：页面会话+fileId 校验+文件存在→自构响应头（I6 下载不适用
   * buildHttpResponse 全量形态）+分块 send（长超时浏览器分钟级）。
   */
  private async serveDownload(conn: socket.TCPSocketConnection, route: WebDownloadRoute): Promise<void> {
    const page: WebPageSession | undefined = this.pageSessions.get(route.sessionId);
    if (page === undefined) {
      await this.respond(conn, 404, TEXT_CONTENT_TYPE, '');
      return;
    }
    let view: WebShareFileView | null = null;
    for (const file of page.files) {
      if (file.fileId === route.fileId) {
        view = file;
        break;
      }
    }
    if (view === null) {
      await this.respond(conn, 404, TEXT_CONTENT_TYPE, '');
      return;
    }
    const target: WebShareFileView = view;
    const path: string = joinPath(page.dir, target.fileName);
    let size: number = 0;
    try {
      if (!fs.accessSync(path)) {
        await this.respond(conn, 404, TEXT_CONTENT_TYPE, '');
        return;
      }
      size = fs.statSync(path).size;
    } catch (err) {
      await this.respond(conn, 404, TEXT_CONTENT_TYPE, '');
      return;
    }
    const header: string = `HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n` +
      `Content-Length: ${size}\r\nConnection: close\r\n\r\n`;
    await conn.send({ data: header });
    const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      let remaining: number = size;
      let offset: number = 0;
      while (remaining > 0) {
        const toRead: number = Math.min(remaining, DOWNLOAD_CHUNK_BYTES);
        const buffer: ArrayBuffer = new ArrayBuffer(toRead);
        const read: number = fs.readSync(file.fd, buffer, { offset: offset, length: toRead });
        if (read <= 0) {
          break;
        }
        await conn.send({ data: buffer.slice(0, read) });
        offset += read;
        remaining -= read;
      }
    } finally {
      fs.closeSync(file);
    }
    await conn.close();
  }

  /**
   * Web 合成对端身份（B 稿钉值）：alias 'Web browser'/deviceType 'web'/port 0/
   * protocol 'http'/version '2.2'；指纹=webPeerFingerprint(ip,ua) 大写十六进制。
   * 设备侧摘要异步——先经 deps.sha256Hex 预算再注入常值函数，webPeerFingerprint
   * 保持大写形态单源。
   */
  private async makeWebRequest(ip: string, ua: string, files: FileMetadata[]): Promise<IncomingRequest> {
    const digest: string = await this.deps.sha256Hex(encodeUtf8(`${ip}|${ua}`));
    const fingerprint: string = webPeerFingerprint(ip, ua, (): string => digest);
    const sender: DeviceInfo = {
      alias: 'Web browser',
      version: '2.2',
      deviceModel: ua,
      deviceType: 'web',
      fingerprint: fingerprint,
      port: 0,
      protocol: 'http',
      download: false,
      announce: false
    };
    const request: IncomingRequest = { sender: sender, remoteAddress: ip, files: files, submittedPin: null };
    return request;
  }

  /** 锁定窗判定（读尝试簿，零计数副作用）：lockedUntilMs>now 即锁定。 */
  private isLocked(ip: string, nowMs: number): boolean {
    const state: WebPinAttemptState | undefined = this.pinAttempts.get(ip);
    return state !== undefined && state.lockedUntilMs > nowMs;
  }

  private respondAsync(conn: socket.TCPSocketConnection, status: number, contentType: string, body: string): void {
    this.respond(conn, status, contentType, body).catch((err: BusinessError): void => {
      this.log(`conn#${conn.clientId} 响应失败: ${(err as Error).message}`);
    });
  }

  private async respond(conn: socket.TCPSocketConnection, status: number, contentType: string,
    body: string): Promise<void> {
    await conn.send({ data: buildHttpResponse(status, contentType, body) });
    await conn.close();
  }

  /**
   * 日志出口单源（Constraint 3）：/t/<token> 路径令牌段与 token query 值一律打码
   * <redacted>——令牌本体（口令）与逐文件会话令牌零外露。
   */
  private log(message: string): void {
    const redacted: string = message
      .replace(/\/t\/[^/\s?&]*/g, '/t/<redacted>')
      .replace(/([?&])token=[^&\s]*/g, '$1token=<redacted>');
    this.deps.log(redacted);
  }
}
