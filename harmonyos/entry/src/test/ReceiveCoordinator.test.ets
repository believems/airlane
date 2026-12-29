import { describe, it, expect } from '@ohos/hypium';
import { ReceiveCoordinator, ReceiveDeps, rejectBubbleEligible } from '../main/ets/runtime/ReceiveCoordinator';
import { IncomingRequest, AuthorizationResult, AuthorizationDecision,
  SavedFileSummary } from '../main/ets/policy/IncomingTransferHandler';
import { DeviceInfo, makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';
import { FileMetadata, makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';
import { AccessGate } from '../main/ets/core/security/AccessPolicy';
import { TransferMachine, TransferSessionState, TransferFileState } from '../main/ets/core/session/TransferMachine';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { GallerySessionSnapshot } from '../main/ets/runtime/GallerySavePlan';
import { InboundUploadStream, UploadStreamResult } from '../main/ets/core/transfer/InboundUploadStream';
import { StagingDigest, StagingEnv, StagingFs } from '../main/ets/core/transfer/Staging';

class FakeClock {
  nowMs: number = 0;
}

class DepsState {
  gate: AccessGate = AccessGate.ASK;
  trusted: boolean = false;
  stagingRoot: string = '/sandbox/staging';
  events: string[] = [];
  saved: HistoryEntryRecord[][] = [];
}

class DecisionGate {
  resolve: ((v: boolean | null) => void) | null = null;
}

/** 图库 sink 捕获器（类字段免控制流 null 收窄，闭包赋值可观测）。 */
class GallerySinkCapture {
  snapshot: GallerySessionSnapshot | null = null;
  sessionId: string = '';
}

/** 内存 fake 文件系统：Map<path, ArrayBuffer> 文件集+句柄表（落盘路径形态核验用）。 */
class MemoryFs implements StagingFs {
  files: Map<string, ArrayBuffer> = new Map();
  dirs: Set<string> = new Set();
  private handles: Map<number, string> = new Map();
  private nextHandle: number = 1;

  exists(path: string): boolean {
    return this.files.has(path) || this.dirs.has(path);
  }

  mkdir(path: string): void {
    this.dirs.add(path);
  }

  listNames(dir: string): string[] {
    const names: string[] = [];
    this.files.forEach((value: ArrayBuffer, key: string): void => {
      const slash: number = key.lastIndexOf('/');
      const parent: string = slash >= 0 ? key.substring(0, slash) : '';
      if (parent === dir) {
        names.push(slash >= 0 ? key.substring(slash + 1) : key);
      }
    });
    return names;
  }

  openWrite(path: string): number {
    this.files.set(path, new ArrayBuffer(0));
    const handle: number = this.nextHandle;
    this.nextHandle += 1;
    this.handles.set(handle, path);
    return handle;
  }

  write(handle: number, data: ArrayBuffer): void {
    const path: string | undefined = this.handles.get(handle);
    if (path === undefined) {
      throw new Error(`fake fs: 未知句柄 ${handle}`);
    }
    const old: ArrayBuffer | undefined = this.files.get(path);
    const previous: ArrayBuffer = old === undefined ? new ArrayBuffer(0) : old;
    const combined: ArrayBuffer = new ArrayBuffer(previous.byteLength + data.byteLength);
    const view: Uint8Array = new Uint8Array(combined);
    view.set(new Uint8Array(previous), 0);
    view.set(new Uint8Array(data), previous.byteLength);
    this.files.set(path, combined);
  }

  sync(handle: number): void {
    if (!this.handles.has(handle)) {
      throw new Error(`fake fs: 未知句柄 ${handle}`);
    }
  }

  close(handle: number): void {
    this.handles.delete(handle);
  }

  rename(from: string, to: string): void {
    const data: ArrayBuffer | undefined = this.files.get(from);
    if (data === undefined) {
      throw new Error(`fake fs: rename 源不存在 ${from}`);
    }
    this.files.delete(from);
    this.files.set(to, data);
  }

  unlink(path: string): void {
    this.files.delete(path);
  }
}

/** 确定性假摘要：写入字节累加和（mod 256）映射 32 字节「摘要」。 */
class MemoryDigest implements StagingDigest {
  private sum: number = 0;

  async update(data: Uint8Array): Promise<void> {
    for (let i = 0; i < data.length; i++) {
      this.sum = (this.sum + data[i]) & 0xff;
    }
  }

  async digest(): Promise<Uint8Array> {
    const out: Uint8Array = new Uint8Array(32);
    for (let i = 0; i < 32; i++) {
      out[i] = (this.sum + i) & 0xff;
    }
    return out;
  }
}

class MemoryEnv implements StagingEnv {
  fs: MemoryFs = new MemoryFs();

  createDigest(): StagingDigest {
    return new MemoryDigest();
  }
}

function makeCoordinator(state: DepsState, clock: FakeClock): ReceiveCoordinator {
  const deps: ReceiveDeps = {
    gate: (): AccessGate => state.gate,
    stagingRoot: (): string => state.stagingRoot,
    saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => {
      state.saved.push(entries);
      return Promise.resolve();
    },
    onEngineEvent: (payload: string): void => {
      state.events.push(payload);
    }
  };
  const coordinator: ReceiveCoordinator = new ReceiveCoordinator(deps, (): number => clock.nowMs);
  coordinator.setTrustedLookup((fingerprint: string): boolean => state.trusted);
  return coordinator;
}

function makeRequest(): IncomingRequest {
  const sender: DeviceInfo = makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'SenderAlias', 53317);
  const files: FileMetadata[] = [
    makeFileMetadata('f1', 'a.txt', 10, 'text/plain', null, null),
    makeFileMetadata('f2', 'b.txt', 20, 'text/plain', null, null)
  ];
  const request: IncomingRequest = {
    sender: sender,
    remoteAddress: '192.168.1.2',
    files: files,
    submittedPin: 'pin-stub'
  };
  return request;
}

function requireMachine(coordinator: ReceiveCoordinator, sessionId: string): TransferMachine {
  const machine: TransferMachine | null = coordinator.machineOf(sessionId);
  expect(machine !== null).assertEqual(true);
  return machine as TransferMachine;
}

function requireResult(result: AuthorizationResult | null): AuthorizationResult {
  expect(result !== null).assertEqual(true);
  return result as AuthorizationResult;
}

function savedTwo(): SavedFileSummary[] {
  const saved: SavedFileSummary[] = [
    { fileId: 'f1', fileName: 'a.txt', finalPath: '/dl/a.txt', size: 10, sha256Hex: 'aa' },
    { fileId: 'f2', fileName: 'b.txt', finalPath: '/dl/b.txt', size: 20, sha256Hex: 'bb' }
  ];
  return saved;
}

/**
 * 接收协调器单测：门卫四档授权矩阵（拒收事件源）/M5 决策流转发（零自设超时）/
 * staging 目录单源（不分子目录，服务器目录消费契约集成核验）/
 * 会话登记与懒迁移数据链（C1）/终态入史/拒绝与决策超时纯历史（declined 无机器，
 * N1 拒收事件并存）/未知与已终态会话容错（C2）/PIN 零外露（R4）。
 */
export default function receiveCoordinatorTest() {
  describe('ReceiveCoordinatorTest', () => {
    it('authorize_fourGateMatrix', 0, () => {
      const state: DepsState = new DepsState();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      // off：信任与否恒拒
      state.gate = AccessGate.OFF;
      state.trusted = false;
      let result: AuthorizationResult = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      expect(result.acceptedFiles.length).assertEqual(0);
      state.trusted = true;
      result = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      // trusted_only：未信拒
      state.gate = AccessGate.TRUSTED_ONLY;
      state.trusted = false;
      result = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      expect(result.acceptedFiles.length).assertEqual(0);
      // trusted_only：信任放行全 token
      state.trusted = true;
      result = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(result.acceptedFiles.length).assertEqual(2);
      expect(result.acceptedFiles[0].fileId).assertEqual('f1');
      expect(result.acceptedFiles[0].token.length).assertLarger(0);
      expect(result.acceptedFiles[1].fileId).assertEqual('f2');
      expect(result.acceptedFiles[1].token.length).assertLarger(0);
      // token 逐文件独立生成
      expect(result.acceptedFiles[0].token !== result.acceptedFiles[1].token).assertEqual(true);
      // ask：未信进待确认
      state.gate = AccessGate.ASK;
      state.trusted = false;
      result = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.AWAIT_DECISION);
      expect(result.acceptedFiles.length).assertEqual(0);
      // ask：信任放行
      state.trusted = true;
      result = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(result.acceptedFiles.length).assertEqual(2);
      // full_access：恒放行
      state.gate = AccessGate.FULL_ACCESS;
      state.trusted = false;
      result = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(result.acceptedFiles.length).assertEqual(2);
    });

    it('authorizeRejectEmitsEvent', 0, () => {
      const state: DepsState = new DepsState();
      state.gate = AccessGate.TRUSTED_ONLY;
      state.trusted = false;
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      const result: AuthorizationResult = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      // 每请求恰一次拒收事件
      expect(state.events.length).assertEqual(1);
      const payload: string = state.events[0];
      // 文法恰两段冒号分隔（前缀+指纹），零 sessionId 段
      expect(payload).assertEqual(`reject:${request.sender.fingerprint}`);
      const segments: string[] = payload.split(':');
      expect(segments.length).assertEqual(2);
      expect(segments[0]).assertEqual('reject');
      expect(segments[1]).assertEqual(request.sender.fingerprint);
      // 零 PIN 值
      expect(payload.indexOf('pin-stub')).assertEqual(-1);
      // 同设备再次请求→再一事件（请求粒度，UI 侧按指纹去重）
      coordinator.authorize(request);
      expect(state.events.length).assertEqual(2);
    });

    it('pendingDecision_forwardsDecide', 0, async () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, clock);
      const request: IncomingRequest = makeRequest();
      const gate: DecisionGate = new DecisionGate();
      const decide = (req: IncomingRequest): Promise<boolean | null> => {
        return new Promise<boolean | null>((resolve: (v: boolean | null) => void): void => {
          gate.resolve = resolve;
        });
      };
      let settled: boolean = false;
      const promise: Promise<AuthorizationResult | null> = coordinator.pendingDecision('s-1', request, decide);
      promise.then((r: AuthorizationResult | null): void => {
        settled = true;
      });
      // 假时钟推进 60000ms（决策超时钉值）仍挂起——超时单源在服务器，协调器零自设超时
      clock.nowMs = 60000;
      await Promise.resolve();
      await Promise.resolve();
      expect(settled).assertEqual(false);
      // 不构造机器（机器登记唯一经 beginSession）
      expect(coordinator.machineOf('s-1')).assertEqual(null);
      // decide 收尾→转发结果
      const resolver: ((v: boolean | null) => void) | null = gate.resolve;
      expect(resolver !== null).assertEqual(true);
      if (resolver !== null) {
        resolver(true);
      }
      const result: AuthorizationResult = requireResult(await promise);
      expect(result.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(settled).assertEqual(true);
    });

    it('pendingDecision_acceptFullTokens', 0, async () => {
      const state: DepsState = new DepsState();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      const decide = (req: IncomingRequest): Promise<boolean | null> => Promise.resolve(true);
      const result: AuthorizationResult = requireResult(await coordinator.pendingDecision('s-1', request, decide));
      expect(result.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(result.acceptedFiles.length).assertEqual(2);
      expect(result.acceptedFiles[0].fileId).assertEqual('f1');
      expect(result.acceptedFiles[0].token.length).assertLarger(0);
      expect(result.acceptedFiles[1].fileId).assertEqual('f2');
      expect(result.acceptedFiles[1].token.length).assertLarger(0);
      // 决策流不登记机器
      expect(coordinator.machineOf('s-1')).assertEqual(null);
    });

    it('pendingDecision_rejectEmpty', 0, async () => {
      const state: DepsState = new DepsState();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      const decide = (req: IncomingRequest): Promise<boolean | null> => Promise.resolve(false);
      const result: AuthorizationResult = requireResult(await coordinator.pendingDecision('s-1', request, decide));
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      expect(result.acceptedFiles.length).assertEqual(0);
    });

    it('stagingPath_returnsDirectoryNotFilePath', 0, () => {
      const state: DepsState = new DepsState();
      state.stagingRoot = '/sandbox/Download/AirLane';
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      // 目录单源：返回值恰为 stagingRoot()，不含 fileName 段（不分子目录凭证）
      expect(coordinator.stagingPath(request, 'f1')).assertEqual('/sandbox/Download/AirLane');
      expect(coordinator.stagingPath(request, 'f2')).assertEqual('/sandbox/Download/AirLane');
      expect(coordinator.stagingPath(request, 'f1').indexOf('a.txt')).assertEqual(-1);
      expect(coordinator.stagingPath(request, 'f2').indexOf('b.txt')).assertEqual(-1);
      // 未知 fileId 同样返回该目录（fileName 由服务器消费方持有，与查找无关）
      expect(coordinator.stagingPath(request, 'unknown')).assertEqual('/sandbox/Download/AirLane');
    });

    it('stagingPath_directoryFeedsUploadStream_singleLayerFinalPath', 0, async () => {
      const state: DepsState = new DepsState();
      state.stagingRoot = '/sandbox/Download/AirLane';
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      const meta: FileMetadata = request.files[0];
      // 服务器目录消费契约：stagingPath 作 dir + meta.fileName 经 Staging 编排拼接
      const dir: string = coordinator.stagingPath(request, meta.id);
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, dir, meta.fileName, null, 3, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      await stream.feed(new Uint8Array([1, 2, 3]));
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
      const first: UploadStreamResult = results[0];
      expect(first.staging === null).assertFalse();
      if (first.staging !== null) {
        // 单层落盘 root/fileName，无 root/fileName/fileName 双重嵌套
        expect(first.staging.finalPath).assertEqual('/sandbox/Download/AirLane/a.txt');
      }
      expect(env.fs.files.has('/sandbox/Download/AirLane/a.txt')).assertTrue();
      expect(env.fs.files.has('/sandbox/Download/AirLane/a.txt/a.txt')).assertFalse();
      // 同名冲突归 staging 编排重命名（仍单层，不产生每文件子目录）
      const second: InboundUploadStream = new InboundUploadStream(env, dir, meta.fileName, null, 3, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      await second.feed(new Uint8Array([4, 5, 6]));
      expect(results.length).assertEqual(2);
      const renamed: UploadStreamResult = results[1];
      expect(renamed.outcome).assertEqual('completed');
      expect(renamed.staging === null).assertFalse();
      if (renamed.staging !== null) {
        expect(renamed.staging.finalPath).assertEqual('/sandbox/Download/AirLane/a (1).txt');
        expect(renamed.staging.renamed).assertTrue();
      }
    });

    it('sessionLifecycle_instantAcceptRegistersMachine', 0, () => {
      const state: DepsState = new DepsState();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      // 即时放行路径：服务器 onSessionEstablished→beginSession 机器登记（C1）
      coordinator.beginSession('s-1', request);
      const machine: TransferMachine = requireMachine(coordinator, 's-1');
      expect(machine.sessionId()).assertEqual('s-1');
      expect(machine.sessionState()).assertEqual(TransferSessionState.QUEUED);
      expect(machine.fileCount()).assertEqual(2);
      expect(machine.fileName('f1')).assertEqual('a.txt');
      expect(machine.fileName('f2')).assertEqual('b.txt');
    });

    it('onProgress_drivesMachineAfterEstablishment', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, clock);
      const request: IncomingRequest = makeRequest();
      coordinator.beginSession('s-1', request);
      const machine: TransferMachine = requireMachine(coordinator, 's-1');
      expect(machine.sessionState()).assertEqual(TransferSessionState.QUEUED);
      // 懒迁移 QUEUED→PREPARING→TRANSFERRING 顺流两跳 + setFileProgress + 引擎事件
      coordinator.onProgress('s-1', 'f1', 40);
      expect(machine.sessionState()).assertEqual(TransferSessionState.TRANSFERRING);
      expect(machine.fileProgress('f1')).assertEqual(40);
      expect(machine.fileState('f1')).assertEqual(TransferFileState.TRANSFERRING);
      // onEngineEvent 驱动（C1 数据链闭环）：含 progress 事件
      let hasProgress: boolean = false;
      for (const payload of state.events) {
        if (payload.indexOf('progress:f1:') === 0) {
          hasProgress = true;
        }
      }
      expect(hasProgress).assertEqual(true);
      // 已 TRANSFERRING 直用：二次进度不回退状态
      clock.nowMs = 100;
      coordinator.onProgress('s-1', 'f1', 70);
      expect(machine.sessionState()).assertEqual(TransferSessionState.TRANSFERRING);
      expect(machine.fileProgress('f1')).assertEqual(70);
    });

    it('onCompleted_finishesAndRecords', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      clock.nowMs = 5000;
      const coordinator: ReceiveCoordinator = makeCoordinator(state, clock);
      const request: IncomingRequest = makeRequest();
      coordinator.beginSession('s-1', request);
      coordinator.onProgress('s-1', 'f1', 100);
      coordinator.onProgress('s-1', 'f2', 100);
      coordinator.onCompleted('s-1', savedTwo());
      const machine: TransferMachine = requireMachine(coordinator, 's-1');
      expect(machine.sessionState()).assertEqual(TransferSessionState.COMPLETED);
      // 入史：每文件一条 completed
      expect(state.saved.length).assertEqual(1);
      const entries: HistoryEntryRecord[] = state.saved[0];
      expect(entries.length).assertEqual(2);
      expect(entries[0].direction).assertEqual('incoming');
      expect(entries[0].peerFingerprint).assertEqual('fp-sender');
      expect(entries[0].peerAlias).assertEqual('SenderAlias');
      expect(entries[0].fileName).assertEqual('a.txt');
      expect(entries[0].size).assertEqual(10);
      expect(entries[0].terminalState).assertEqual('completed');
      expect(entries[0].finishedAtMs).assertEqual(5000);
      expect(entries[1].fileName).assertEqual('b.txt');
      expect(entries[1].terminalState).assertEqual('completed');
    });

    it('onFailed_recordsReason', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      clock.nowMs = 7000;
      const coordinator: ReceiveCoordinator = makeCoordinator(state, clock);
      const request: IncomingRequest = makeRequest();
      coordinator.beginSession('s-1', request);
      coordinator.onFailed('s-1', 'sha256_mismatch');
      const machine: TransferMachine = requireMachine(coordinator, 's-1');
      expect(machine.sessionState()).assertEqual(TransferSessionState.FAILED);
      expect(state.saved.length).assertEqual(1);
      const entries: HistoryEntryRecord[] = state.saved[0];
      expect(entries.length).assertEqual(2);
      expect(entries[0].terminalState).assertEqual('failed');
      expect(entries[0].reason).assertEqual('sha256_mismatch');
      expect(entries[0].fileName).assertEqual('a.txt');
      expect(entries[0].direction).assertEqual('incoming');
      expect(entries[0].finishedAtMs).assertEqual(7000);
      expect(entries[1].reason).assertEqual('sha256_mismatch');
    });

    it('onCancelled_terminalState', 0, () => {
      const state: DepsState = new DepsState();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      coordinator.beginSession('s-1', request);
      coordinator.onCancelled('s-1');
      const machine: TransferMachine = requireMachine(coordinator, 's-1');
      expect(machine.sessionState()).assertEqual(TransferSessionState.CANCELLED);
      expect(state.saved.length).assertEqual(1);
      const entries: HistoryEntryRecord[] = state.saved[0];
      expect(entries.length).assertEqual(2);
      expect(entries[0].terminalState).assertEqual('cancelled');
      expect(entries[0].fileName).assertEqual('a.txt');
      expect(entries[0].direction).assertEqual('incoming');
    });

    it('unknownOrTerminalSessionCallbacksAreNoOp', 0, () => {
      const state: DepsState = new DepsState();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      // 未知 sessionId：四回调静默 no-op 不抛、零入史
      coordinator.onProgress('unknown', 'f1', 50);
      coordinator.onCompleted('unknown', []);
      coordinator.onFailed('unknown', 'x');
      coordinator.onCancelled('unknown');
      expect(state.saved.length).assertEqual(0);
      expect(coordinator.machineOf('unknown')).assertEqual(null);
      // 已终态会话：迟到回调静默 no-op（C2：M3 摘表/M4 回收后迟到 cancel 不炸）
      coordinator.beginSession('s-1', request);
      coordinator.onFailed('s-1', 'connection_lost');
      const machine: TransferMachine = requireMachine(coordinator, 's-1');
      expect(machine.sessionState()).assertEqual(TransferSessionState.FAILED);
      const savedCount: number = state.saved.length;
      const eventCount: number = state.events.length;
      coordinator.onProgress('s-1', 'f1', 90);
      coordinator.onCompleted('s-1', []);
      coordinator.onFailed('s-1', 'again');
      coordinator.onCancelled('s-1');
      // 零新增入史、零新增事件、终态不变
      expect(state.saved.length).assertEqual(savedCount);
      expect(state.events.length).assertEqual(eventCount);
      expect(machine.sessionState()).assertEqual(TransferSessionState.FAILED);
    });

    it('pinNeverInPayload', 0, () => {
      const state: DepsState = new DepsState();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      // 拒收事件路径
      state.gate = AccessGate.TRUSTED_ONLY;
      state.trusted = false;
      coordinator.authorize(request);
      // 会话登记+进度+完成事件路径
      coordinator.beginSession('s-1', request);
      coordinator.onProgress('s-1', 'f1', 50);
      coordinator.onCompleted('s-1', savedTwo());
      expect(state.events.length).assertLarger(0);
      // 全程事件 payload 不含 PIN 值（R4）
      for (const payload of state.events) {
        expect(payload.indexOf('pin-stub')).assertEqual(-1);
      }
      // 历史 reason 同样不含 PIN 值
      for (const batch of state.saved) {
        for (const record of batch) {
          expect(record.reason.indexOf('pin-stub')).assertEqual(-1);
        }
      }
    });

    it('declined_gateReject_recordsHistory', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      clock.nowMs = 6000;
      state.gate = AccessGate.TRUSTED_ONLY;
      state.trusted = false;
      const coordinator: ReceiveCoordinator = makeCoordinator(state, clock);
      const request: IncomingRequest = makeRequest();
      // 门卫拒：authorize REJECT + N1 拒收事件（事件源独立保持）
      const result: AuthorizationResult = coordinator.authorize(request);
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      expect(state.events.length).assertEqual(1);
      expect(state.events[0]).assertEqual(`reject:${request.sender.fingerprint}`);
      // 服务器 declined 出口通知→纯历史入史：每文件一条 declined
      coordinator.recordDeclined(request, 'declined');
      expect(state.saved.length).assertEqual(1);
      const entries: HistoryEntryRecord[] = state.saved[0];
      expect(entries.length).assertEqual(2);
      expect(entries[0].direction).assertEqual('incoming');
      expect(entries[0].peerFingerprint).assertEqual('fp-sender');
      expect(entries[0].peerAlias).assertEqual('SenderAlias');
      expect(entries[0].fileName).assertEqual('a.txt');
      expect(entries[0].size).assertEqual(10);
      expect(entries[0].finishedAtMs).assertEqual(6000);
      expect(entries[0].terminalState).assertEqual('declined');
      expect(entries[0].reason).assertEqual('declined');
      expect(entries[1].fileName).assertEqual('b.txt');
      expect(entries[1].terminalState).assertEqual('declined');
      expect(entries[1].reason).assertEqual('declined');
      // 入史与 N1 事件并存：recordDeclined 零新增事件（不替代拒收事件）
      expect(state.events.length).assertEqual(1);
    });

    it('decisionTimeout_recordsHistory', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      clock.nowMs = 66000;
      const coordinator: ReceiveCoordinator = makeCoordinator(state, clock);
      const request: IncomingRequest = makeRequest();
      // 决策超时：reason=decision_timeout，终态 declined（B 稿 §3.8）
      coordinator.recordDeclined(request, 'decision_timeout');
      expect(state.saved.length).assertEqual(1);
      const entries: HistoryEntryRecord[] = state.saved[0];
      expect(entries.length).assertEqual(2);
      expect(entries[0].terminalState).assertEqual('declined');
      expect(entries[0].reason).assertEqual('decision_timeout');
      expect(entries[0].finishedAtMs).assertEqual(66000);
      expect(entries[1].reason).assertEqual('decision_timeout');
      expect(entries[1].terminalState).assertEqual('declined');
    });

    it('userReject_recordsHistory', 0, async () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      clock.nowMs = 9000;
      const coordinator: ReceiveCoordinator = makeCoordinator(state, clock);
      const request: IncomingRequest = makeRequest();
      // 用户拒绝：decide false→REJECT（决策流转发），服务器 declined 出口入史
      const decide = (req: IncomingRequest): Promise<boolean | null> => Promise.resolve(false);
      const result: AuthorizationResult = requireResult(await coordinator.pendingDecision('s-1', request, decide));
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      coordinator.recordDeclined(request, 'declined');
      expect(state.saved.length).assertEqual(1);
      const entries: HistoryEntryRecord[] = state.saved[0];
      expect(entries.length).assertEqual(2);
      expect(entries[0].terminalState).assertEqual('declined');
      expect(entries[0].reason).assertEqual('declined');
      expect(entries[0].fileName).assertEqual('a.txt');
      expect(entries[1].fileName).assertEqual('b.txt');
    });

    it('declinedHistory_noPinValue_noActiveMachine', 0, () => {
      const state: DepsState = new DepsState();
      const coordinator: ReceiveCoordinator = makeCoordinator(state, new FakeClock());
      const request: IncomingRequest = makeRequest();
      // 拒绝纯历史：不建机器不登记会话（无活跃传输），零引擎事件
      coordinator.recordDeclined(request, 'declined');
      coordinator.recordDeclined(request, 'decision_timeout');
      expect(coordinator.machineOf('s-1')).assertEqual(null);
      expect(state.events.length).assertEqual(0);
      // PIN 零外露：历史各字段不含 PIN 值（submittedPin 占位串）
      expect(state.saved.length).assertEqual(2);
      for (const batch of state.saved) {
        for (const record of batch) {
          expect(record.reason.indexOf('pin-stub')).assertEqual(-1);
          expect(record.fileName.indexOf('pin-stub')).assertEqual(-1);
          expect(record.peerAlias.indexOf('pin-stub')).assertEqual(-1);
          expect(record.peerFingerprint.indexOf('pin-stub')).assertEqual(-1);
        }
      }
    });

    it('rejectBubbleEligible_firstSeenTrueAndPureQuery', 0, () => {
      const seen: Set<string> = new Set();
      // 首现：气泡呈现资格
      expect(rejectBubbleEligible(seen, 'fp-a')).assertTrue();
      // 纯查询零副作用：判定不改动 seen（登记由调用方呈现后承担）
      expect(seen.size).assertEqual(0);
      expect(rejectBubbleEligible(seen, 'fp-a')).assertTrue();
    });

    it('clipboardSink_failureTolerated_terminalStillRecorded', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      let sinkCalls: number = 0;
      const deps: ReceiveDeps = {
        gate: (): AccessGate => state.gate,
        stagingRoot: (): string => state.stagingRoot,
        saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => {
          state.saved.push(entries);
          return Promise.resolve();
        },
        onEngineEvent: (payload: string): void => {
          state.events.push(payload);
        },
        clipboardSink: (): void => {
          sinkCalls += 1;
          throw new Error('fake sink failed');
        }
      };
      const coordinator: ReceiveCoordinator = new ReceiveCoordinator(deps, (): number => clock.nowMs);
      const request: IncomingRequest = makeRequest();
      coordinator.beginSession('s-1', request);
      // sink 异常吞：终态收尾+入史不受阻断（fire-and-forget 容错）
      coordinator.onCompleted('s-1', savedTwo());
      expect(sinkCalls).assertEqual(1);
      const machine: TransferMachine = requireMachine(coordinator, 's-1');
      expect(machine.sessionState()).assertEqual(TransferSessionState.COMPLETED);
      expect(state.saved.length).assertEqual(1);
      expect(state.saved[0].length).assertEqual(2);
    });

    it('clipboardSink_unknownOrTerminalSessionNoFire', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      let sinkCalls: number = 0;
      const deps: ReceiveDeps = {
        gate: (): AccessGate => state.gate,
        stagingRoot: (): string => state.stagingRoot,
        saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => {
          state.saved.push(entries);
          return Promise.resolve();
        },
        onEngineEvent: (payload: string): void => {
          state.events.push(payload);
        },
        clipboardSink: (): void => {
          sinkCalls += 1;
        }
      };
      const coordinator: ReceiveCoordinator = new ReceiveCoordinator(deps, (): number => clock.nowMs);
      const request: IncomingRequest = makeRequest();
      // 未知会话：onCompleted 静默 no-op，sink 零触发（C2 容错延伸）
      coordinator.onCompleted('unknown', savedTwo());
      expect(sinkCalls).assertEqual(0);
      // 已终态会话：迟到 onCompleted no-op，sink 不二次触发
      coordinator.beginSession('s-1', request);
      coordinator.onCompleted('s-1', savedTwo());
      expect(sinkCalls).assertEqual(1);
      coordinator.onCompleted('s-1', savedTwo());
      expect(sinkCalls).assertEqual(1);
    });

    it('gallerySink_snapshotAtBeginSessionImmuneToMidSwitch', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      let current: GallerySessionSnapshot = { autoSave: true, keepDownloadCopy: true };
      const capture: GallerySinkCapture = new GallerySinkCapture();
      const deps: ReceiveDeps = {
        gate: (): AccessGate => state.gate,
        stagingRoot: (): string => state.stagingRoot,
        saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => {
          state.saved.push(entries);
          return Promise.resolve();
        },
        onEngineEvent: (payload: string): void => {
          state.events.push(payload);
        },
        gallerySettings: (): GallerySessionSnapshot => current,
        gallerySink: (request: IncomingRequest, saved: SavedFileSummary[], sessionId: string,
          snapshot: GallerySessionSnapshot | null): void => {
          capture.snapshot = snapshot;
          capture.sessionId = sessionId;
        }
      };
      const coordinator: ReceiveCoordinator = new ReceiveCoordinator(deps, (): number => clock.nowMs);
      const request: IncomingRequest = makeRequest();
      coordinator.beginSession('s-1', request);
      // 中途切换两开关→在途会话不受影响（快照登记时值）
      current = { autoSave: false, keepDownloadCopy: false };
      coordinator.onCompleted('s-1', savedTwo());
      expect(capture.snapshot !== null).assertTrue();
      expect((capture.snapshot as GallerySessionSnapshot).autoSave).assertTrue();
      expect((capture.snapshot as GallerySessionSnapshot).keepDownloadCopy).assertTrue();
      expect(capture.sessionId).assertEqual('s-1');
      // 此后新登记会话取切换后现势
      coordinator.beginSession('s-2', request);
      coordinator.onCompleted('s-2', savedTwo());
      expect((capture.snapshot as GallerySessionSnapshot).autoSave).assertFalse();
    });

    it('gallerySink_failureToleratedTerminalRecorded', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      let galleryCalls: number = 0;
      const deps: ReceiveDeps = {
        gate: (): AccessGate => state.gate,
        stagingRoot: (): string => state.stagingRoot,
        saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => {
          state.saved.push(entries);
          return Promise.resolve();
        },
        onEngineEvent: (payload: string): void => {
          state.events.push(payload);
        },
        gallerySink: (): void => {
          galleryCalls += 1;
          throw new Error('fake gallery sink failed');
        }
      };
      const coordinator: ReceiveCoordinator = new ReceiveCoordinator(deps, (): number => clock.nowMs);
      const request: IncomingRequest = makeRequest();
      coordinator.beginSession('s-1', request);
      coordinator.onCompleted('s-1', savedTwo());
      expect(galleryCalls).assertEqual(1);
      const machine: TransferMachine = requireMachine(coordinator, 's-1');
      expect(machine.sessionState()).assertEqual(TransferSessionState.COMPLETED);
      expect(state.saved.length).assertEqual(1);
    });

    it('gallerySink_nullSnapshotWhenNoSettingsGetter', 0, () => {
      const state: DepsState = new DepsState();
      const clock: FakeClock = new FakeClock();
      let received: GallerySessionSnapshot | null = { autoSave: true, keepDownloadCopy: true };
      let fired: boolean = false;
      const deps: ReceiveDeps = {
        gate: (): AccessGate => state.gate,
        stagingRoot: (): string => state.stagingRoot,
        saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => {
          state.saved.push(entries);
          return Promise.resolve();
        },
        onEngineEvent: (payload: string): void => {
          state.events.push(payload);
        },
        gallerySink: (request: IncomingRequest, saved: SavedFileSummary[], sessionId: string,
          snapshot: GallerySessionSnapshot | null): void => {
          fired = true;
          received = snapshot;
        }
      };
      const coordinator: ReceiveCoordinator = new ReceiveCoordinator(deps, (): number => clock.nowMs);
      const request: IncomingRequest = makeRequest();
      coordinator.beginSession('s-1', request);
      coordinator.onCompleted('s-1', savedTwo());
      expect(fired).assertTrue();
      expect(received).assertNull();
    });

    it('rejectBubbleEligible_repeatFalsePerDevice', 0, () => {
      const seen: Set<string> = new Set();
      seen.add('fp-a');
      // 同指纹第二次起 false（降级 Toast）——每设备首现一次判定
      expect(rejectBubbleEligible(seen, 'fp-a')).assertFalse();
      expect(rejectBubbleEligible(seen, 'fp-a')).assertFalse();
      // 不同设备独立：另一指纹首现仍 true
      expect(rejectBubbleEligible(seen, 'fp-b')).assertTrue();
      seen.add('fp-b');
      expect(rejectBubbleEligible(seen, 'fp-b')).assertFalse();
      expect(rejectBubbleEligible(seen, 'fp-a')).assertFalse();
    });
  });
}
