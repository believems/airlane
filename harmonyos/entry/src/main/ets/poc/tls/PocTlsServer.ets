import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PocIdentity } from '../identity/PocIdentity';
import { PocDeviceInfo, POC_TRANSFER_PORT, makeOwnDeviceInfo, pocDeviceInfoFromJson, pocDeviceInfoToJson } from '../discovery/PocDeviceInfo';
import { PocPeerRegistry } from '../discovery/PocPeerRegistry';
import { PocLog } from '../PocLog';
import { pocDecodeUtf8, pocEncodeUtf8 } from '../PocText';
import { pocFingerprintOfBlob } from './PocFingerprint';

interface PocConnBuffer {
  buffer: string;
}

const POC_HTTP_HEADER_END = '\r\n\r\n';
const POC_HTTP_CONTENT_LENGTH_KEY = 'content-length:';

/**
 * 报文是否已构成完整 HTTP/1.1 请求：头区终结 + Content-Length 满足
 * （无 Content-Length 时视为分段收束，交由 close 兜底）。
 */
function pocHttpRequestComplete(text: string): boolean {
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

/**
 * TLS 双向服务端（LocalSend v2.2 传输面最小子集）：
 * isBidirectionalAuthentication 强制对端出示证书，getRemoteCertificate 提取指纹；
 * HTTP/1.1 仅实现 GET /info 与 POST /register 两端点。
 */
export class PocTlsServer {
  private server: socket.TLSSocketServer | null = null;
  private conns: Map<number, PocConnBuffer> = new Map();
  private identity: PocIdentity | null = null;
  private registry: PocPeerRegistry | null = null;
  private deviceModel: string = '';
  private running: boolean = false;

  async start(identity: PocIdentity, registry: PocPeerRegistry, deviceModel: string, useSelfCa: boolean): Promise<void> {
    if (this.running) {
      return;
    }
    const server: socket.TLSSocketServer = socket.constructTLSSocketServerInstance();
    server.on('connect', (conn: socket.TLSSocketConnection) => {
      this.handleConnect(conn);
    });
    server.on('error', (err: BusinessError) => {
      PocLog.append('tls-server', `error: ${(err as Error).message}`);
    });
    const secure: socket.TLSSecureOptions = {
      cert: identity.certPem,
      key: identity.keyPem,
      isBidirectionalAuthentication: true
    };
    if (useSelfCa) {
      secure.ca = identity.certPem;
    }
    const listenOptions: socket.TLSConnectOptions = {
      address: { address: '0.0.0.0', port: POC_TRANSFER_PORT },
      secureOptions: secure
    };
    await server.listen(listenOptions);
    this.server = server;
    this.identity = identity;
    this.registry = registry;
    this.deviceModel = deviceModel;
    this.running = true;
    PocLog.append('tls-server',
      `listen 0.0.0.0:${POC_TRANSFER_PORT} 双向认证=${useSelfCa ? '自签 CA' : '无 CA'}`);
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
        PocLog.append('tls-server', `close 失败: ${(err as Error).message}`);
      });
    }
    this.conns.clear();
    this.server = null;
    this.identity = null;
    this.registry = null;
    this.running = false;
    PocLog.append('tls-server', '已停止');
  }

  private handleConnect(conn: socket.TLSSocketConnection): void {
    this.conns.set(conn.clientId, { buffer: '' });
    PocLog.append('tls-server', `conn#${conn.clientId} 接入`);
    this.logRemoteFingerprint(conn);
    conn.on('message', (info: socket.SocketMessageInfo) => {
      const buffer = this.conns.get(conn.clientId);
      if (buffer === undefined) {
        return;
      }
      buffer.buffer += pocDecodeUtf8(info.message);
      if (!pocHttpRequestComplete(buffer.buffer)) {
        return;
      }
      const requestText: string = buffer.buffer;
      this.conns.delete(conn.clientId);
      this.serveRequest(conn, requestText).catch((err: BusinessError) => {
        PocLog.append('tls-server', `conn#${conn.clientId} 响应失败: ${(err as Error).message}`);
      });
    });
    conn.on('close', () => {
      this.conns.delete(conn.clientId);
    });
    conn.on('error', (err: BusinessError) => {
      PocLog.append('tls-server', `conn#${conn.clientId} error: ${(err as Error).message}`);
      this.conns.delete(conn.clientId);
    });
  }

  private async logRemoteFingerprint(conn: socket.TLSSocketConnection): Promise<void> {
    try {
      const raw: socket.X509CertRawData = await conn.getRemoteCertificate();
      const fingerprintHex: string = await pocFingerprintOfBlob(raw);
      PocLog.append('tls-server', `conn#${conn.clientId} 远端证书指纹 ${fingerprintHex.slice(0, 16)}…`);
    } catch (err) {
      PocLog.append('tls-server', `conn#${conn.clientId} 取远端证书失败: ${(err as Error).message}`);
    }
  }

  private async serveRequest(conn: socket.TLSSocketConnection, requestText: string): Promise<void> {
    const identity = this.identity;
    if (identity === null) {
      return;
    }
    const headerEnd: number = requestText.indexOf(POC_HTTP_HEADER_END);
    const headerBlock: string = headerEnd >= 0 ? requestText.substring(0, headerEnd) : requestText;
    const body: string = headerEnd >= 0 ? requestText.substring(headerEnd + 4) : '';
    const lines: string[] = headerBlock.split('\r\n');
    const parts: string[] = lines.length > 0 ? lines[0].split(' ') : [];
    const method: string = parts.length > 0 ? parts[0] : '';
    const path: string = parts.length > 1 ? parts[1] : '';
    let status = 404;
    let statusText = 'Not Found';
    let contentType = 'text/plain; charset=utf-8';
    let responseBody = '';
    if (method === 'GET' && path === '/api/localsend/v2/info') {
      status = 200;
      statusText = 'OK';
      contentType = 'application/json';
      responseBody = pocDeviceInfoToJson(makeOwnDeviceInfo(identity.fingerprintHex, this.deviceModel, false));
    } else if (method === 'POST' && path === '/api/localsend/v2/register') {
      const registry = this.registry;
      const info: PocDeviceInfo | null = pocDeviceInfoFromJson(body);
      if (registry === null || info === null) {
        status = 400;
        statusText = 'Bad Request';
      } else {
        const remote: socket.NetAddress = await conn.getRemoteAddress();
        registry.upsert(info, remote.address);
        PocLog.append('tls-server',
          `register ${info.alias} fp=${info.fingerprint.slice(0, 8)}… from ${remote.address}:${remote.port}`);
        status = 204;
        statusText = 'No Content';
      }
    }
    PocLog.append('tls-server', `conn#${conn.clientId} ${method} ${path} → ${status}（body ${body.length}B）`);
    const response: string = `HTTP/1.1 ${status} ${statusText}\r\nContent-Type: ${contentType}\r\n` +
      `Content-Length: ${pocEncodeUtf8(responseBody).length}\r\nConnection: close\r\n\r\n${responseBody}`;
    await conn.send(response);
    await conn.close();
  }
}
