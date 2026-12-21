import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PocLog } from '../PocLog';
import { pocDecodeUtf8, pocEncodeUtf8 } from '../PocText';

export const POC_WEB_SHARE_PORT = 53319;
const POC_WEB_SHARE_BODY = 'AirLane PoC Web Share';
const POC_HTTP_HEADER_END = '\r\n\r\n';

interface PocWebConnBuffer {
  buffer: string;
}

/**
 * 明文 TCP 53319 最小 Web 分享服务（PoC 对照通道）：
 * TCPSocketServer.listen(NetAddress) → 每连接收完整请求头 →
 * 任意方法/任意路径回 200 纯文本页（单行 body），Connection: close，
 * 发完即关连接。浏览器实测后置。
 */
export class PocPlainHttpServer {
  private server: socket.TCPSocketServer | null = null;
  private conns: Map<number, PocWebConnBuffer> = new Map();
  private running: boolean = false;

  async start(): Promise<void> {
    if (this.running) {
      return;
    }
    const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    server.on('connect', (conn: socket.TCPSocketConnection) => {
      this.handleConnect(conn);
    });
    server.on('error', (err: BusinessError) => {
      PocLog.append('web-share', `error: ${(err as Error).message}`);
    });
    const address: socket.NetAddress = { address: '0.0.0.0', port: POC_WEB_SHARE_PORT };
    await server.listen(address);
    this.server = server;
    this.running = true;
    PocLog.append('web-share', `listen 0.0.0.0:${POC_WEB_SHARE_PORT}`);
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
        PocLog.append('web-share', `close 失败: ${(err as Error).message}`);
      });
    }
    this.conns.clear();
    this.server = null;
    this.running = false;
    PocLog.append('web-share', '已停止');
  }

  private handleConnect(conn: socket.TCPSocketConnection): void {
    this.conns.set(conn.clientId, { buffer: '' });
    PocLog.append('web-share', `conn#${conn.clientId} 接入`);
    conn.on('message', (info: socket.SocketMessageInfo) => {
      const buffer = this.conns.get(conn.clientId);
      if (buffer === undefined) {
        return;
      }
      buffer.buffer += pocDecodeUtf8(info.message);
      if (buffer.buffer.indexOf(POC_HTTP_HEADER_END) < 0) {
        return;
      }
      this.conns.delete(conn.clientId);
      this.serveRequest(conn, buffer.buffer).catch((err: BusinessError) => {
        PocLog.append('web-share', `conn#${conn.clientId} 响应失败: ${(err as Error).message}`);
      });
    });
    conn.on('close', () => {
      this.conns.delete(conn.clientId);
    });
    conn.on('error', (err: BusinessError) => {
      PocLog.append('web-share', `conn#${conn.clientId} error: ${(err as Error).message}`);
      this.conns.delete(conn.clientId);
    });
  }

  /**
   * 最小 HTTP/1.1 应答：请求行原样入日志，任意方法/路径均 200 文本页；
   * Content-Length 按字节计，Connection: close，发完关连接。
   */
  private async serveRequest(conn: socket.TCPSocketConnection, requestText: string): Promise<void> {
    const firstLineEnd: number = requestText.indexOf('\r\n');
    const requestLine: string = firstLineEnd >= 0 ? requestText.substring(0, firstLineEnd) : requestText;
    const bodyBytes: Uint8Array = pocEncodeUtf8(POC_WEB_SHARE_BODY);
    const response: string = `HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n` +
      `Content-Length: ${bodyBytes.length}\r\nConnection: close\r\n\r\n${POC_WEB_SHARE_BODY}`;
    PocLog.append('web-share', `conn#${conn.clientId} ${requestLine} → 200（${bodyBytes.length}B body）`);
    const options: socket.TCPSendOptions = { data: response };
    await conn.send(options);
    await conn.close();
  }
}
