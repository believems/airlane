/**
 * 出站 TLS 客户端（LocalSend v2.2 传输面，netstack 设备 API 薄壳，implements
 * OutboundExecutor）：每请求 bind 0.0.0.0:0 → connect（timeout 8s 双保险）→
 * getRemoteCertificate → DER SHA-256 自比指纹（E2 单档：失配即断开记失败，
 * 无容忍档）→ prepare-upload（携 pin 记忆）→ 解析 token 子集 → 逐文件 POST
 * /upload（二进制 body）→ 汇总；cancelInFlight 发 POST /cancel。
 * skipRemoteValidation 现状：握手层不验证书链，校验全押握手后指纹自比（E2
 * 定档单档，LocalSend 无 CA 分发面）——显式钉死非静默降级。
 * 本机身份/文件读取/PIN 记忆经构造注入（netstack 薄壳，配置与编排归调用方）。
 * 日志经注入回调（netstack 零 PocLog 直依）。运行时互操作挂真机（模拟器
 * TLSSocket 接收路径平台缺陷）。
 */
import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DeviceInfo, TRANSFER_PORT, deviceInfoToJson } from '../core/discovery/DeviceInfo';
import { IdentitySource } from '../core/identity/IdentitySource';
import { DigestSource, fingerprintsMatch } from '../core/identity/Fingerprint';
import { FileMetadata, PrepareUploadRequest, PrepareUploadResponse, prepareUploadRequestToJson,
  parsePrepareUploadResponse, acceptedFileIds } from '../core/transfer/ProtocolMessages';
import { OutboundExecutor, OutboundSpec, OutboundResult } from '../core/transfer/OutboundQueue';
import { decodeUtf8, encodeUtf8 } from '../core/Text';
import { fingerprintOfEncodingBlob } from './CertDigest';
import { buildHttpRequest, V2_API_PREFIX } from './HttpWire';

const CONNECT_TIMEOUT_MS = 8000;
const RESPONSE_TIMEOUT_MS = 5000;
const HTTP_HEADER_END = '\r\n\r\n';
const CONTENT_LENGTH_KEY = 'content-length:';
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
  responseText: string;
  errorText: string;
  timedOut: boolean;
}

interface ActiveTarget {
  address: string;
  port: number;
  fingerprint: string;
}

function httpResponseComplete(text: string): boolean {
  const headerEnd: number = text.indexOf(HTTP_HEADER_END);
  if (headerEnd < 0) {
    return false;
  }
  const lines: string[] = text.substring(0, headerEnd).split('\r\n');
  for (let i = 1; i < lines.length; i++) {
    const lower: string = lines[i].toLowerCase();
    if (lower.startsWith(CONTENT_LENGTH_KEY)) {
      const expected: number = Number(lower.substring(CONTENT_LENGTH_KEY.length).trim());
      const bodyLength: number = encodeUtf8(text.substring(headerEnd + 4)).length;
      return Number.isFinite(expected) && bodyLength >= expected;
    }
  }
  return true;
}

function parseStatusCode(text: string): number {
  const lineEnd: number = text.indexOf('\r\n');
  const firstLine: string = lineEnd >= 0 ? text.substring(0, lineEnd) : text;
  const parts: string[] = firstLine.split(' ');
  if (parts.length >= 2) {
    const code: number = Number(parts[1]);
    if (Number.isFinite(code)) {
      return code;
    }
  }
  return 0;
}

function responseBody(text: string): string {
  const headerEnd: number = text.indexOf(HTTP_HEADER_END);
  return headerEnd >= 0 ? text.substring(headerEnd + 4) : '';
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
      const outcome: ExchangeOutcome = await this.exchange(spec.targetAddress, port, request, spec.targetFingerprint);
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
    if (prepared.statusCode === 401) {
      return { sessionId: sessionId, success: false, failureCode: 'unauthorized' };
    }
    if (prepared.statusCode === 403) {
      return { sessionId: sessionId, success: false, failureCode: 'declined' };
    }
    if (prepared.statusCode !== 200) {
      return { sessionId: sessionId, success: false, failureCode: 'server_error' };
    }
    const resp: PrepareUploadResponse | null = parsePrepareUploadResponse(responseBody(prepared.responseText));
    if (resp === null) {
      return { sessionId: sessionId, success: false, failureCode: 'server_error' };
    }
    const accepted: string[] = acceptedFileIds(resp);
    if (accepted.length === 0) {
      return { sessionId: sessionId, success: false, failureCode: 'declined' };
    }
    const target: ActiveTarget = { address: spec.targetAddress, port: usedPort, fingerprint: spec.targetFingerprint };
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
    const path: string = `${V2_API_PREFIX}cancel?sessionId=${encodeURIComponent(sessionId)}`;
    const request: string = buildHttpRequest('POST', target.address, target.port, path, 'application/json', '');
    await this.exchange(target.address, target.port, request, target.fingerprint);
  }

  /** 发现面诊断 GET /info（指纹自比同 E2 单档）。 */
  async fetchInfo(host: string, port: number, expectedFp: string): Promise<ExchangeOutcome> {
    const path: string = V2_API_PREFIX + 'info';
    const request: string = buildHttpRequest('GET', host, port, path, '', '');
    return await this.exchange(host, port, request, expectedFp);
  }

  /** 发现面 POST /register（出示本机身份）。 */
  async register(host: string, port: number, own: DeviceInfo, expectedFp: string): Promise<ExchangeOutcome> {
    const path: string = V2_API_PREFIX + 'register';
    const request: string = buildHttpRequest('POST', host, port, path, 'application/json', deviceInfoToJson(own));
    return await this.exchange(host, port, request, expectedFp);
  }

  /**
   * 逐文件 upload：先发定长头（Content-Length=元数据 size），再经 streamUploadBody
   * 逐块读+送二进制 body（纯二进制无 multipart，避免全量读入拼接）；204 成功，
   * 其余归失败码。读失败/短读归 file_not_found（不可重试）。
   */
  private async uploadFile(target: ActiveTarget, sessionId: string, fileId: string, token: string,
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
    const path: string = `${V2_API_PREFIX}upload?sessionId=${encodeURIComponent(sessionId)}` +
      `&fileId=${encodeURIComponent(fileId)}&token=${encodeURIComponent(token)}`;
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
                this.onUploadProgress(sessionId, fileId, percent);
              }
            });
        } catch (err) {
          readFailed = true;
          this.log(`读取文件失败 ${fileId}: ${(err as Error).message}`);
          throw err as Error;
        }
      });
    if (outcome.fingerprintHex !== '' && shouldDisconnectOnFingerprintMismatch(outcome.fingerprintMatches)) {
      return 'fingerprint_mismatch';
    }
    if (readFailed) {
      return 'file_not_found';
    }
    if (!outcome.ok) {
      return outcome.timedOut ? 'timeout' : 'connection_lost';
    }
    if (outcome.statusCode === 204) {
      return '';
    }
    if (outcome.statusCode === 401) {
      return 'unauthorized';
    }
    if (outcome.statusCode === 403) {
      return 'declined';
    }
    return 'server_error';
  }

  /**
   * 单请求 TLS 交换（字符串/整块 body）：委托 exchangeWithSender 一次性 send。
   */
  private async exchange(host: string, port: number, request: string | ArrayBuffer,
    expectedFp: string): Promise<ExchangeOutcome> {
    return await this.exchangeWithSender(host, port, expectedFp, async (tls: socket.TLSSocket): Promise<void> => {
      await tls.send(request);
    });
  }

  /**
   * 单请求 TLS 交换核心：bind 0.0.0.0:0 → connect 超时双保险 → 指纹自比
   * （E2 失配即断开不发送）→ sendBody（一次性或流式逐块）→ 收拢完整响应。
   */
  private async exchangeWithSender(host: string, port: number, expectedFp: string,
    sendBody: (tls: socket.TLSSocket) => Promise<void>): Promise<ExchangeOutcome> {
    const outcome: ExchangeOutcome = {
      ok: false, fingerprintHex: '', fingerprintMatches: false, statusCode: 0,
      responseText: '', errorText: '', timedOut: false
    };
    const tls: socket.TLSSocket = socket.constructTLSSocketInstance();
    const chunks: string[] = [];
    let timerId: number = -1;
    const receive: Promise<void> = new Promise<void>((resolve: () => void, reject: (err: Error) => void) => {
      tls.on('message', (info: socket.SocketMessageInfo) => {
        chunks.push(decodeUtf8(new Uint8Array(info.message)));
        if (httpResponseComplete(chunks.join(''))) {
          resolve();
        }
      });
      tls.on('close', () => {
        resolve();
      });
      tls.on('error', (err: BusinessError) => {
        reject(new Error((err as Error).message));
      });
    });
    receive.catch((): void => {});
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
        }, RESPONSE_TIMEOUT_MS);
      });
      try {
        await Promise.race([receive, timeoutPromise]);
      } finally {
        if (timerId >= 0) {
          clearTimeout(timerId);
        }
      }
      const text: string = chunks.join('');
      outcome.responseText = text;
      outcome.ok = httpResponseComplete(text);
      outcome.statusCode = parseStatusCode(text);
      if (!outcome.ok) {
        outcome.errorText = text === '' ? '未收到响应（连接已关闭）' : '响应不完整';
      }
    } catch (err) {
      outcome.errorText = (err as Error).message;
      outcome.timedOut = outcome.errorText.includes('timeout');
      outcome.responseText = chunks.join('');
    } finally {
      try {
        await tls.close();
      } catch (err) {
        this.log(`close 失败: ${(err as Error).message}`);
      }
    }
    return outcome;
  }
}
