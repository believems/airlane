/**
 * 传输底座出站客户端（LocalSend v2.2 出站协议编排，implements
 * OutboundExecutor——零 kit import，host 可测）：协议编排（端口候选循环/
 * PIN 记忆/状态档映射/逐文件 upload/取消）全留 ArkTS（§3.2 保留面），字节层
 * （connect→TLS 握手→指纹自比→发送→收拢）归底座 exchange 三档：
 * 文本（exchange）/fd 直读主档（exchangeUpload——源路径归一后 C++ pread
 * 流送，逐整数百分点回投 outboundProgress）/桥喂兜底档（exchangeUploadChunked
 * ＋chunkProvide 信用窗反压——路径不可归一或主档 open 失败（EACCES 等）的
 * 源形态，进度按供块计量）；两上传档进度同归 onUploadProgress。
 * 出站事件经桥 onEvent 扇出本件自有监听（outboundOutcome 等待方路由＋
 * exchangeFlowCredit 续推通知＋outboundProgress 进度路由——与入站路由器
 * 共存）。reqId 取值与入站 request 事件（底座自增）分域：出站基值 2^32 起。
 * PIN 值仅入 prepare-upload 路径 query（脱敏归 requestLogLine 接收侧），零日志零事件。
 */
import { DeviceInfo, deviceInfoToJson } from '../core/discovery/DeviceInfo';
import { IdentitySource } from '../core/identity/IdentitySource';
import { FileMetadata, PrepareUploadRequest, PrepareUploadResponse, prepareUploadRequestToJson,
  parsePrepareUploadResponse, acceptedFileIds } from '../core/transfer/ProtocolMessages';
import { OutboundExecutor, OutboundSpec, OutboundResult } from '../core/transfer/OutboundQueue';
import { ExchangeOutcome } from '../core/transfer/ExchangeOutcome';
import { TransportBridge, TransportEvent, TransportOutboundOutcomeEvent, TransportOutboundProgressEvent,
  TransportExchangeSpec, TransportUploadFdSpec, TransportUploadChunkedSpec } from './TransportBridge';
import { buildHttpRequest, V2_API_PREFIX, PREPARE_UPLOAD_RESPONSE_TIMEOUT_MS,
  OUTBOUND_RESPONSE_TIMEOUT_MS, OUTBOUND_UPLOAD_CONTENT_TYPE, candidateOutboundPorts,
  prepareUploadPath, uploadPath, cancelPath, prepareUploadStatusLane, uploadStatusLane,
  shouldDisconnectOnFingerprintMismatch, UPLOAD_CHUNK_BYTES } from './HttpWire';

// 出站 reqId 基值（与底座入站 request 事件 reqId 自增计数分域——入站从 1 起，
// 出站从 2^32 起，JS number 精确域内）
const OUTBOUND_REQID_BASE = 4294967296;
// 桥喂档信用窗腾空等待上界（无腾空通知即判停取消收口——防底座线程停摆时
// 供块端死等；正常流每消费一块即通知，慢源亦逐块续窗不触界）
const CREDIT_INACTIVITY_TIMEOUT_MS = 30000;
// 主档 open 失败 errorText 前缀（底座 upload_source_open_failed: errno N）
const SOURCE_OPEN_FAILED_PREFIX = 'upload_source_open_failed';
// 主档读源失败 errorText 前缀族（底座 upload_source_read_failed: errno N／
// upload_source_short_read——源在 open 后变得不可读/尺寸不足）
const SOURCE_READ_FAILED_PREFIXES: string[] = ['upload_source_read_failed', 'upload_source_short_read'];
// 桥喂读源失败合成 errorText（读失败/短读——file_not_found 族映射）
const FILE_READ_FAILED = 'file_read_failed';

interface ActiveTarget {
  address: string;
  port: number;
  fingerprint: string;
  /** 接收方 prepare-upload 响应回传的远端会话 ID（upload/cancel 路径权威）。 */
  remoteSessionId: string;
}

/** fd 直读档进度路由目标（reqId→本地会话/文件；outboundProgress 事件消费）。 */
interface FdProgressTarget {
  sessionId: string;
  fileId: string;
}

export interface NativeOutboundDeps {
  bridge: TransportBridge;
  identity: IdentitySource;
  ownInfo: () => DeviceInfo;
  loadPin: (fingerprint: string) => string | null;
  /**
   * 出站源路径归一（fd 直读主档）：fileId→真实路径（file:// URI 经
   * fileUri.FileUri(uri).path 解析、沙箱路径直用——装配侧归一层）；不可归一
   * 返 null（→桥喂兜底档）。
   */
  resolveSource: (fileId: string) => string | null;
  /** 桥喂兜底档数据源读块（offset/length 偏移读；短读守卫本件）。 */
  readFileChunk: (fileId: string, offset: number, length: number) => Promise<ArrayBuffer>;
  log: (line: string) => void;
  /** 出站 upload 进度回调（fd 直读档按底座 outboundProgress 事件、桥喂档按
   * 供块计量——两档同回调；percent 整数 0..100）。 */
  onUploadProgress: ((sessionId: string, fileId: string, percent: number) => void) | null;
  /** 信用窗腾空等待上界注入（缺省 30s；host 单测缩窗驱动判停路径）。 */
  creditInactivityTimeoutMs?: number;
}

export class NativeOutboundClient implements OutboundExecutor {
  private readonly bridge: TransportBridge;
  private readonly identity: IdentitySource;
  private readonly ownInfo: () => DeviceInfo;
  private readonly loadPin: (fingerprint: string) => string | null;
  private readonly resolveSource: (fileId: string) => string | null;
  private readonly readFileChunk: (fileId: string, offset: number, length: number) => Promise<ArrayBuffer>;
  private readonly log: (line: string) => void;
  private readonly onUploadProgress: ((sessionId: string, fileId: string, percent: number) => void) | null;
  private activeSessions: Map<string, ActiveTarget> = new Map();
  /** 出站结果等待方（reqId 键——事件到达即 resolve＋摘表）。 */
  private outcomeWaiters: Map<number, (outcome: ExchangeOutcome) => void> = new Map();
  /** 信用窗腾空等待方（reqId 键——续推/收口解锁）。 */
  private creditWaiters: Map<number, (() => void)[]> = new Map();
  /** fd 直读档进度路由表（reqId 键——outboundProgress 事件→onUploadProgress；
   *  outcome 收口即摘表）。 */
  private fdProgressTargets: Map<number, FdProgressTarget> = new Map();
  private readonly creditInactivityTimeoutMs: number;
  private nextReqId: number = OUTBOUND_REQID_BASE;

  constructor(deps: NativeOutboundDeps) {
    this.bridge = deps.bridge;
    this.identity = deps.identity;
    this.ownInfo = deps.ownInfo;
    this.loadPin = deps.loadPin;
    this.resolveSource = deps.resolveSource;
    this.readFileChunk = deps.readFileChunk;
    this.log = deps.log;
    this.onUploadProgress = deps.onUploadProgress;
    this.creditInactivityTimeoutMs = deps.creditInactivityTimeoutMs ?? CREDIT_INACTIVITY_TIMEOUT_MS;
    this.bridge.onEvent((event: TransportEvent): void => {
      if (event.kind === 'outboundOutcome') {
        this.settleOutcome(event);
      } else if (event.kind === 'exchangeFlowCredit') {
        this.notifyCredit(event.reqId);
      } else if (event.kind === 'outboundProgress') {
        this.reportFdProgress(event);
      }
    });
  }

  async start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    const pin: string | null = this.loadPin(spec.targetFingerprint);
    const req: PrepareUploadRequest = { info: this.ownInfo(), files: spec.files };
    const reqJson: string = prepareUploadRequestToJson(req);
    const path: string = prepareUploadPath(pin);
    const ports: number[] = candidateOutboundPorts(spec.targetPort);
    let prepared: ExchangeOutcome | null = null;
    let usedPort: number = spec.targetPort;
    for (const port of ports) {
      const request: string = buildHttpRequest('POST', spec.targetAddress, port, path,
        'application/json', reqJson);
      const outcome: ExchangeOutcome = await this.exchangeText(spec.targetAddress, port, request,
        spec.targetFingerprint, PREPARE_UPLOAD_RESPONSE_TIMEOUT_MS);
      // E2 单档：已取证书但指纹失配→立即失败，不兜底下一端口
      if (outcome.fingerprintHex !== '' && shouldDisconnectOnFingerprintMismatch(outcome.fingerprintMatches)) {
        this.log(`指纹失配断开 ${spec.targetAddress}:${port}（远端 ${outcome.fingerprintHex.slice(0, 8)}…）`);
        return { sessionId: sessionId, success: false, failureCode: 'fingerprint_mismatch' };
      }
      if (outcome.ok) {
        prepared = outcome;
        usedPort = port;
        break;
      }
      this.log(`prepare-upload ${spec.targetAddress}:${port} 不可达（${outcome.errorText}），兜底下一候选`);
    }
    if (prepared === null) {
      return { sessionId: sessionId, success: false, failureCode: 'connection_lost' };
    }
    const lane: string = prepareUploadStatusLane(prepared.statusCode);
    if (lane === 'short_circuit_success') {
      return { sessionId: sessionId, success: true, failureCode: '' };
    }
    if (lane !== 'upload') {
      return { sessionId: sessionId, success: false, failureCode: lane };
    }
    const response: PrepareUploadResponse | null = parsePrepareUploadResponse(prepared.bodyText);
    if (response === null) {
      return { sessionId: sessionId, success: false, failureCode: 'server_error' };
    }
    const resp: PrepareUploadResponse = response;
    const accepted: string[] = acceptedFileIds(resp);
    if (accepted.length === 0) {
      return { sessionId: sessionId, success: false, failureCode: 'declined' };
    }
    const target: ActiveTarget = { address: spec.targetAddress, port: usedPort,
      fingerprint: spec.targetFingerprint, remoteSessionId: resp.sessionId };
    this.activeSessions.set(sessionId, target);
    let allOk: boolean = true;
    let failureCode: string = '';
    for (const fileId of accepted) {
      const code: string = await this.uploadFile(target, sessionId, fileId, resp.files[fileId], spec.files);
      if (code !== '') {
        allOk = false;
        failureCode = code;
        break;
      }
    }
    this.activeSessions.delete(sessionId);
    if (allOk) {
      return { sessionId: sessionId, success: true, failureCode: '' };
    }
    return { sessionId: sessionId, success: false, failureCode: failureCode };
  }

  // cancelInFlight 仅发 POST /cancel；取消后会话终态（cancelled）与在途 upload
  // 迟到失败的收尾映射由编排层 OutboundCoordinator 承担，本薄壳不持有终态判定。
  async cancelInFlight(sessionId: string): Promise<void> {
    const target: ActiveTarget | undefined = this.activeSessions.get(sessionId);
    if (target === undefined) {
      return;
    }
    const path: string = cancelPath(target.remoteSessionId);
    const request: string = buildHttpRequest('POST', target.address, target.port, path, '', '');
    await this.exchangeText(target.address, target.port, request, target.fingerprint,
      OUTBOUND_RESPONSE_TIMEOUT_MS);
  }

  /** 发现面诊断 GET /info（指纹自比同 E2 单档）。 */
  async fetchInfo(host: string, port: number, expectedFp: string): Promise<ExchangeOutcome> {
    const path: string = V2_API_PREFIX + 'info';
    const request: string = buildHttpRequest('GET', host, port, path, '', '');
    return await this.exchangeText(host, port, request, expectedFp, OUTBOUND_RESPONSE_TIMEOUT_MS);
  }

  /** 发现面 POST /register（出示本机身份；单播探测链复用）。 */
  async register(host: string, port: number, own: DeviceInfo, expectedFp: string): Promise<ExchangeOutcome> {
    const path: string = V2_API_PREFIX + 'register';
    const request: string = buildHttpRequest('POST', host, port, path, 'application/json',
      deviceInfoToJson(own));
    return await this.exchangeText(host, port, request, expectedFp, OUTBOUND_RESPONSE_TIMEOUT_MS);
  }

  /**
   * 逐文件 upload（读源两档 BD6）：源路径归一成功→fd 直读主档（exchangeUpload，
   * 底座 pread 精确尺寸流送；主档 open 失败（EACCES 等权限面）→桥喂兜底档重试）；
   * 归一失败→直接桥喂（ArkTS readFileChunk 逐块推＋chunkProvide 信用窗反压）。
   * 会话 ID 双语义钉死：URL 用 target.remoteSessionId（接收方会话表权威），
   * 进度回调 localSessionId 用发送方本地会话 ID。2xx 成功（uploadStatusLane），
   * 其余归失败码；两档读源失败/短读均归 file_not_found（不可重试）——源不可读
   * 必达明确失败终态，不停在 0%。起止诊断日志带 fileId/尺寸/档位/结果/耗时。
   */
  private async uploadFile(target: ActiveTarget, localSessionId: string, fileId: string, token: string,
    files: FileMetadata[]): Promise<string> {
    let meta: FileMetadata | null = null;
    for (const file of files) {
      if (file.id === fileId) {
        meta = file;
        break;
      }
    }
    if (meta === null) {
      return 'file_not_found';
    }
    const fileMeta: FileMetadata = meta;
    const path: string = uploadPath(target.remoteSessionId, fileId, token);
    const header: string = `POST ${path} HTTP/1.1\r\nHost: ${target.address}:${target.port}\r\n` +
      `Content-Type: ${OUTBOUND_UPLOAD_CONTENT_TYPE}\r\nContent-Length: ${fileMeta.size}\r\nConnection: close\r\n\r\n`;
    const sourcePath: string | null = this.resolveSource(fileId);
    const tier: string = sourcePath !== null ? `fd 直读 ${sourcePath}` : '桥喂';
    const beganAt: number = Date.now();
    this.log(`出站 upload 开始 ${fileId} ${fileMeta.size}B ${tier}`);
    let outcome: ExchangeOutcome;
    if (sourcePath !== null) {
      outcome = await this.exchangeUpload(target, header, sourcePath, fileMeta.size, localSessionId, fileId);
      if (!outcome.ok && outcome.errorText.startsWith(SOURCE_OPEN_FAILED_PREFIX)) {
        this.log(`主档 open 失败（${outcome.errorText}）→桥喂兜底档 ${fileId}`);
        outcome = await this.exchangeUploadChunked(target, header, fileId, fileMeta, localSessionId);
      }
    } else {
      outcome = await this.exchangeUploadChunked(target, header, fileId, fileMeta, localSessionId);
    }
    const errorSuffix: string = outcome.errorText === '' ? '' : ` ${outcome.errorText}`;
    this.log(`出站 upload 结束 ${fileId} ok=${outcome.ok} 状态 ${outcome.statusCode} ` +
      `${Date.now() - beganAt}ms${errorSuffix}`);
    const sourceReadFailed: boolean = SOURCE_READ_FAILED_PREFIXES.some((prefix: string): boolean => {
      return outcome.errorText.startsWith(prefix);
    });
    if (outcome.fingerprintHex !== '' && shouldDisconnectOnFingerprintMismatch(outcome.fingerprintMatches)) {
      this.log(`指纹失配断开 ${target.address}:${target.port}（远端 ${outcome.fingerprintHex.slice(0, 8)}…）`);
      return 'fingerprint_mismatch';
    }
    if (outcome.errorText === FILE_READ_FAILED || sourceReadFailed) {
      return 'file_not_found';
    }
    if (!outcome.ok) {
      return outcome.timedOut ? 'timeout' : 'connection_lost';
    }
    return uploadStatusLane(outcome.statusCode);
  }

  /** 文本 exchange（register/info/prepare/cancel 控制面）。 */
  private async exchangeText(host: string, port: number, request: string,
    expectedFp: string, responseTimeoutMs: number): Promise<ExchangeOutcome> {
    const reqId: number = this.allocReqId();
    const outcomePromise: Promise<ExchangeOutcome> = this.awaitOutcomeLocal(reqId);
    const spec: TransportExchangeSpec = {
      address: host,
      port: port,
      certPem: this.identity.certPem,
      keyPem: this.identity.keyPem,
      expectedFingerprint: expectedFp,
      requestText: request,
      timeoutMs: responseTimeoutMs
    };
    this.bridge.exchange(reqId, spec);
    return await outcomePromise;
  }

  /** fd 直读主档 exchange（源路径＋定长；底座 pread 短读即错；进度经
   *  outboundProgress 事件按 reqId 路由到 onUploadProgress）。 */
  private async exchangeUpload(target: ActiveTarget, header: string,
    sourcePath: string, size: number, localSessionId: string, fileId: string): Promise<ExchangeOutcome> {
    const reqId: number = this.allocReqId();
    const outcomePromise: Promise<ExchangeOutcome> = this.awaitOutcomeLocal(reqId);
    this.fdProgressTargets.set(reqId, { sessionId: localSessionId, fileId: fileId });
    const spec: TransportUploadFdSpec = {
      address: target.address,
      port: target.port,
      certPem: this.identity.certPem,
      keyPem: this.identity.keyPem,
      expectedFingerprint: target.fingerprint,
      requestText: '',
      timeoutMs: OUTBOUND_RESPONSE_TIMEOUT_MS,
      headerText: header,
      sourcePath: sourcePath,
      size: size
    };
    this.bridge.exchangeUpload(reqId, spec);
    return await outcomePromise;
  }

  /**
   * 桥喂兜底档 exchange：底座先收 headerText 后逐块消费窗内数据；本侧读源
   * （readFileChunk）逐块推（chunkProvide true 受理/false 窗满拒收→停推候
   * exchangeFlowCredit 续推）；读失败/短读→cancelExchange 收口＋合成
   * file_read_failed（file_not_found 族）；信用窗 30s 无腾空判停取消收口
   * （防底座线程停摆死等）。进度按供块字节计量。
   */
  private async exchangeUploadChunked(target: ActiveTarget, header: string, fileId: string,
    fileMeta: FileMetadata, localSessionId: string): Promise<ExchangeOutcome> {
    const reqId: number = this.allocReqId();
    const outcomePromise: Promise<ExchangeOutcome> = this.awaitOutcomeLocal(reqId);
    const spec: TransportUploadChunkedSpec = {
      address: target.address,
      port: target.port,
      certPem: this.identity.certPem,
      keyPem: this.identity.keyPem,
      expectedFingerprint: target.fingerprint,
      requestText: '',
      timeoutMs: OUTBOUND_RESPONSE_TIMEOUT_MS,
      headerText: header,
      size: fileMeta.size
    };
    this.bridge.exchangeUploadChunked(reqId, spec);
    try {
      await this.feedChunks(reqId, fileMeta.size, fileId, localSessionId, outcomePromise);
    } catch (err) {
      // 读源失败/短读（file_not_found 族）：取消收口底座线程，合成读失败态
      this.log(`桥喂读源失败 ${fileId}: ${(err as Error).message}`);
      this.bridge.cancelExchange(reqId);
      const failed: ExchangeOutcome = {
        ok: false, fingerprintHex: '', fingerprintMatches: false, statusCode: 0,
        responseText: '', bodyText: '', errorText: FILE_READ_FAILED, timedOut: false
      };
      return failed;
    }
    return await outcomePromise;
  }

  /** 桥喂供块循环（信用窗反压＋进度计量；outcome 先收口即停供）。 */
  private async feedChunks(reqId: number, size: number, fileId: string,
    localSessionId: string, outcomePromise: Promise<ExchangeOutcome>): Promise<void> {
    let settled: boolean = false;
    outcomePromise.then((): void => {
      settled = true;
      this.notifyCredit(reqId);
    });
    let offset: number = 0;
    let sentBytes: number = 0;
    while (offset < size) {
      const length: number = Math.min(UPLOAD_CHUNK_BYTES, size - offset);
      const data: ArrayBuffer = await this.readFileChunk(fileId, offset, length);
      if (data.byteLength === 0) {
        throw new Error('文件短读：offset 未达 size 即 EOF');
      }
      let accepted: boolean = this.bridge.chunkProvide(reqId, data);
      while (!accepted) {
        if (settled) {
          // outcome 已收口（取消/失败）——停止供块（outcome 等待方收口）
          return;
        }
        const credited: boolean = await this.waitCredit(reqId);
        if (!credited) {
          // 信用窗 30s 无腾空（底座线程停摆面）——判停取消收口
          this.log(`桥喂信用窗 ${reqId} 无腾空，判停取消`);
          this.bridge.cancelExchange(reqId);
          return;
        }
        if (settled) {
          return;
        }
        accepted = this.bridge.chunkProvide(reqId, data);
      }
      offset += data.byteLength;
      sentBytes += data.byteLength;
      if (this.onUploadProgress !== null && size > 0) {
        const percent: number = Math.min(100, Math.round(sentBytes * 100 / size));
        this.onUploadProgress(localSessionId, fileId, percent);
      }
    }
  }

  private allocReqId(): number {
    this.nextReqId += 1;
    return this.nextReqId;
  }

  /** 出站结果等待方登记（发起 exchange 前登记——事件到达即 resolve）。 */
  private awaitOutcomeLocal(reqId: number): Promise<ExchangeOutcome> {
    return new Promise<ExchangeOutcome>((resolve: (outcome: ExchangeOutcome) => void) => {
      this.outcomeWaiters.set(reqId, resolve);
    });
  }

  /** outboundOutcome 事件收口：等待方路由（无等待方落日志——迟到/异常呈现）。 */
  private settleOutcome(event: TransportOutboundOutcomeEvent): void {
    const outcome: ExchangeOutcome = {
      ok: event.ok,
      fingerprintHex: event.fingerprintHex,
      fingerprintMatches: event.fingerprintMatches,
      statusCode: event.statusCode,
      responseText: event.responseText,
      bodyText: event.bodyText,
      errorText: event.errorText,
      timedOut: event.timedOut
    };
    const waiter: ((outcome: ExchangeOutcome) => void) | undefined = this.outcomeWaiters.get(event.reqId);
    if (waiter === undefined) {
      this.log(`outboundOutcome 无等待方 reqId=${event.reqId} ok=${event.ok}`);
      return;
    }
    this.outcomeWaiters.delete(event.reqId);
    this.creditWaiters.delete(event.reqId);
    this.fdProgressTargets.delete(event.reqId);
    waiter(outcome);
  }

  /** outboundProgress 事件路由（fd 直读档）：reqId 命中路由表即驱动进度回调
   *  （本地会话 ID＋fileId）；未知 reqId（已收口/迟到）静默 no-op。 */
  private reportFdProgress(event: TransportOutboundProgressEvent): void {
    if (this.onUploadProgress === null) {
      return;
    }
    const target: FdProgressTarget | undefined = this.fdProgressTargets.get(event.reqId);
    if (target === undefined) {
      return;
    }
    const percent: number = Math.min(100, Math.max(0, Math.round(event.percent)));
    this.onUploadProgress(target.sessionId, target.fileId, percent);
  }

  /** exchangeFlowCredit 通知：等待方解锁（outcome 收口同解锁——防死等）。 */
  private notifyCredit(reqId: number): void {
    const waiters: (() => void)[] | undefined = this.creditWaiters.get(reqId);
    if (waiters === undefined) {
      return;
    }
    this.creditWaiters.delete(reqId);
    for (const waiter of waiters) {
      waiter();
    }
  }

  /** 信用窗腾空等待（true=续推通知到达／false=上界无腾空判停）。 */
  private waitCredit(reqId: number): Promise<boolean> {
    return new Promise<boolean>((resolve: (value: boolean) => void) => {
      const timerId: number = setTimeout((): void => {
        resolve(false);
      }, this.creditInactivityTimeoutMs);
      const release: () => void = (): void => {
        clearTimeout(timerId);
        resolve(true);
      };
      const waiters: (() => void)[] = this.creditWaiters.get(reqId) ?? [];
      waiters.push(release);
      this.creditWaiters.set(reqId, waiters);
    });
  }
}
