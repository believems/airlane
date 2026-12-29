import { describe, it, expect } from '@ohos/hypium';
import { EventKind, EngineEvent, EventHub, HEARTBEAT_PERIOD_SECS,
  acceptsEvent } from '../main/ets/core/session/EventHub';

/**
 * EventHub 单测：引擎级全局单调序号（emit 每发 +1）、heartbeat 10s 周期门
 * （首 tick 立即发、9999ms 不发、10000ms 发）、订阅/退订分发、逐订阅者异常
 * 隔离（单订阅者抛出不炸发布与后续订阅者）、消费侧乱序丢弃判定（acceptsEvent）、
 * 心跳与业务事件共用同一序号流。
 * 引擎级序号与 TransferMachine 会话内序号两层独立（阶段 2 不交互）。
 */
export default function eventHubTest() {
  describe('EventHubTest', () => {
    it('emit_sequenceMonotonic', 0, () => {
      const hub: EventHub = new EventHub(null);
      const events: EngineEvent[] = [];
      hub.subscribe((event: EngineEvent): void => {
        events.push(event);
      });
      hub.emit(EventKind.TRANSFER_CHANGED, 'session:s-1:queued');
      hub.emit(EventKind.TRANSFER_PROGRESS, 'progress:f1:40:40');
      hub.emit(EventKind.PEERS_CHANGED, 'peers:3');
      hub.emit(EventKind.HISTORY_CHANGED, 'history:incoming');
      hub.emit(EventKind.CONFIG_CHANGED, 'config:gate');
      expect(events.length).assertEqual(5);
      for (let i = 0; i < events.length; i++) {
        expect(events[i].sequence).assertEqual(i + 1);
      }
      for (let i = 1; i < events.length; i++) {
        expect(events[i].sequence).assertLarger(events[i - 1].sequence);
      }
      expect(hub.lastSequence()).assertEqual(5);
      expect(events[0].kind).assertEqual(EventKind.TRANSFER_CHANGED);
      expect(events[0].payload).assertEqual('session:s-1:queued');
    });

    it('heartbeat_periodGated', 0, () => {
      expect(HEARTBEAT_PERIOD_SECS).assertEqual(10);
      const hub: EventHub = new EventHub(null);
      const events: EngineEvent[] = [];
      hub.subscribe((event: EngineEvent): void => {
        events.push(event);
      });
      // 首 tick 立即发（payload 空串）
      hub.heartbeatTick(0);
      expect(events.length).assertEqual(1);
      expect(events[0].kind).assertEqual(EventKind.HEARTBEAT);
      expect(events[0].payload).assertEqual('');
      // 9999ms 周期未满不发
      hub.heartbeatTick(9999);
      expect(events.length).assertEqual(1);
      // 10000ms 恰满周期发
      hub.heartbeatTick(10000);
      expect(events.length).assertEqual(2);
      expect(events[1].kind).assertEqual(EventKind.HEARTBEAT);
      // 下一周期同口径
      hub.heartbeatTick(19999);
      expect(events.length).assertEqual(2);
      hub.heartbeatTick(20000);
      expect(events.length).assertEqual(3);
    });

    it('subscribe_unsubscribe_dispatch', 0, () => {
      const hub: EventHub = new EventHub(null);
      const first: EngineEvent[] = [];
      const second: EngineEvent[] = [];
      const firstHandler = (event: EngineEvent): void => {
        first.push(event);
      };
      const secondHandler = (event: EngineEvent): void => {
        second.push(event);
      };
      hub.subscribe(firstHandler);
      hub.subscribe(secondHandler);
      hub.emit(EventKind.TRANSFER_CHANGED, 'a');
      hub.emit(EventKind.CONFIG_CHANGED, 'b');
      // 两订阅者各收全量
      expect(first.length).assertEqual(2);
      expect(second.length).assertEqual(2);
      hub.unsubscribe(firstHandler);
      hub.emit(EventKind.PEERS_CHANGED, 'c');
      // 退订后不再收，另一订阅者不受影响
      expect(first.length).assertEqual(2);
      expect(second.length).assertEqual(3);
      expect(second[2].payload).assertEqual('c');
    });

    it('acceptsEvent_dropsStale', 0, () => {
      const stale: EngineEvent = { kind: EventKind.TRANSFER_CHANGED, sequence: 5, payload: '' };
      const fresh: EngineEvent = { kind: EventKind.TRANSFER_CHANGED, sequence: 6, payload: '' };
      const older: EngineEvent = { kind: EventKind.TRANSFER_PROGRESS, sequence: 4, payload: '' };
      // lastSeen=5：序号 5/4 丢弃，6 接收（严格大于才收）
      expect(acceptsEvent(5, stale)).assertFalse();
      expect(acceptsEvent(5, older)).assertFalse();
      expect(acceptsEvent(5, fresh)).assertTrue();
      expect(acceptsEvent(0, stale)).assertTrue();
    });

    it('heartbeat_carriesFreshSequence', 0, () => {
      // 心跳与业务事件共用同一序号流：心跳后业务事件序号续增
      const hub: EventHub = new EventHub(null);
      const events: EngineEvent[] = [];
      hub.subscribe((event: EngineEvent): void => {
        events.push(event);
      });
      hub.emit(EventKind.TRANSFER_CHANGED, 'session:s-1:transferring');
      hub.heartbeatTick(0);
      hub.emit(EventKind.TRANSFER_PROGRESS, 'progress:f1:10:10');
      expect(events.length).assertEqual(3);
      expect(events[0].sequence).assertEqual(1);
      expect(events[1].sequence).assertEqual(2);
      expect(events[1].kind).assertEqual(EventKind.HEARTBEAT);
      expect(events[2].sequence).assertEqual(3);
      expect(hub.lastSequence()).assertEqual(3);
    });

    it('emit_subscriberThrowIsolated', 0, () => {
      // 逐订阅者隔离：首个订阅者回调抛异常不炸发布路径、不阻断后续订阅者
      // 与下一次发布；序号已递增不回退
      const hub: EventHub = new EventHub(null);
      const second: EngineEvent[] = [];
      let throwCount: number = 0;
      hub.subscribe((_event: EngineEvent): void => {
        throwCount += 1;
        throw new Error('subscriber_boom');
      });
      hub.subscribe((event: EngineEvent): void => {
        second.push(event);
      });
      hub.emit(EventKind.TRANSFER_CHANGED, 'a');
      // 抛异常订阅者之后（快照序）的第二订阅者仍收当次事件
      expect(second.length).assertEqual(1);
      expect(second[0].payload).assertEqual('a');
      expect(hub.lastSequence()).assertEqual(1);
      hub.emit(EventKind.CONFIG_CHANGED, 'b');
      expect(second.length).assertEqual(2);
      expect(second[1].payload).assertEqual('b');
      expect(throwCount).assertEqual(2);
      expect(hub.lastSequence()).assertEqual(2);
    });
  });
}