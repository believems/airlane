import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PocIdentity } from '../identity/PocIdentity';
import { PocDeviceInfo, pocDeviceInfoToJson } from '../discovery/PocDeviceInfo';
import { PocLog } from '../PocLog';
import { pocDecodeUtf8, pocEncodeUtf8 } from '../PocText';
import { pocFingerprintOfBlob } from './PocFingerprint';

const POC_TLS_TIMEOUT_MS = 5000;
// connect 超时上限：防火墙静默丢 SYN 时 OS 层 SYN 重试可达 75s，期间页内
// busy 锁死其余按钮；8s 上限保证 busy 闸及时释放（netstack 原生 timeout 为主，
// Promise.race 兜底，防平台忽略 timeout 参数）。
const POC_TLS_CONNECT_TIMEOUT_MS = 8000;
const POC_HTTP_HEADER_END = '\r\n\r\n';
const POC_HTTP_CONTENT_LENGTH_KEY = 'content-length:';

/**
 * 出站 TLS 交换结果（E2 载载形态）：指纹自比 + 原始 HTTP 响应一并带回。
 */
export interface PocExchangeResult {
  ok: boolean;
  fingerprintHex: string;
  fingerprintMatches: boolean;
  responseText: string;
  errorText: string;
}

/**
 * 报文是否已构成完整 HTTP/1.1 响应：头区终结 + Content-Length 满足
 * （无 Content-Length 时视为分段收束，交由 close 兜底）。
 */
function pocHttpResponseComplete(text: string): boolean {
  const headerEnd: number = text.indexOf(POC_HTTP_HEADER_END);
  if (headerEnd < 0) {
    return false;
  }
  const headerBlock: string = text.substring(0, headerEnd);
  const lines: string[] = headerBlock.split('\r\n');
  for (let i = 1; i < lines.length; i++) {
    const line: string = lines[i].toLowerCase();
    if (line.startsWith(POC_HTTP_CONTENT_LENGTH_KEY)) {
      const expected: number = Number(line.substring(POC_HTTP_CONTENT_LENGTH_KEY.length).trim());
      const bodyLength: number = text.length - headerEnd - 4;
      return Number.isFinite(expected) && bodyLength >= expected;
    }
  }
  return true;
}

async function pocExchange(host: string, port: number, identity: PocIdentity, method: string, path: string,
  body: string, expectedFp: string): Promise<PocExchangeResult> {
  const outcome: PocExchangeResult = {
    ok: false,
    fingerprintHex: '',
    fingerprintMatches: false,
    responseText: '',
    errorText: ''
  };
  const tls: socket.TLSSocket = socket.constructTLSSocketInstance();
  let timerId: number = -1;
  const chunks: string[] = [];
  const receive: Promise<void> = new Promise<void>((resolve, reject) => {
    tls.on('message', (info: socket.SocketMessageInfo) => {
      chunks.push(pocDecodeUtf8(info.message));
      if (pocHttpResponseComplete(chunks.join(''))) {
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
  // connect 超时/失败提前退出时 receive 不再被 await；挂空 catch 标记已处理，
  // 防 close 触发 error 事件造成未处理拒绝（不影响后续 race 对 receive 的观察）。
  receive.catch((): void => {});
  try {
    const secure: socket.TLSSecureOptions = {
      cert: identity.certPem,
      key: identity.keyPem
    };
    const options: socket.TLSConnectOptions = {
      address: { address: host, port: port },
      secureOptions: secure,
      skipRemoteValidation: true,
      // netstack 原生 connect 超时（TLSConnectOptions.timeout，API 22+，毫秒）；
      // 下方 Promise.race 同阈值兜底，双保险防平台忽略该参数。
      timeout: POC_TLS_CONNECT_TIMEOUT_MS
    };
    // netstack 约束：TLSSocket 须先 bind 本地地址，connect 才创建 TLS 会话
    // （否则 connect 即报 No bind socket）。出站客户端 bind 0.0.0.0:0（IPv4），
    // 端口 0 由系统分配临时端口。
    const localBind: socket.NetAddress = { address: '0.0.0.0', port: 0, family: 1 };
    await tls.bind(localBind);
    PocLog.append('tls-client', '本地 bind 0.0.0.0:0 完成（系统分配临时端口）');
    // connect 超时包裹：原生 timeout 为主、Promise.race 兜底。超时 reject 经
    // catch→finally close 清理 socket 防泄漏，busy 闸随页面执行器 finally 释放。
    let connectTimerId: number = -1;
    const connectTimeout: Promise<void> = new Promise<void>((resolve, reject) => {
      connectTimerId = setTimeout(() => {
        PocLog.append('tls-client', `connect 超时 ${POC_TLS_CONNECT_TIMEOUT_MS}ms（${host}:${port} 无响应）`);
        reject(new Error(`connect 超时 ${POC_TLS_CONNECT_TIMEOUT_MS}ms`));
      }, POC_TLS_CONNECT_TIMEOUT_MS);
    });
    try {
      await Promise.race([tls.connect(options), connectTimeout]);
    } finally {
      if (connectTimerId >= 0) {
        clearTimeout(connectTimerId);
      }
    }
    PocLog.append('tls-client', `${host}:${port} TLS 已连接（skipRemoteValidation）`);
    try {
      const raw: socket.X509CertRawData = await tls.getRemoteCertificate();
      outcome.fingerprintHex = await pocFingerprintOfBlob(raw);
    } catch (err) {
      PocLog.append('tls-client', `取远端证书失败: ${(err as Error).message}`);
    }
    outcome.fingerprintMatches = expectedFp !== '' && outcome.fingerprintHex === expectedFp;
    if (expectedFp === '') {
      PocLog.append('tls-client', '未提供期望指纹，跳过比对');
    } else if (outcome.fingerprintMatches) {
      PocLog.append('tls-client', `指纹比对通过 ${outcome.fingerprintHex.slice(0, 8)}…`);
    } else {
      PocLog.append('tls-client',
        `指纹比对不符：远端 ${outcome.fingerprintHex.slice(0, 8)}… 期望 ${expectedFp.slice(0, 8)}…`);
    }
    let requestText: string;
    if (method === 'GET') {
      requestText = `GET ${path} HTTP/1.1\r\nHost: ${host}:${port}\r\nConnection: close\r\n\r\n`;
    } else {
      const bodyBytes: Uint8Array = pocEncodeUtf8(body);
      requestText = `POST ${path} HTTP/1.1\r\nHost: ${host}:${port}\r\nContent-Type: application/json\r\n` +
        `Content-Length: ${bodyBytes.length}\r\nConnection: close\r\n\r\n${body}`;
    }
    await tls.send(requestText);
    PocLog.append('tls-client', `${method} ${path} 已发出`);
    const timeoutPromise: Promise<void> = new Promise<void>((resolve, reject) => {
      timerId = setTimeout(() => {
        reject(new Error(`响应超时 ${POC_TLS_TIMEOUT_MS}ms`));
      }, POC_TLS_TIMEOUT_MS);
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
    outcome.ok = pocHttpResponseComplete(text);
    if (!outcome.ok) {
      outcome.errorText = text === '' ? '未收到响应（连接已关闭）' : '响应不完整';
      PocLog.append('tls-client', `${method} ${path} 收束不完整: ${outcome.errorText}`);
    } else {
      const firstLine: number = text.indexOf('\r\n');
      PocLog.append('tls-client', `${method} ${path} 收到 ${text.length}B: ${text.substring(0, firstLine)}`);
    }
  } catch (err) {
    outcome.ok = false;
    outcome.errorText = (err as Error).message;
    outcome.responseText = chunks.join('');
    PocLog.append('tls-client', `${method} ${path} 失败: ${outcome.errorText}`);
  } finally {
    try {
      await tls.close();
    } catch (err) {
      PocLog.append('tls-client', `close 失败: ${(err as Error).message}`);
    }
  }
  return outcome;
}

export async function pocFetchInfoViaTls(host: string, port: number, identity: PocIdentity,
  expectedFp: string): Promise<PocExchangeResult> {
  PocLog.append('tls-client', `GET /info → ${host}:${port}`);
  return await pocExchange(host, port, identity, 'GET', '/api/localsend/v2/info', '', expectedFp);
}

export async function pocRegisterViaTls(host: string, port: number, identity: PocIdentity, own: PocDeviceInfo,
  expectedFp: string): Promise<PocExchangeResult> {
  PocLog.append('tls-client', `POST /register → ${host}:${port}`);
  return await pocExchange(host, port, identity, 'POST', '/api/localsend/v2/register',
    pocDeviceInfoToJson(own), expectedFp);
}
