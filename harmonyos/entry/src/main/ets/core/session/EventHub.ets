/**
 * 引擎事件总线（B 稿 §3.3 事件流契约）：五类业务事件 + heartbeat（10s
 * 周期门），引擎级全局单调序号单源（跨会话）；消费侧按序号丢弃乱序旧事件。
 * 与 TransferMachine 会话内序号两层独立（阶段 2 不交互，接线归 UI 装配批）。
 */

export enum EventKind {
  TRANSFER_CHANGED = 'transfer_changed',
  TRANSFER_PROGRESS = 'transfer_progress',
  PEERS_CHANGED = 'peers_changed',
  HISTORY_CHANGED = 'history_changed',
  CONFIG_CHANGED = 'config_changed',
  HEARTBEAT = 'heartbeat'
}

export const HEARTBEAT_PERIOD_SECS = 10;

export interface EngineEvent {
  kind: EventKind;
  sequence: number;
  payload: string;
}

export class EventHub {
  private subscribers: ((event: EngineEvent) => void)[] = [];
  private sequenceValue: number = 0;
  private lastHeartbeatMs: number | null = null;
  private clock: () => number;

  constructor(clock: (() => number) | null) {
    this.clock = clock !== null ? clock : (): number => Date.now();
  }

  subscribe(handler: (event: EngineEvent) => void): void {
    this.subscribers.push(handler);
  }

  unsubscribe(handler: (event: EngineEvent) => void): void {
    this.subscribers = this.subscribers.filter((candidate: (event: EngineEvent) => void): boolean =>
      candidate !== handler);
  }

  /**
   * 引擎级序号单源：每发必 +1（跨会话全局单调），快照分发容忍订阅者
   * 在回调内退订。
   */
  emit(kind: EventKind, payload: string): void {
    this.sequenceValue += 1;
    const event: EngineEvent = { kind: kind, sequence: this.sequenceValue, payload: payload };
    const snapshot: ((event: EngineEvent) => void)[] = this.subscribers.slice();
    for (const handler of snapshot) {
      handler(event);
    }
  }

  /**
   * 心跳周期门：距上次心跳 >= 10s 才发（首 tick 立即发，payload 空串）；
   * nowMs 由调用方自注入时钟同源供给，心跳与业务事件共用同一序号流。
   */
  heartbeatTick(nowMs: number): void {
    if (this.lastHeartbeatMs !== null &&
      nowMs - this.lastHeartbeatMs < HEARTBEAT_PERIOD_SECS * 1000) {
      return;
    }
    this.lastHeartbeatMs = nowMs;
    this.emit(EventKind.HEARTBEAT, '');
  }

  lastSequence(): number {
    return this.sequenceValue;
  }
}

/**
 * 消费侧乱序丢弃判定：序号严格大于 lastSeen 才收（UI 按序号丢弃旧事件）。
 */
export function acceptsEvent(lastSeenSequence: number, event: EngineEvent): boolean {
  return event.sequence > lastSeenSequence;
}