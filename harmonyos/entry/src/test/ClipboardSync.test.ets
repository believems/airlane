import { describe, it, expect } from '@ohos/hypium';
import { ClipboardFace, ClipboardTextImport, ClipboardImageImport, ClipboardWritebackPlan,
  clipboardWritebackPlan, ClipboardSyncCoordinator, ClipboardWritebackOutcome } from '../main/ets/runtime/ClipboardSync';
import { ClipboardDedupGate } from '../main/ets/runtime/ClipboardGate';
import { ReceiveCoordinator, ReceiveDeps } from '../main/ets/runtime/ReceiveCoordinator';
import { EngineRuntime, EngineParts, EngineHooks } from '../main/ets/runtime/EngineRuntime';
import { IncomingRequest, SavedFileSummary } from '../main/ets/policy/IncomingTransferHandler';
import { DeviceInfo, makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';
import { FileMetadata, makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';
import { SettingsSnapshot } from '../main/ets/runtime/Snapshot';
import { AccessGate } from '../main/ets/core/security/AccessPolicy';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { EventHub } from '../main/ets/core/session/EventHub';
import { PeerRegistry } from '../main/ets/core/discovery/PeerRegistry';
import { OutboundExecutor, OutboundSpec, OutboundResult, CancelOutcome } from '../main/ets/core/transfer/OutboundQueue';
import { HistoryStore } from '../main/ets/store/HistoryStore';
import { PeerStore } from '../main/ets/store/PeerStore';
import { SettingsStore } from '../main/ets/store/SettingsStore';
import { AssetPinStore } from '../main/ets/store/AssetPinStore';
import { SessionPinSlot, PinPromptOutcome } from '../main/ets/runtime/OutboundCoordinator';
import { TransferMachine, TransferSessionState } from '../main/ets/core/session/TransferMachine';

class FakeClock {
  nowMs: number = 1000;
}

/** fake 剪贴板设备面：写回可观测+可注入失败；写回期间抑制窗状态记录（门包写凭证）。 */
class FakeClipboardPort implements ClipboardFace {
  writtenTexts: string[] = [];
  writtenImagePaths: string[] = [];
  failWrites: boolean = false;
  suppressionDuringWrite: boolean[] = [];
  textImport: ClipboardTextImport = { ok: true, text: 'import-text', byteLength: 11, rejectReason: '' };
  imageImport: ClipboardImageImport = { ok: true, path: '/cache/clipboard.png', size: 8, width: 2, height: 1, rejectReason: '' };
  readTextCalls: number = 0;
  importImageDirs: string[] = [];
  private gate: ClipboardDedupGate | null = null;
  private clock: FakeClock | null = null;

  observeGate(gate: ClipboardDedupGate, clock: FakeClock): void {
    this.gate = gate;
    this.clock = clock;
  }

  async readTextByUser(): Promise<ClipboardTextImport> {
    this.readTextCalls += 1;
    return this.textImport;
  }

  async importImageToPngFile(dir: string): Promise<ClipboardImageImport> {
    this.importImageDirs.push(dir);
    return this.imageImport;
  }

  async writeText(text: string): Promise<void> {
    this.recordSuppression();
    if (this.failWrites) {
      throw new Error('fake clipboard write failed');
    }
    this.writtenTexts.push(text);
  }

  async writeImageFile(path: string): Promise<void> {
    this.recordSuppression();
    if (this.failWrites) {
      throw new Error('fake clipboard write failed');
    }
    this.writtenImagePaths.push(path);
  }

  private recordSuppression(): void {
    const gate: ClipboardDedupGate | null = this.gate;
    const clock: FakeClock | null = this.clock;
    if (gate !== null && clock !== null) {
      this.suppressionDuringWrite.push(gate.suppressionActive(clock.nowMs));
    }
  }
}

/** 未用出站 executor 桩（引擎件面构造完整性用，start 恒不被调）。 */
class UnusedExecutor implements OutboundExecutor {
  async start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    const result: OutboundResult = { sessionId: sessionId, success: false, failureCode: 'unused' };
    return result;
  }

  async cancelInFlight(sessionId: string): Promise<void> {
  }
}

class MemorySessionPin implements SessionPinSlot {
  private held: Map<string, string> = new Map();

  hold(fingerprint: string, pin: string): void {
    this.held.set(fingerprint, pin);
  }

  resolve(fingerprint: string): string | null {
    const value: string | undefined = this.held.get(fingerprint);
    return value === undefined ? null : value;
  }

  release(fingerprint: string): void {
    this.held.delete(fingerprint);
  }
}

function settingsWithTarget(target: string, textSync: boolean, imageSync: boolean): SettingsSnapshot {
  const settings: SettingsSnapshot = {
    gate: AccessGate.ASK,
    notifyRequest: true,
    notifyComplete: true,
    notifyFail: true,
    alias: 'HostAlias',
    language: 'zh_CN',
    clipboardTextSync: textSync,
    clipboardImageSync: imageSync,
    clipboardTarget: target
  };
  return settings;
}

function textRequest(fingerprint: string, fileName: string): IncomingRequest {
  const sender: DeviceInfo = makeOwnDeviceInfo(fingerprint, 'SenderModel', false, 'SenderAlias', 53317);
  const files: FileMetadata[] = [makeFileMetadata('f1', fileName, 12, 'text/plain', null, null)];
  const request: IncomingRequest = {
    sender: sender, remoteAddress: '192.168.1.2', files: files, submittedPin: null
  };
  return request;
}

function imageRequest(fingerprint: string): IncomingRequest {
  const sender: DeviceInfo = makeOwnDeviceInfo(fingerprint, 'SenderModel', false, 'SenderAlias', 53317);
  const files: FileMetadata[] = [makeFileMetadata('f1', 'clipboard.png', 8, 'image/png', null, null)];
  const request: IncomingRequest = {
    sender: sender, remoteAddress: '192.168.1.2', files: files, submittedPin: null
  };
  return request;
}

function savedText(): SavedFileSummary[] {
  const saved: SavedFileSummary[] = [
    { fileId: 'f1', fileName: 'clipboard.txt', finalPath: '/dl/clipboard.txt', size: 12, sha256Hex: 'ab' }
  ];
  return saved;
}

function savedImage(): SavedFileSummary[] {
  const saved: SavedFileSummary[] = [
    { fileId: 'f1', fileName: 'clipboard.png', finalPath: '/dl/clipboard.png', size: 8, sha256Hex: 'cd' }
  ];
  return saved;
}

/** 引擎件面最小装配（粘贴导入动作直测用，不 start——动作面只读 clipboard 件）。 */
function engineWithClipboard(clipboard: ClipboardFace | null, withField: boolean): EngineRuntime {
  const clock: FakeClock = new FakeClock();
  const parts: EngineParts = {
    identity: { certPem: '', keyPem: '', fingerprintHex: 'fp-own' },
    announcerStart: (): Promise<void> => Promise.resolve(),
    serverStart: (): Promise<void> => Promise.resolve(),
    executor: new UnusedExecutor(),
    registry: new PeerRegistry((): number => clock.nowMs, 'fp-own'),
    hub: new EventHub((): number => clock.nowMs),
    history: new HistoryStore(null),
    notes: new PeerStore(null),
    settings: new SettingsStore(null),
    pinStore: new AssetPinStore(null),
    sessionPin: new MemorySessionPin()
  };
  if (withField) {
    parts.clipboard = clipboard;
  }
  const hooks: EngineHooks = {
    incomingDecide: (): Promise<boolean | null> => Promise.resolve(true),
    pinPrompt: (): Promise<PinPromptOutcome | null> => Promise.resolve(null)
  };
  return new EngineRuntime(parts, hooks, (): number => clock.nowMs);
}

/**
 * 剪贴板收向写回编排单测（F1 咬人面钉死）：四门槛矩阵（整会话单文件+判定集+
 * 配对目标+类型开关）逐项破坏→null；文本读内容→查重→门包写→事件零内容零键值；
 * 同键 3 秒内回环跳过（异键放行）；图片以 sha256Hex 为键免读内容；port null/
 * 异常容错不炸接收链；sink 挂入史之后（R5 时序锚延伸）；粘贴导入动作透传+
 * 件 null→clipboard_unavailable。
 */
export default function clipboardSyncTest() {
  describe('ClipboardSyncTest', () => {
    it('writebackPlan_gateMatrix', 0, () => {
      const settings: SettingsSnapshot = settingsWithTarget('fp-sender', true, true);
      // 全过→text plan（path=落盘终路径；内容键/预览读侧填）
      const plan: ClipboardWritebackPlan | null =
        clipboardWritebackPlan(textRequest('fp-sender', 'clipboard.txt'), savedText(), settings);
      expect(plan !== null).assertTrue();
      expect((plan as ClipboardWritebackPlan).kind).assertEqual('text');
      expect((plan as ClipboardWritebackPlan).path).assertEqual('/dl/clipboard.txt');
      // 图片判定命中→image plan（contentKey=saved sha256Hex，previewText 空）
      const imagePlan: ClipboardWritebackPlan | null =
        clipboardWritebackPlan(imageRequest('fp-sender'), savedImage(), settings);
      expect(imagePlan !== null).assertTrue();
      expect((imagePlan as ClipboardWritebackPlan).kind).assertEqual('image');
      expect((imagePlan as ClipboardWritebackPlan).contentKey).assertEqual('cd');
      expect((imagePlan as ClipboardWritebackPlan).previewText).assertEqual('');
      // 门槛①破坏：双文件会话→null
      const twoFiles: IncomingRequest = textRequest('fp-sender', 'clipboard.txt');
      twoFiles.files.push(makeFileMetadata('f2', 'clipboard.txt', 12, 'text/plain', null, null));
      const twoSaved: SavedFileSummary[] = savedText();
      twoSaved.push({ fileId: 'f2', fileName: 'clipboard.txt', finalPath: '/dl/clipboard (1).txt', size: 12, sha256Hex: 'ef' });
      expect(clipboardWritebackPlan(twoFiles, twoSaved, settings)).assertNull();
      // 门槛④破坏：clipboard.png+imageSync 关→null
      expect(clipboardWritebackPlan(imageRequest('fp-sender'), savedImage(),
        settingsWithTarget('fp-sender', true, false))).assertNull();
      // 门槛④破坏：clipboard.txt+textSync 关→null
      expect(clipboardWritebackPlan(textRequest('fp-sender', 'clipboard.txt'), savedText(),
        settingsWithTarget('fp-sender', false, true))).assertNull();
      // 门槛③破坏：目标不匹配（异指纹）→null
      expect(clipboardWritebackPlan(textRequest('fp-sender', 'clipboard.txt'), savedText(),
        settingsWithTarget('fp-other', true, true))).assertNull();
      // 门槛③破坏：目标空=未选择→null
      expect(clipboardWritebackPlan(textRequest('fp-sender', 'clipboard.txt'), savedText(),
        settingsWithTarget('', true, true))).assertNull();
      // 门槛②破坏：文件名非判定集→null
      expect(clipboardWritebackPlan(textRequest('fp-sender', 'notes.txt'), savedText(), settings)).assertNull();
    });

    it('handleIncoming_textRoundTrip', 0, async () => {
      const clock: FakeClock = new FakeClock();
      const gate: ClipboardDedupGate = new ClipboardDedupGate((): number => clock.nowMs);
      const port: FakeClipboardPort = new FakeClipboardPort();
      port.observeGate(gate, clock);
      const readPaths: string[] = [];
      const coordinator: ClipboardSyncCoordinator = new ClipboardSyncCoordinator(port, gate,
        (path: string): Promise<string> => {
          readPaths.push(path);
          return Promise.resolve('hello clipboard');
        });
      const events: string[] = [];
      const outcome: ClipboardWritebackOutcome = await coordinator.handleIncoming(
        textRequest('fp-sender', 'clipboard.txt'), savedText(), settingsWithTarget('fp-sender', true, true),
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertTrue();
      expect(outcome.kind).assertEqual('text');
      // 读侧取落盘终路径内容→writeText 收内容
      expect(readPaths.length).assertEqual(1);
      expect(readPaths[0]).assertEqual('/dl/clipboard.txt');
      expect(port.writtenTexts.length).assertEqual(1);
      expect(port.writtenTexts[0]).assertEqual('hello clipboard');
      // gate.recordWrite 被调（内容键入去重窗+抑制窗），写回期间抑制已生效（门包写）
      expect(gate.duplicateOfRecentWrite('hello clipboard', clock.nowMs)).assertTrue();
      expect(port.suppressionDuringWrite.length).assertEqual(1);
      expect(port.suppressionDuringWrite[0]).assertTrue();
      // 事件恰一枚且零内容零键值（仅类型）
      expect(events.length).assertEqual(1);
      expect(events[0]).assertEqual('clipboard:written:text');
    });

    it('handleIncoming_duplicateSkipped', 0, async () => {
      const clock: FakeClock = new FakeClock();
      const gate: ClipboardDedupGate = new ClipboardDedupGate((): number => clock.nowMs);
      const port: FakeClipboardPort = new FakeClipboardPort();
      const coordinator: ClipboardSyncCoordinator = new ClipboardSyncCoordinator(port, gate,
        (): Promise<string> => Promise.resolve('hello clipboard'));
      const events: string[] = [];
      const settings: SettingsSnapshot = settingsWithTarget('fp-sender', true, true);
      // 预置同内容键 3 秒内→回环跳过（writeText 未调+written=false+零事件）
      gate.recordWrite('hello clipboard', clock.nowMs);
      let outcome: ClipboardWritebackOutcome = await coordinator.handleIncoming(
        textRequest('fp-sender', 'clipboard.txt'), savedText(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertFalse();
      expect(port.writtenTexts.length).assertEqual(0);
      expect(events.length).assertEqual(0);
      // 图片同键（sha256Hex）3 秒内→跳过
      gate.recordWrite('cd', clock.nowMs);
      outcome = await coordinator.handleIncoming(imageRequest('fp-sender'), savedImage(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertFalse();
      expect(port.writtenImagePaths.length).assertEqual(0);
      // 异内容键即放行（去重仅针对同内容回环）
      clock.nowMs += 100;
      outcome = await coordinator.handleIncoming(textRequest('fp-sender', 'clipboard.txt'), savedText(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertFalse();
      const otherCoordinator: ClipboardSyncCoordinator = new ClipboardSyncCoordinator(port, gate,
        (): Promise<string> => Promise.resolve('different content'));
      outcome = await otherCoordinator.handleIncoming(textRequest('fp-sender', 'clipboard.txt'), savedText(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertTrue();
      expect(port.writtenTexts.length).assertEqual(1);
      // 3 秒窗过期后同键放行
      clock.nowMs += 3000;
      outcome = await coordinator.handleIncoming(textRequest('fp-sender', 'clipboard.txt'), savedText(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertTrue();
    });

    it('handleIncoming_imageUsesShaKey', 0, async () => {
      const clock: FakeClock = new FakeClock();
      const gate: ClipboardDedupGate = new ClipboardDedupGate((): number => clock.nowMs);
      const port: FakeClipboardPort = new FakeClipboardPort();
      port.observeGate(gate, clock);
      let readCalls: number = 0;
      const coordinator: ClipboardSyncCoordinator = new ClipboardSyncCoordinator(port, gate,
        (): Promise<string> => {
          readCalls += 1;
          return Promise.resolve('should not be read');
        });
      const events: string[] = [];
      const outcome: ClipboardWritebackOutcome = await coordinator.handleIncoming(
        imageRequest('fp-sender'), savedImage(), settingsWithTarget('fp-sender', true, true),
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertTrue();
      expect(outcome.kind).assertEqual('image');
      // 图片免读文件内容：writeImageFile 收落盘终路径，readTextFile 零调用
      expect(readCalls).assertEqual(0);
      expect(port.writtenImagePaths.length).assertEqual(1);
      expect(port.writtenImagePaths[0]).assertEqual('/dl/clipboard.png');
      // 内容键=saved sha256Hex 入去重窗；写回期间抑制已生效
      expect(gate.duplicateOfRecentWrite('cd', clock.nowMs)).assertTrue();
      expect(port.suppressionDuringWrite[0]).assertTrue();
      // 事件零内容零键值
      expect(events.length).assertEqual(1);
      expect(events[0]).assertEqual('clipboard:written:image');
    });

    it('handleIncoming_portFailureTolerated', 0, async () => {
      const clock: FakeClock = new FakeClock();
      const gate: ClipboardDedupGate = new ClipboardDedupGate((): number => clock.nowMs);
      const failing: FakeClipboardPort = new FakeClipboardPort();
      failing.failWrites = true;
      const settings: SettingsSnapshot = settingsWithTarget('fp-sender', true, true);
      const events: string[] = [];
      const textCoordinator: ClipboardSyncCoordinator = new ClipboardSyncCoordinator(failing, gate,
        (): Promise<string> => Promise.resolve('content'));
      // 写回异常→written=false 不外溢（接收链不炸）
      let outcome: ClipboardWritebackOutcome = await textCoordinator.handleIncoming(
        textRequest('fp-sender', 'clipboard.txt'), savedText(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertFalse();
      const imageCoordinator: ClipboardSyncCoordinator = new ClipboardSyncCoordinator(failing, gate,
        (): Promise<string> => Promise.resolve(''));
      outcome = await imageCoordinator.handleIncoming(imageRequest('fp-sender'), savedImage(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertFalse();
      expect(events.length).assertEqual(0);
      // port null→written=false 容错
      const nullCoordinator: ClipboardSyncCoordinator = new ClipboardSyncCoordinator(null, gate,
        (): Promise<string> => Promise.resolve('content'));
      outcome = await nullCoordinator.handleIncoming(textRequest('fp-sender', 'clipboard.txt'), savedText(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertFalse();
      // 读文件异常同容错
      const readFailCoordinator: ClipboardSyncCoordinator = new ClipboardSyncCoordinator(
        new FakeClipboardPort(), gate, (): Promise<string> => Promise.reject(new Error('read failed')));
      outcome = await readFailCoordinator.handleIncoming(textRequest('fp-sender', 'clipboard.txt'), savedText(), settings,
        (payload: string): void => { events.push(payload); });
      expect(outcome.written).assertFalse();
    });

    it('sinkFiresAfterHistory', 0, () => {
      // R5 时序锚延伸：入史先行，sink 挂入史之后（fake saveHistory 先于 sink 调用序）
      const order: string[] = [];
      const sinkRequests: IncomingRequest[] = [];
      const sinkSaved: SavedFileSummary[][] = [];
      const deps: ReceiveDeps = {
        gate: (): AccessGate => AccessGate.FULL_ACCESS,
        stagingRoot: (): string => '/dl',
        saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => {
          order.push('history');
          return Promise.resolve();
        },
        onEngineEvent: (): void => {
        },
        clipboardSink: (request: IncomingRequest, saved: SavedFileSummary[]): void => {
          order.push('sink');
          sinkRequests.push(request);
          sinkSaved.push(saved);
        }
      };
      const clock: FakeClock = new FakeClock();
      const coordinator: ReceiveCoordinator = new ReceiveCoordinator(deps, (): number => clock.nowMs);
      const request: IncomingRequest = textRequest('fp-sender', 'clipboard.txt');
      coordinator.beginSession('s-1', request);
      coordinator.onCompleted('s-1', savedText());
      expect(order.length).assertEqual(2);
      expect(order[0]).assertEqual('history');
      expect(order[1]).assertEqual('sink');
      // sink 收 request 原文与 saved 全量
      expect(sinkRequests.length).assertEqual(1);
      expect(sinkRequests[0]).assertEqual(request);
      expect(sinkSaved[0].length).assertEqual(1);
      expect(sinkSaved[0][0].finalPath).assertEqual('/dl/clipboard.txt');
      // 终态机器收尾不受 sink 影响
      const machine: TransferMachine | null = coordinator.machineOf('s-1');
      expect(machine !== null).assertTrue();
      expect((machine as TransferMachine).sessionState()).assertEqual(TransferSessionState.COMPLETED);
    });

    it('importActions_delegateToFace', 0, async () => {
      const port: FakeClipboardPort = new FakeClipboardPort();
      const runtime: EngineRuntime = engineWithClipboard(port, true);
      // 两导入透传（用户可见粘贴导入交互面，设备读实现归 netstack 件）
      const text: ClipboardTextImport = await runtime.importClipboardText();
      expect(text.ok).assertTrue();
      expect(text.text).assertEqual('import-text');
      expect(text.byteLength).assertEqual(11);
      expect(port.readTextCalls).assertEqual(1);
      const image: ClipboardImageImport = await runtime.importClipboardImage('/cache');
      expect(image.ok).assertTrue();
      expect(image.path).assertEqual('/cache/clipboard.png');
      expect(port.importImageDirs.length).assertEqual(1);
      expect(port.importImageDirs[0]).assertEqual('/cache');
      // 件 null→clipboard_unavailable
      const nullRuntime: EngineRuntime = engineWithClipboard(null, true);
      const nullText: ClipboardTextImport = await nullRuntime.importClipboardText();
      expect(nullText.ok).assertFalse();
      expect(nullText.rejectReason).assertEqual('clipboard_unavailable');
      const nullImage: ClipboardImageImport = await nullRuntime.importClipboardImage('/cache');
      expect(nullImage.ok).assertFalse();
      expect(nullImage.rejectReason).assertEqual('clipboard_unavailable');
      // 件字段缺省（存量 fake 构造形态）→同 unavailable（Constraint 16 兜底）
      const legacyRuntime: EngineRuntime = engineWithClipboard(null, false);
      const legacyText: ClipboardTextImport = await legacyRuntime.importClipboardText();
      expect(legacyText.ok).assertFalse();
      expect(legacyText.rejectReason).assertEqual('clipboard_unavailable');
    });
  });
}
