/**
 * TransportBridge 脚本化 fake（host 单测注入面，零 kit import）：事件序列
 * 注入（emit 即时分发/queue 缓存批量分发；多监听器扇出——与 FFI 进程级
 * 扇出同构）＋方法调用记录（args 结构化，断言面）＋两档注入位
 * （startServerError/chunkProvideAccepts）。
 */
import { TransportBridge, TransportEvent, TransportServerConfig, TransportExchangeSpec,
  TransportUploadFdSpec, TransportUploadChunkedSpec, TransportSessionFile } from './TransportBridge';

export interface RecordedStartServer {
  method: 'startServer';
  config: TransportServerConfig;
}

export interface RecordedStopServer {
  method: 'stopServer';
}

export interface RecordedRespondControl {
  method: 'respondControl';
  reqId: number;
  statusCode: number;
  contentType: string;
  body: string;
}

export interface RecordedRegisterSession {
  method: 'registerSession';
  sessionId: string;
  files: TransportSessionFile[];
  stagingDir: string;
}

export interface RecordedCancelSession {
  method: 'cancelSession';
  sessionId: string;
}

export interface RecordedUpdatePinGate {
  method: 'updatePinGate';
  enabled: boolean;
}

export interface RecordedExchange {
  method: 'exchange';
  reqId: number;
  spec: TransportExchangeSpec;
}

export interface RecordedExchangeUpload {
  method: 'exchangeUpload';
  reqId: number;
  spec: TransportUploadFdSpec;
}

export interface RecordedExchangeUploadChunked {
  method: 'exchangeUploadChunked';
  reqId: number;
  spec: TransportUploadChunkedSpec;
}

export interface RecordedChunkProvide {
  method: 'chunkProvide';
  reqId: number;
  data: ArrayBuffer;
}

export interface RecordedCancelExchange {
  method: 'cancelExchange';
  reqId: number;
}

export interface RecordedSetDebugLog {
  method: 'setDebugLog';
  enabled: boolean;
}

export type RecordedCall = RecordedStartServer | RecordedStopServer | RecordedRespondControl |
  RecordedRegisterSession | RecordedCancelSession | RecordedUpdatePinGate | RecordedExchange |
  RecordedExchangeUpload | RecordedExchangeUploadChunked | RecordedChunkProvide |
  RecordedCancelExchange | RecordedSetDebugLog;

export class FakeTransportBridge implements TransportBridge {
  /** 调用记录（按调用序追加；断言面）。 */
  calls: RecordedCall[] = [];
  /** queue 缓存的待分发事件（dispatchQueued 逐条 emit）。 */
  pendingEvents: TransportEvent[] = [];
  /** 已分发事件（emit 追加；断言面）。 */
  emittedEvents: TransportEvent[] = [];
  /** startServer 注入失败（非 null 时 reject）。 */
  startServerError: Error | null = null;
  /** chunkProvide 受理档注入（true 受理入窗/false 窗满拒收）。 */
  chunkProvideAccepts: boolean = true;
  private listeners: ((event: TransportEvent) => void)[] = [];

  onEvent(cb: (event: TransportEvent) => void): void {
    this.listeners.push(cb);
  }

  async startServer(config: TransportServerConfig): Promise<void> {
    this.calls.push({ method: 'startServer', config: config });
    if (this.startServerError !== null) {
      throw this.startServerError;
    }
  }

  stopServer(): void {
    this.calls.push({ method: 'stopServer' });
  }

  respondControl(reqId: number, statusCode: number, contentType: string, body: string): void {
    this.calls.push({ method: 'respondControl', reqId: reqId, statusCode: statusCode,
      contentType: contentType, body: body });
  }

  registerSession(sessionId: string, files: TransportSessionFile[], stagingDir: string): void {
    this.calls.push({ method: 'registerSession', sessionId: sessionId, files: files,
      stagingDir: stagingDir });
  }

  cancelSession(sessionId: string): void {
    this.calls.push({ method: 'cancelSession', sessionId: sessionId });
  }

  updatePinGate(enabled: boolean): void {
    this.calls.push({ method: 'updatePinGate', enabled: enabled });
  }

  exchange(reqId: number, spec: TransportExchangeSpec): void {
    this.calls.push({ method: 'exchange', reqId: reqId, spec: spec });
  }

  exchangeUpload(reqId: number, spec: TransportUploadFdSpec): void {
    this.calls.push({ method: 'exchangeUpload', reqId: reqId, spec: spec });
  }

  exchangeUploadChunked(reqId: number, spec: TransportUploadChunkedSpec): void {
    this.calls.push({ method: 'exchangeUploadChunked', reqId: reqId, spec: spec });
  }

  chunkProvide(reqId: number, data: ArrayBuffer): boolean {
    this.calls.push({ method: 'chunkProvide', reqId: reqId, data: data });
    return this.chunkProvideAccepts;
  }

  cancelExchange(reqId: number): void {
    this.calls.push({ method: 'cancelExchange', reqId: reqId });
  }

  setDebugLog(enabled: boolean): void {
    this.calls.push({ method: 'setDebugLog', enabled: enabled });
  }

  async discoveryAnnounce(): Promise<void> {
    throw new Error('discoveryAnnounce 方法位预留（发现层承载面）未实现');
  }

  async discoveryRecv(): Promise<void> {
    throw new Error('discoveryRecv 方法位预留（发现层承载面）未实现');
  }

  /** 事件注入（即时扇出至 onEvent 登记的全部监听器）。 */
  emit(event: TransportEvent): void {
    this.emittedEvents.push(event);
    for (const listener of this.listeners.slice()) {
      listener(event);
    }
  }

  /** 事件缓存入队（dispatchQueued 消费；脚本化批量序列面）。 */
  queue(event: TransportEvent): void {
    this.pendingEvents.push(event);
  }

  /** 缓存事件按序分发（逐条 emit）。 */
  dispatchQueued(): void {
    while (this.pendingEvents.length > 0) {
      const event: TransportEvent = this.pendingEvents.shift()!;
      this.emit(event);
    }
  }

  /** 调用记录中指定方法的序（-1＝未调用）。 */
  callIndexOf(method: string): number {
    for (let i: number = 0; i < this.calls.length; i += 1) {
      if (this.calls[i].method === method) {
        return i;
      }
    }
    return -1;
  }
}
