/**
 * 出站 TLS 客户端（LocalSend v2.2 传输面，netstack 设备 API 薄壳，implements
 * OutboundExecutor）：每请求 bind 0.0.0.0:0 → connect（timeout 8s 双保险）→
 * getRemoteCertificate → DER SHA-256 自比指纹（E2 单档：失配即断开记失败，
 * 无容忍档）→ prepare-upload（携 pin 记忆）→ 解析 token 子集 → 逐文件 POST
 * /upload（二进制 body）→ 汇总；cancelInFlight 发 POST /cancel。
 * skipRemoteValidation 现状：握手层不验证书链，校验全押握手后指纹自比（E2
 * 定档单档，LocalSend 无 CA 分发面）——显式钉死非静默降级。
 * 本机身份/文件读取/PIN 记忆经构造注入（netstack 薄壳，配置与编排归调用方）。
 * 日志经注入回调（netstack 零 PocLog 直依）。message/close/error 事件订阅于
 * bind 成功后注册（d.ts TLSSocket.on 契约：先 bind 后 on，bind 前注册不生效致
 * 接收回调静默丢失）。
 */
import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DeviceInfo, TRANSFER_PORT, deviceInfoToJson } from '../core/discovery/DeviceInfo';
import { IdentitySource } from '../core/identity/IdentitySource';
import { DigestSource, fingerprintsMatch } from '../core/identity/Fingerprint';
import { FileMetadata, PrepareUploadRequest, PrepareUploadResponse, prepareUploadRequestToJson,
  parsePrepareUploadResponse, acceptedFileIds } from '../core/transfer/ProtocolMessages';
import { OutboundExecutor, OutboundSpec, OutboundResult } from '../core/transfer/OutboundQueue';
import { INCOMING_DECISION_TIMEOUT_SECS } from '../core/session/RetrySpec';
import { fingerprintOfEncodingBlob } from './CertDigest';
import { buildHttpRequest, V2_API_PREFIX } from './HttpWire';
import { HttpResponseReader } from './HttpResponseReader';

const CONNECT_TIMEOUT_MS = 8000;
const RESPONSE_TIMEOUT_MS = 5000;
// close 先于 message 到达的事件序宽限窗（netstack TLSSocket 实证：对端
// Connection:close 响应偶发 close 事件先回调、响应字节 10ms 后才经 message
// 送达——close 即 settle 会把已发响应误判「未收到响应」假败）。close 时响应
// 未收拢则候此窗，在途 message 收拢即提前 settle；期满未收拢才按关闭定界。
const CLOSE_GRACE_MS = 300;
// prepare-upload 响应被接收方人工接受决策持留（门卫「每次询问」浮决策卡候接受，
// 决策窗 INCOMING_DECISION_TIMEOUT_SECS=60s，期满自动拒绝才回响应）——发送方
// 响应超时须跨过整个决策窗＋网络裕量，否则先于接收方决策超时致 connection_lost
// 假败。register/upload/cancel/info 响应即时（无人工闸）仍用 RESPONSE_TIMEOUT_MS。
export const PREPARE_UPLOAD_RESPONSE_TIMEOUT_MS = (INCOMING_DECISION_TIMEOUT_SECS + 10) * 1000;
const UPLOAD_CONTENT_TYPE = 'application/octet-stream';

/**
 * 出站端口候选（B 稿 §6 端口表）：[advertised, 53317, 53318, 53319] 去重保序，
 * advertised 权威直达，不可达才兜底（53318 兼容 AirLane macOS，53319 防误撞
 * Web 口按响应形态判别）。
 */
export function candidateOutboundPorts(advertisedPort: number): number[] {
  const candidates: number[] = [advertisedPort, TRANSFER_PORT, 53318, 53319];
  const out: number[] = [];
  for (const port of candidates) {
    if (!out.includes(port)) {
      out.push(port);
    }
  }
  return out;
}

/**
 * prepare-upload 路径拼装：pin 非空→?pin=<encodeURIComponent>（PIN 值不出
 * 日志由调用方保证）；null/空→裸路径。
 */
export function prepareUploadPath(pin: string | null): string {
  const base: string = V2_API_PREFIX + 'prepare-upload';
  if (pin === null || pin === '') {
    return base;
  }
  return `${base}?pin=${encodeURIComponent(pin)}`;
}

/**
 * upload 路径拼装：sessionId 权威＝接收方 prepare-upload 响应回传的远端会话
 * ID（非发送方本地会话 ID——接收方按远端会话 ID 建会话表，本地 ID 查无→404）；
 * fileId/token 同源响应，保留字符 encodeURIComponent。
 */
export function uploadPath(remoteSessionId: string, fileId: string, token: string): string {
  return `${V2_API_PREFIX}upload?sessionId=${encodeURIComponent(remoteSessionId)}` +
    `&fileId=${encodeURIComponent(fileId)}&token=${encodeURIComponent(token)}`;
}

/**
 * cancel 路径拼装：sessionId 同 upload 权威＝远端会话 ID（接收方按远端会话
 * ID 查会话表，本地 ID 查无→404 取消空转）。
 */
export function cancelPath(remoteSessionId: string): string {
  return `${V2_API_PREFIX}cancel?sessionId=${encodeURIComponent(remoteSessionId)}`;
}

/**
 * prepare-upload 响应状态分档（语义仅限 prepare-upload 端点，其他端点 204
 * 各按其义不泛化）：204=剪贴板文本短路完成（AirLane 双端内部优化：单文件
 * 剪贴板文本带 preview，内容载 preview 完成于 prepare 不上传，对齐母本
 * V2HttpClient 204→null 成功）；200=正常上传链；401=unauthorized；
 * 403=declined；其余=server_error。
 */
export function prepareUploadStatusLane(statusCode: number): string {
  if (statusCode === 204) {
    return 'short_circuit_success';
  }
  if (statusCode === 200) {
    return 'upload';
  }
  if (statusCode === 401) {
    return 'unauthorized';
  }
  if (statusCode === 403) {
    return 'declined';
  }
  return 'server_error';
}

/**
 * upload 响应状态分档（语义仅限 upload 端点）：2xx 全区间＝成功（母本双端
 * 同口径——macOS FileSender `200..<300` 区间判成功、Win V2HttpClient
 * EnsureSuccessStatusCode；接收方落盘成功回 200（Win LocalSendNode 落盘终态、
 * macOS HTTPTransferServer finishStagedUpload），204 空体成功同归成功档），
 * 成功返空串；401=unauthorized；403=declined；其余=server_error。
 */
export function uploadStatusLane(statusCode: number): string {
  if (statusCode >= 200 && statusCode < 300) {
    return '';
  }
  if (statusCode === 401) {
    return 'unauthorized';
  }
  if (statusCode === 403) {
    return 'declined';
  }
  return 'server_error';
}

/**
 * close 事件 settle 决策（netstack 事件序防护）：响应已收拢→'immediate' 立即
 * settle；未收拢→'grace' 候宽限窗让在途 message 送达（close 先于 message 的
 * 事件序实证：对端 Connection:close 响应偶发 close 先回调、字节稍后才到）。
 */
export function closeSettleDecision(responseComplete: boolean): string {
  return responseComplete ? 'immediate' : 'grace';
}

/**
 * error 事件 settle 决策：响应已收拢→'salvage'（迟到 socket 错误不掩已收拢
 * 响应）；未收拢→'reject'（真失败上抛归 connection_lost）。
 */
export function errorSettleDecision(responseComplete: boolean): string {
  return responseComplete ? 'salvage' : 'reject';
}

/**
 * E2 指纹失配断连单档（显式钉死无容忍档）：失配→true 必断开，匹配→false。
 */
export function shouldDisconnectOnFingerprintMismatch(matches: boolean): boolean {
  return !matches;
}

// 出站 upload 分块粒度 1MiB（逐块读+送，避免全量读入拼接的 2-3 倍内存峰值）
export const UPLOAD_CHUNK_BYTES = 1048576;

/**
 * upload body 流式编排（纯异步，readChunk/sendChunk 注入 host 可验）：按
 * totalSize 逐块读+送，offset 递进末块取余长；短读（未达 size 即 EOF）抛错
 * 防死循环，读错误原样上抛。零长 body 零 IO。
 */
export async function streamUploadBody(totalSize: number, chunkBytes: number,
  readChunk: (offset: number, length: number) => Promise<ArrayBuffer>,
  sendChunk: (data: ArrayBuffer) => Promise<void>): Promise<void> {
  let offset: number = 0;
  while (offset < totalSize) {
    const length: number = Math.min(chunkBytes, totalSize - offset);
    const data: ArrayBuffer = await readChunk(offset, length);
    if (data.byteLength === 0) {
      throw new Error('文件短读：offset 未达 size 即 EOF');
    }
    await sendChunk(data);
    offset += data.byteLength;
  }
}

export interface ExchangeOutcome {
  ok: boolean;
  fingerprintHex: string;
  fingerprintMatches: boolean;
  statusCode: number;
  /** 原始响应全文（头＋体原文，诊断/错误呈现用）。 */
  responseText: string;
  /** 解码后响应体（chunked 解码／CL 定长取体，complete 后整块一次解码——供 JSON 解析）。 */
  bodyText: string;
  errorText: string;
  timedOut: boolean;
}

interface ActiveTarget {
  address: string;
  port: number;
  fingerprint: string;
  /** 接收方 prepare-upload 响应回传的远端会话 ID（upload/cancel 路径权威）。 */
  remoteSessionId: string;
}

export class TlsOutboundClient implements OutboundExecutor {
  private identity: IdentitySource;
  private digest: DigestSource;
  private ownInfo: () => DeviceInfo;
  private loadPin: (fingerprint: string) => string | null;
  private readFileChunk: (fileId: string, offset: number, length: number) => Promise<ArrayBuffer>;
  private log: (line: string) => void;
  private onUploadProgress: ((sessionId: string, fileId: string, percent: number) => void) | null;
  private activeSessions: Map<string, ActiveTarget> = new Map();

  constructor(identity: IdentitySource, digest: DigestSource, ownInfo: () => DeviceInfo,
    loadPin: (fingerprint: string) => string | null,
    readFileChunk: (fileId: string, offset: number, length: number) => Promise<ArrayBuffer>,
    log: (line: string) => void,
    onUploadProgress: ((sessionId: string, fileId: string, percent: number) => void) | null) {
    this.identity = identity;
    this.digest = digest;
    this.ownInfo = ownInfo;
    this.loadPin = loadPin;
    this.readFileChunk = readFileChunk;
    this.log = log;
    this.onUploadProgress = onUploadProgress;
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
      const request: string = buildHttpRequest('POST', spec.targetAddress, port, path, 'application/json', reqJson);
      const outcome: ExchangeOutcome = await this.exchange(spec.targetAddress, port, request, spec.targetFingerprint,
        PREPARE_UPLOAD_RESPONSE_TIMEOUT_MS);
      // E2 单档：已取证书但指纹失配→立即失败，不兜底下一端口
      if (outcome.fingerprintHex !== '' && shouldDisconnectOnFingerprintMismatch(outcome.fingerprintMatches)) {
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
    const resp: PrepareUploadResponse | null = parsePrepareUploadResponse(prepared.bodyText);
    if (resp === null) {
      return { sessionId: sessionId, success: false, failureCode: 'server_error' };
    }
    const accepted: string[] = acceptedFileIds(resp);
    if (accepted.length === 0) {
      return { sessionId: sessionId, success: false, failureCode: 'declined' };
    }
    const target: ActiveTarget = { address: spec.targetAddress, port: usedPort, fingerprint: spec.targetFingerprint,
      remoteSessionId: resp.sessionId };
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
    const request: string = buildHttpRequest('POST', target.address, target.port, path, 'application/json', '');
    await this.exchange(target.address, target.port, request, target.fingerprint, RESPONSE_TIMEOUT_MS);
  }

  /** 发现面诊断 GET /info（指纹自比同 E2 单档）。 */
  async fetchInfo(host: string, port: number, expectedFp: string): Promise<ExchangeOutcome> {
    const path: string = V2_API_PREFIX + 'info';
    const request: string = buildHttpRequest('GET', host, port, path, '', '');
    return await this.exchange(host, port, request, expectedFp, RESPONSE_TIMEOUT_MS);
  }

  /** 发现面 POST /register（出示本机身份）。 */
  async register(host: string, port: number, own: DeviceInfo, expectedFp: string): Promise<ExchangeOutcome> {
    const path: string = V2_API_PREFIX + 'register';
    const request: string = buildHttpRequest('POST', host, port, path, 'application/json', deviceInfoToJson(own));
    return await this.exchange(host, port, request, expectedFp, RESPONSE_TIMEOUT_MS);
  }

  /**
   * 逐文件 upload：先发定长头（Content-Length=元数据 size），再经 streamUploadBody
   * 逐块读+送二进制 body（纯二进制无 multipart，避免全量读入拼接）；2xx 成功
   * （uploadStatusLane），其余归失败码。读失败/短读归 file_not_found（不可重试）。
   * 会话 ID 双语义钉死：URL 用 target.remoteSessionId（接收方会话表权威），
   * 进度回调 localSessionId 用发送方本地会话 ID（编排层按本地 ID 跟踪）——勿混。
   * fileId/token 同源 prepare-upload 响应（files map 键＝远端 fileId，值＝token）。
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
      `Content-Type: ${UPLOAD_CONTENT_TYPE}\r\nContent-Length: ${fileMeta.size}\r\nConnection: close\r\n\r\n`;
    let readFailed: boolean = false;
    let sentBytes: number = 0;
    const outcome: ExchangeOutcome = await this.exchangeWithSender(target.address, target.port, target.fingerprint,
      async (tls: socket.TLSSocket): Promise<void> => {
        await tls.send(header);
        try {
          await streamUploadBody(fileMeta.size, UPLOAD_CHUNK_BYTES,
            (offset: number, length: number): Promise<ArrayBuffer> => this.readFileChunk(fileId, offset, length),
            async (data: ArrayBuffer): Promise<void> => {
              await tls.send(data);
              // 累计已发送字节/文件总长计 percent（streamUploadBody 签名与循环不改）
              sentBytes += data.byteLength;
              if (this.onUploadProgress !== null && fileMeta.size > 0) {
                const percent: number = Math.min(100, Math.round(sentBytes * 100 / fileMeta.size));
                this.onUploadProgress(localSessionId, fileId, percent);
              }
            });
        } catch (err) {
          readFailed = true;
          this.log(`读取文件失败 ${fileId}: ${(err as Error).message}`);
          throw err as Error;
        }
      }, RESPONSE_TIMEOUT_MS);
    if (outcome.fingerprintHex !== '' && shouldDisconnectOnFingerprintMismatch(outcome.fingerprintMatches)) {
      return 'fingerprint_mismatch';
    }
    if (readFailed) {
      return 'file_not_found';
    }
    if (!outcome.ok) {
      return outcome.timedOut ? 'timeout' : 'connection_lost';
    }
    return uploadStatusLane(outcome.statusCode);
  }

  /**
   * 单请求 TLS 交换（字符串/整块 body）：委托 exchangeWithSender 一次性 send。
   */
  private async exchange(host: string, port: number, request: string | ArrayBuffer,
    expectedFp: string, responseTimeoutMs: number): Promise<ExchangeOutcome> {
    return await this.exchangeWithSender(host, port, expectedFp, async (tls: socket.TLSSocket): Promise<void> => {
      await tls.send(request);
    }, responseTimeoutMs);
  }

  /**
   * 单请求 TLS 交换核心：bind 0.0.0.0:0 → connect 超时双保险 → 指纹自比
   * （E2 失配即断开不发送）→ sendBody（一次性或流式逐块）→ 收拢完整响应。
   */
  private async exchangeWithSender(host: string, port: number, expectedFp: string,
    sendBody: (tls: socket.TLSSocket) => Promise<void>, responseTimeoutMs: number): Promise<ExchangeOutcome> {
    const outcome: ExchangeOutcome = {
      ok: false, fingerprintHex: '', fingerprintMatches: false, statusCode: 0,
      responseText: '', bodyText: '', errorText: '', timedOut: false
    };
    const tls: socket.TLSSocket = socket.constructTLSSocketInstance();
    const reader: HttpResponseReader = new HttpResponseReader();
    let timerId: number = -1;
    let closeGraceId: number = -1;
    try {
      const secure: socket.TLSSecureOptions = { cert: this.identity.certPem, key: this.identity.keyPem };
      const options: socket.TLSConnectOptions = {
        address: { address: host, port: port },
        secureOptions: secure,
        // E2 单档：握手层不验证书链（LocalSend 无 CA 分发面），校验全押下方
        // getRemoteCertificate 指纹自比——显式钉死，非静默降级
        skipRemoteValidation: true,
        timeout: CONNECT_TIMEOUT_MS
      };
      // netstack 约束：TLSSocket 须先 bind 本地地址 connect 才创建 TLS 会话；
      // 出站 bind 0.0.0.0:0（系统分配动态端口）
      const localBind: socket.NetAddress = { address: '0.0.0.0', port: 0, family: 1 };
      await tls.bind(localBind);
      // message/close/error 事件订阅须 bind 成功后注册（d.ts TLSSocket.on 契约：
      // 先 bind 后 on；bind 前注册不生效，接收回调静默丢失致响应超时）。
      const receive: Promise<void> = new Promise<void>((resolve: () => void, reject: (err: Error) => void) => {
        tls.on('message', (info: socket.SocketMessageInfo) => {
          reader.append(new Uint8Array(info.message));
          if (reader.isComplete()) {
            if (closeGraceId >= 0) {
              clearTimeout(closeGraceId);
              closeGraceId = -1;
            }
            resolve();
          }
        });
        tls.on('close', () => {
          if (closeSettleDecision(reader.isComplete()) === 'immediate') {
            resolve();
            return;
          }
          // close 先于 message 的事件序：候宽限窗让在途响应字节送达（收拢即
          // 提前 settle），期满仍未收拢才按连接关闭定界——防已发响应误判假败
          closeGraceId = setTimeout(() => {
            closeGraceId = -1;
            resolve();
          }, CLOSE_GRACE_MS);
        });
        tls.on('error', (err: BusinessError) => {
          // 响应已收拢时迟到的 socket 错误不掩成功（读拢优先于错误事件）
          if (errorSettleDecision(reader.isComplete()) === 'salvage') {
            resolve();
            return;
          }
          reject(new Error((err as Error).message));
        });
      });
      receive.catch((): void => {});
      let connectTimerId: number = -1;
      const connectTimeout: Promise<void> = new Promise<void>((resolve: () => void, reject: (err: Error) => void) => {
        connectTimerId = setTimeout(() => {
          reject(new Error('connect_timeout'));
        }, CONNECT_TIMEOUT_MS);
      });
      try {
        await Promise.race([tls.connect(options), connectTimeout]);
      } finally {
        if (connectTimerId >= 0) {
          clearTimeout(connectTimerId);
        }
      }
      try {
        const raw: socket.X509CertRawData = await tls.getRemoteCertificate();
        outcome.fingerprintHex = await fingerprintOfEncodingBlob(raw, this.digest);
      } catch (err) {
        this.log(`取远端证书失败: ${(err as Error).message}`);
      }
      outcome.fingerprintMatches = fingerprintsMatch(outcome.fingerprintHex, expectedFp);
      if (shouldDisconnectOnFingerprintMismatch(outcome.fingerprintMatches)) {
        // E2 单档：失配即断开记失败——不发送请求
        outcome.errorText = 'fingerprint_mismatch';
        this.log(`指纹失配断开 ${host}:${port}（远端 ${outcome.fingerprintHex.slice(0, 8)}…）`);
        return outcome;
      }
      await sendBody(tls);
      const timeoutPromise: Promise<void> = new Promise<void>((resolve: () => void, reject: (err: Error) => void) => {
        timerId = setTimeout(() => {
          reject(new Error('response_timeout'));
        }, responseTimeoutMs);
      });
      try {
        await Promise.race([receive, timeoutPromise]);
      } finally {
        if (timerId >= 0) {
          clearTimeout(timerId);
        }
      }
      outcome.responseText = reader.rawText();
      outcome.bodyText = reader.bodyText();
      outcome.ok = reader.isComplete() && !reader.isMalformed();
      outcome.statusCode = reader.statusCode();
      if (!outcome.ok) {
        outcome.errorText = reader.isMalformed() ? '响应分块编码非法' :
          (outcome.responseText === '' ? '未收到响应（连接已关闭）' : '响应不完整');
      }
    } catch (err) {
      outcome.errorText = (err as Error).message;
      outcome.timedOut = outcome.errorText.includes('timeout');
      outcome.responseText = reader.rawText();
      outcome.bodyText = reader.bodyText();
      // 响应已收拢后迟到的异常（error 事件/关闭摩擦）不掩已收拢响应
      if (reader.isComplete() && !reader.isMalformed()) {
        outcome.ok = true;
        outcome.statusCode = reader.statusCode();
        outcome.errorText = '';
        outcome.timedOut = false;
      }
    } finally {
      if (closeGraceId >= 0) {
        clearTimeout(closeGraceId);
        closeGraceId = -1;
      }
      try {
        await tls.close();
      } catch (err) {
        this.log(`close 失败: ${(err as Error).message}`);
      }
    }
    return outcome;
  }
}
