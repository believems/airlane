/**
 * PoC 自检台（组播发现 + TLS 双向握手 + 传输引擎 + Web 分享 +
 * 实况窗/长时任务/通知/服务卡片 + 剪贴板/截图验证面）。
 * 属开发验证面：文案不走产品 i18n 键表。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { PocLog } from '../poc/PocLog';
import { pocEncodeUtf8 } from '../poc/PocText';
import { PocDeviceInfo, POC_TRANSFER_PORT, makeOwnDeviceInfo, pocDeviceModel } from '../poc/discovery/PocDeviceInfo';
import { PocPeerRecord, PocPeerRegistry } from '../poc/discovery/PocPeerRegistry';
import { PocMulticast } from '../poc/discovery/PocMulticast';
import { PocIdentity } from '../poc/identity/PocIdentity';
import { PocExchangeResult, pocFetchInfoViaTls, pocRegisterViaTls } from '../poc/tls/PocTlsClient';
import { PocHttpCompareResult, pocRegisterViaHttpModule } from '../poc/tls/PocHttpCompare';
import { PocTlsServer } from '../poc/tls/PocTlsServer';
import { PocPlainHttpServer, POC_WEB_SHARE_PORT } from '../poc/webshare/PocPlainHttpServer';
import { PocTransferMachine, PocTransferSessionState, PocTransferEventKind } from '../poc/transfer/PocTransferMachine';
import { PocStaging, PocStagingResult } from '../poc/transfer/PocStaging';
import { PocLiveView } from '../poc/liveview/PocLiveView';
import { PocBackgroundTask } from '../poc/bgtask/PocBackgroundTask';
import { PocNotify } from '../poc/notify/PocNotify';
import PocFormAbility from '../poc/form/PocFormAbility';
import { PocClipboard, PocClipboardTextResult, PocClipboardImageResult } from '../poc/clipboard/PocClipboard';
import { isClipboardTextPayload, isClipboardImagePayload } from '../poc/clipboard/PocClipboardRules';
import { PocScreenshotWatcher, PocScreenshotHit } from '../poc/screenshot/PocScreenshotWatcher';
import { pocQrGenerate, pocQrRenderPixelMap, PocQrMatrix, PocQrRenderResult } from '../poc/qr/PocQr';
import { PocShareSender } from '../poc/share/PocShareSender';
import PocShareReceiver from '../poc/share/PocShareReceiver';

const POC_PAGE_LOG_LIMIT = 150;

@Entry
@Component
struct PocDiscovery {
  @State logLines: string[] = [];
  @State peers: PocPeerRecord[] = [];
  @State running: boolean = false;
  @State announceCount: number = 0;
  @State serverRunning: boolean = false;
  @State identityFp: string = '';
  @State host: string = '';
  @State portText: string = '53317';
  @State useSelfCa: boolean = true;
  @State busy: boolean = false;
  @State webShareRunning: boolean = false;
  @State liveViewRunning: boolean = false;
  @State bgTaskRunning: boolean = false;
  @State liveProgress: number = 0;
  @State clipboardWatching: boolean = false;
  @State screenshotRunning: boolean = false;
  @State screenshotExcludeCount: number = 0;
  @State lastScreenshotHit: string = '';
  @State qrIp: string = '192.168.1.100';
  @State qrUrl: string = '';
  @State qrInfo: string = '';
  @State qrPixelMap: image.PixelMap | null = null;
  @State sharePendingCount: number = 0;

  private identity: PocIdentity = new PocIdentity();
  private registry: PocPeerRegistry = new PocPeerRegistry();
  private multicast: PocMulticast = new PocMulticast();
  private tlsServer: PocTlsServer = new PocTlsServer();
  private webShareServer: PocPlainHttpServer = new PocPlainHttpServer();
  private bgTask: PocBackgroundTask = new PocBackgroundTask();
  private liveView: PocLiveView | null = null;
  private notify: PocNotify | null = null;
  private clipboard: PocClipboard = new PocClipboard();
  private screenshotWatcher: PocScreenshotWatcher | null = null;
  private shareSender: PocShareSender | null = null;

  aboutToAppear(): void {
    PocLog.setListener((line: string) => {
      this.logLines.push(line);
      if (this.logLines.length > POC_PAGE_LOG_LIMIT) {
        this.logLines.splice(0, this.logLines.length - POC_PAGE_LOG_LIMIT);
      }
      this.announceCount = this.multicast.getAnnounceCount();
    });
    this.logLines = PocLog.snapshot();
    this.registry.setListener(() => {
      this.peers = this.registry.snapshot();
    });
    this.peers = this.registry.snapshot();
    this.init();
  }

  aboutToDisappear(): void {
    PocLog.setListener(null);
    this.registry.setListener(null);
    this.clipboard.stopWatching();
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher !== null && watcher.isRunning()) {
      watcher.stop();
    }
    const qrPixelMap: image.PixelMap | null = this.qrPixelMap;
    if (qrPixelMap !== null) {
      qrPixelMap.release().catch((err: Error) => {
        PocLog.append('page', `QR PixelMap 释放失败: ${(err as Error).message}`);
      });
    }
  }

  private async init(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.liveView = new PocLiveView(context);
    this.notify = new PocNotify(context);
    this.shareSender = new PocShareSender(context);
    this.sharePendingCount = PocShareReceiver.pendingCount();
    this.screenshotWatcher = new PocScreenshotWatcher(context);
    this.screenshotWatcher.setHitListener((hit: PocScreenshotHit): void => {
      this.lastScreenshotHit = `${hit.displayName} (${hit.size}B)`;
    });
    this.clipboard.startWatching();
    this.clipboardWatching = this.clipboard.isWatching();
    try {
      await this.identity.load(context);
      this.identityFp = this.identity.fingerprintHex;
    } catch (err) {
      PocLog.append('page', `身份加载失败: ${(err as Error).message}`);
    }
  }

  /**
   * 实况窗/后台/通知/卡片区块通用执行器：busy 闸 + 异常统一入控制台（各模块内部自打点）。
   */
  private async runPocAction(label: string, action: () => Promise<void>): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await action();
    } catch (err) {
      PocLog.append('page', `${label}失败: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async startLiveViewAndBgTask(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const liveView: PocLiveView | null = this.liveView;
    if (liveView === null) {
      PocLog.append('page', '实况窗模块未初始化');
      return;
    }
    await this.bgTask.start(context);
    this.bgTaskRunning = this.bgTask.isRunning();
    this.liveProgress = 0;
    await liveView.start('AirLane 文件传输', 'demo.txt → ARM Mac', 0);
    this.liveViewRunning = liveView.isRunning();
  }

  private async updateLiveViewProgress(): Promise<void> {
    const liveView: PocLiveView | null = this.liveView;
    if (liveView === null || !liveView.isRunning()) {
      PocLog.append('page', '实况窗未启动，进度更新被拒');
      return;
    }
    this.liveProgress = Math.min(this.liveProgress + 20, 100);
    await liveView.update(this.liveProgress);
  }

  private async stopLiveViewAndBgTask(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const liveView: PocLiveView | null = this.liveView;
    if (liveView !== null && liveView.isRunning()) {
      await liveView.stop();
    }
    this.liveViewRunning = false;
    await this.bgTask.stop(context);
    this.bgTaskRunning = false;
    this.liveProgress = 0;
  }

  private async requestNotifyEnable(): Promise<void> {
    const notify: PocNotify | null = this.notify;
    if (notify === null) {
      PocLog.append('page', '通知模块未初始化');
      return;
    }
    await notify.requestEnable();
  }

  private async publishOngoingNotify(): Promise<void> {
    const notify: PocNotify | null = this.notify;
    if (notify === null) {
      PocLog.append('page', '通知模块未初始化');
      return;
    }
    await notify.publishOngoing('AirLane 传输进行中', 'demo.txt → ARM Mac · 60%');
  }

  private async publishDoneNotify(): Promise<void> {
    const notify: PocNotify | null = this.notify;
    if (notify === null) {
      PocLog.append('page', '通知模块未初始化');
      return;
    }
    await notify.publishDone('AirLane 传输完成', 'demo.txt → ARM Mac · sha256 校验通过');
  }

  private async cancelOngoingNotify(): Promise<void> {
    const notify: PocNotify | null = this.notify;
    if (notify === null) {
      PocLog.append('page', '通知模块未初始化');
      return;
    }
    await notify.cancelOngoing();
  }

  private async pushFormDemoData(): Promise<void> {
    const pushed: number = await PocFormAbility.pushDemoDataToAll();
    PocLog.append('page', `服务卡片推送完成 ${pushed} 张`);
  }

  /**
   * 粘贴导入文本：用户触发读取 → 会话负载判定示范（clipboard.txt 命名约定）。
   */
  private async pasteImportText(): Promise<void> {
    const result: PocClipboardTextResult = await this.clipboard.readTextByUser();
    if (!result.ok) {
      PocLog.append('clipboard', `粘贴导入文本被拒: ${result.rejectReason}`);
      return;
    }
    const verdict: boolean = isClipboardTextPayload('clipboard.txt', 'text/plain', result.byteLength);
    PocLog.append('clipboard',
      `负载判定 isClipboardTextPayload(clipboard.txt, text/plain, ${result.byteLength})=${verdict} ` +
      `预览=${result.text.slice(0, 60)}`);
  }

  /**
   * 粘贴导入图片：用户触发读取 → 会话负载判定示范（clipboard.png 命名约定，
   * 像素字节数按 RGBA_8888 估算）。
   */
  private async pasteImportImage(): Promise<void> {
    const result: PocClipboardImageResult = await this.clipboard.readImageByUser();
    if (!result.ok) {
      PocLog.append('clipboard', `粘贴导入图片被拒: ${result.rejectReason}`);
      return;
    }
    const pixelBytes: number = result.width * result.height * 4;
    const verdict: boolean = isClipboardImagePayload('clipboard.png', 'image/png', pixelBytes);
    PocLog.append('clipboard',
      `负载判定 isClipboardImagePayload(clipboard.png, image/png, ${pixelBytes})=${verdict} ` +
      `尺寸=${result.width}x${result.height}`);
  }

  private async writeClipboardText(): Promise<void> {
    await this.clipboard.writeText(`AirLane PoC 剪贴板文本 ${new Date().toISOString()}`);
  }

  private async writeClipboardImage(): Promise<void> {
    await this.clipboard.writeDemoImage();
  }

  private startClipboardWatching(): void {
    this.clipboard.startWatching();
    this.clipboardWatching = this.clipboard.isWatching();
  }

  private stopClipboardWatching(): void {
    this.clipboard.stopWatching();
    this.clipboardWatching = false;
  }

  private async startScreenshotWatch(): Promise<void> {
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher === null) {
      PocLog.append('page', '截图模块未初始化');
      return;
    }
    await watcher.start();
    this.screenshotRunning = watcher.isRunning();
  }

  private stopScreenshotWatch(): void {
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher !== null && watcher.isRunning()) {
      watcher.stop();
    }
    this.screenshotRunning = false;
  }

  private addScreenshotExclude(): void {
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher === null) {
      PocLog.append('page', '截图模块未初始化');
      return;
    }
    watcher.addExcludePattern('Screenshot*');
    this.screenshotExcludeCount = watcher.excludePatternSnapshot().length;
  }

  private removeScreenshotExclude(): void {
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher === null) {
      PocLog.append('page', '截图模块未初始化');
      return;
    }
    watcher.removeExcludePattern('Screenshot*');
    this.screenshotExcludeCount = watcher.excludePatternSnapshot().length;
  }

  /**
   * 生成并展示 QR：http://<ip>:53319 形态 URL → 矩阵 → PixelMap。
   * 旧 PixelMap 落定后释放，避免像素内存累积。
   */
  private async generateQr(): Promise<void> {
    const ip: string = this.qrIp.trim();
    const url: string = `http://${ip}:${POC_WEB_SHARE_PORT}`;
    const matrix: PocQrMatrix = pocQrGenerate(url);
    const result: PocQrRenderResult = await pocQrRenderPixelMap(matrix);
    const old: image.PixelMap | null = this.qrPixelMap;
    this.qrPixelMap = result.pixelMap;
    this.qrUrl = url;
    this.qrInfo = `${result.side}x${result.side} · 模块 ${result.moduleCount}`;
    if (old !== null) {
      await old.release();
    }
  }

  private async shareTextToPanel(): Promise<void> {
    const sender: PocShareSender | null = this.shareSender;
    if (sender === null) {
      PocLog.append('page', '分享发起模块未初始化');
      return;
    }
    await sender.shareText(`AirLane PoC 分享文本 ${new Date().toISOString()}`);
  }

  private async shareFileToPanel(): Promise<void> {
    const sender: PocShareSender | null = this.shareSender;
    if (sender === null) {
      PocLog.append('page', '分享发起模块未初始化');
      return;
    }
    await sender.shareDemoFile();
  }

  private refreshSharePending(): void {
    this.sharePendingCount = PocShareReceiver.pendingCount();
    PocLog.append('page', `分享待发送列表 ${this.sharePendingCount} 条`);
  }

  private clearSharePending(): void {
    PocShareReceiver.clearPending();
    this.sharePendingCount = 0;
  }

  private async startAll(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      if (!this.serverRunning) {
        await this.tlsServer.start(this.identity, this.registry, pocDeviceModel(), this.useSelfCa);
        this.serverRunning = this.tlsServer.isRunning();
      }
      if (!this.running) {
        await this.multicast.start(this.identity, this.registry, pocDeviceModel());
        this.running = this.multicast.isRunning();
      }
    } catch (err) {
      PocLog.append('page', `启动失败: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private stopAll(): void {
    this.multicast.stop();
    this.tlsServer.stop();
    this.webShareServer.stop();
    this.running = false;
    this.serverRunning = false;
    this.webShareRunning = false;
    this.announceCount = 0;
  }

  private async startWebShare(): Promise<void> {
    if (this.webShareRunning) {
      return;
    }
    try {
      await this.webShareServer.start();
      this.webShareRunning = this.webShareServer.isRunning();
    } catch (err) {
      PocLog.append('page', `Web 分享启动失败: ${(err as Error).message}`);
    }
  }

  private stopWebShare(): void {
    this.webShareServer.stop();
    this.webShareRunning = false;
  }

  /**
   * 状态机自检：9 态主线走查（事件流逐条入控制台），60% 写入落在
   * 100ms 节流窗内被吞、100% 满值立即发，终态后写入拒收示范。
   */
  private async runTransferMachineSelfCheck(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const events: string[] = [];
      let progressEventCount: number = 0;
      const machine: PocTransferMachine = new PocTransferMachine('poc-selfcheck',
        (kind: PocTransferEventKind, sequence: number, payload: string): void => {
          events.push(`#${sequence} ${kind} ${payload}`);
          if (kind === PocTransferEventKind.TRANSFER_PROGRESS) {
            progressEventCount += 1;
          }
        }, null);
      machine.addFile('demo.txt', 'demo.txt');
      machine.transition(PocTransferSessionState.QUEUED);
      machine.transition(PocTransferSessionState.PREPARING);
      machine.transition(PocTransferSessionState.TRANSFERRING);
      machine.setFileProgress('demo.txt', 30);
      machine.setFileProgress('demo.txt', 60);
      machine.setFileProgress('demo.txt', 100);
      machine.completeFile('demo.txt');
      machine.finishCompleted();
      for (const line of events) {
        PocLog.append('transfer-sm', line);
      }
      let rejected: string = '';
      try {
        machine.setFileProgress('demo.txt', 50);
      } catch (err) {
        rejected = (err as Error).message;
      }
      PocLog.append('transfer-sm',
        `自检完成：终态 ${machine.sessionState()} 会话进度 ${machine.sessionProgress()} 共 ${events.length} 事件，` +
        `进度 3 写入→${progressEventCount} 事件（100ms 节流吞 ${3 - progressEventCount}）；终态后写入被拒：${rejected}`);
    } catch (err) {
      PocLog.append('transfer-sm', `自检异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  /**
   * staging 自检：cacheDir 两件同名分片落盘——首件 finish 复算 sha256，
   * 次件以首件摘要为期望值（校验比对）且必然触发「stem (1).ext」冲突重命名。
   */
  private async runStagingSelfCheck(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const dir: string = `${context.cacheDir}/poc-staging-selfcheck`;
      const name: string = `selfcheck-${Date.now()}.txt`;
      const chunkHead: Uint8Array = pocEncodeUtf8('AirLane PoC staging ');
      const chunkTail: Uint8Array = pocEncodeUtf8('self-check payload');
      const first: PocStaging = new PocStaging();
      await first.openStaging(dir, name);
      await first.writeChunk(chunkHead);
      await first.writeChunk(chunkTail);
      const resultFirst: PocStagingResult = await first.finish(null);
      PocLog.append('staging',
        `首件 ${resultFirst.finalPath} renamed=${resultFirst.renamed} sha256=${resultFirst.sha256Hex.slice(0, 16)}…`);
      const second: PocStaging = new PocStaging();
      await second.openStaging(dir, name);
      await second.writeChunk(chunkHead);
      await second.writeChunk(chunkTail);
      const resultSecond: PocStagingResult = await second.finish(resultFirst.sha256Hex);
      PocLog.append('staging',
        `同名校验 ${resultSecond.finalPath} renamed=${resultSecond.renamed} ` +
        `sha256Matched=${resultSecond.sha256Matched}（期望 renamed=true / matched=true）`);
    } catch (err) {
      PocLog.append('staging', `自检异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private portValue(): number {
    const parsed: number = Number(this.portText);
    return Number.isFinite(parsed) && parsed > 0 && parsed < 65536 ? Math.floor(parsed) : POC_TRANSFER_PORT;
  }

  private selectedPeerFingerprint(): string {
    for (const peer of this.peers) {
      if (peer.address === this.host) {
        return peer.info.fingerprint;
      }
    }
    return '';
  }

  private logResult(label: string, result: PocExchangeResult): void {
    PocLog.append('page',
      `${label} ${result.ok ? 'ok' : '失败'} fp=${result.fingerprintHex.slice(0, 8)}… matches=${result.fingerprintMatches}`);
    if (result.ok) {
      PocLog.append('page', `resp: ${result.responseText.slice(0, 200)}`);
    } else if (result.errorText !== '') {
      PocLog.append('page', `err: ${result.errorText}`);
    }
  }

  private async runFetchInfo(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const result: PocExchangeResult = await pocFetchInfoViaTls(this.host, this.portValue(), this.identity,
        this.selectedPeerFingerprint());
      this.logResult('TLSSocket GET /info', result);
    } catch (err) {
      PocLog.append('page', `GET /info 异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async runRegister(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const own: PocDeviceInfo = makeOwnDeviceInfo(this.identity.fingerprintHex, pocDeviceModel(), false);
      const result: PocExchangeResult = await pocRegisterViaTls(this.host, this.portValue(), this.identity, own,
        this.selectedPeerFingerprint());
      this.logResult('TLSSocket POST /register', result);
    } catch (err) {
      PocLog.append('page', `POST /register 异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async runHttpCompare(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const own: PocDeviceInfo = makeOwnDeviceInfo(this.identity.fingerprintHex, pocDeviceModel(), false);
      const result: PocHttpCompareResult = await pocRegisterViaHttpModule(context, this.host, this.portValue(),
        this.identity, own);
      if (result.ok) {
        PocLog.append('page', `http 模块对照 register ${result.statusCode}: ${result.responseText.slice(0, 200)}`);
      } else {
        PocLog.append('page', `http 模块对照 register 预期失败: ${result.errorText}`);
      }
    } catch (err) {
      PocLog.append('page', `http 模块对照异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Column({ space: 4 }) {
          Text('PoC 自检台：发现 + TLS + 传输引擎 + Web 分享 + 实况窗/后台/通知/卡片 + 剪贴板/截图 + 系统分享/QR')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
          Text(`指纹 ${this.identityFp === '' ? '未加载' : this.identityFp}`)
            .fontSize(10)
            .fontFamily('monospace')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: 8 }) {
          Button(this.running ? '发现+TLS 服务运行中' : '启动发现+TLS 服务')
            .enabled(!this.running && !this.busy)
            .onClick(() => {
              this.startAll();
            })
          Button('全部停止')
            .enabled(this.running || this.serverRunning)
            .onClick(() => {
              this.stopAll();
            })
        }

        Text(`announce 已发 ${this.announceCount} 次 · 对端 ${this.peers.length} 台`)
          .fontSize(12)
        Column({ space: 2 }) {
          ForEach(this.peers, (peer: PocPeerRecord) => {
            Text(`${peer.info.alias} · ${peer.info.fingerprint.slice(0, 8)}… · ${peer.address}:${peer.info.port}`)
              .fontSize(10)
              .fontFamily('monospace')
          }, (peer: PocPeerRecord) => peer.info.fingerprint)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Divider()
        Text('出站验证').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          TextInput({ placeholder: '对端 IP', text: this.host })
            .onChange((value: string) => {
              this.host = value;
            })
            .layoutWeight(1)
          TextInput({ placeholder: '端口', text: this.portText })
            .onChange((value: string) => {
              this.portText = value;
            })
            .width(90)
        }
        Row({ space: 8 }) {
          Button('TLSSocket GET /info')
            .enabled(!this.busy)
            .onClick(() => {
              this.runFetchInfo();
            })
          Button('TLSSocket POST /register')
            .enabled(!this.busy)
            .onClick(() => {
              this.runRegister();
            })
        }
        Row({ space: 8 }) {
          Button('http 模块对照 register')
            .enabled(!this.busy)
            .onClick(() => {
              this.runHttpCompare();
            })
        }
        Row({ space: 8 }) {
          Text('服务端 useSelfCa（自签证书当 CA）').fontSize(12)
          Toggle({ type: ToggleType.Switch, isOn: this.useSelfCa })
            .onChange((value: boolean) => {
              this.useSelfCa = value;
            })
        }

        Divider()
        Text('传输引擎自检').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('状态机 9 态走查')
            .enabled(!this.busy)
            .onClick(() => {
              this.runTransferMachineSelfCheck();
            })
          Button('staging 落盘自检')
            .enabled(!this.busy)
            .onClick(() => {
              this.runStagingSelfCheck();
            })
        }
        Text('状态机：事件流+100ms 节流+序号 · staging：cacheDir 同名双件→sha256 复算+冲突重命名')
          .fontSize(12)

        Divider()
        Text(`Web 分享 ${POC_WEB_SHARE_PORT}`).fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button(this.webShareRunning ? 'Web 分享运行中' : '启动 Web 分享')
            .enabled(!this.webShareRunning)
            .onClick(() => {
              this.startWebShare();
            })
          Button('停止 Web 分享')
            .enabled(this.webShareRunning)
            .onClick(() => {
              this.stopWebShare();
            })
        }
        Text(`明文 TCP 0.0.0.0:${POC_WEB_SHARE_PORT} · ` +
          `${this.webShareRunning ? '任意路径回 200 文本页' : '未启动'}`)
          .fontSize(12)

        Divider()
        Text('实况窗 / 长时任务 / 通知 / 服务卡片').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('申请通知权限')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('通知权限申请', (): Promise<void> => this.requestNotifyEnable());
            })
          Button('发常驻通知')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('常驻通知发布', (): Promise<void> => this.publishOngoingNotify());
            })
        }
        Row({ space: 8 }) {
          Button('发完成通知')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('完成通知发布', (): Promise<void> => this.publishDoneNotify());
            })
          Button('撤销常驻通知')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('常驻通知撤销', (): Promise<void> => this.cancelOngoingNotify());
            })
        }
        Row({ space: 8 }) {
          Button('启动长时任务+实况窗')
            .enabled(!this.busy && !this.liveViewRunning)
            .onClick(() => {
              this.runPocAction('长时任务+实况窗启动', (): Promise<void> => this.startLiveViewAndBgTask());
            })
          Button(`更新实况窗进度(${this.liveProgress}%)`)
            .enabled(!this.busy && this.liveViewRunning)
            .onClick(() => {
              this.runPocAction('实况窗进度更新', (): Promise<void> => this.updateLiveViewProgress());
            })
        }
        Row({ space: 8 }) {
          Button('停止实况窗+长时任务')
            .enabled(!this.busy && (this.liveViewRunning || this.bgTaskRunning))
            .onClick(() => {
              this.runPocAction('实况窗+长时任务停止', (): Promise<void> => this.stopLiveViewAndBgTask());
            })
          Button('推送服务卡片数据')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('服务卡片推送', (): Promise<void> => this.pushFormDemoData());
            })
        }
        Text('实况窗 1s 节流·100% 立即发 · 长时任务 DATA_TRANSFER · 卡片 2x2/2x4 桌面添加后推送')
          .fontSize(12)

        Divider()
        Text('剪贴板 / 截图').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('粘贴导入文本')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('粘贴导入文本', (): Promise<void> => this.pasteImportText());
            })
          Button('粘贴导入图片')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('粘贴导入图片', (): Promise<void> => this.pasteImportImage());
            })
        }
        Row({ space: 8 }) {
          Button('写文本到剪贴板')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('写剪贴板文本', (): Promise<void> => this.writeClipboardText());
            })
          Button('写图片到剪贴板')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('写剪贴板图片', (): Promise<void> => this.writeClipboardImage());
            })
        }
        Row({ space: 8 }) {
          Button(this.clipboardWatching ? '剪贴板监听运行中' : '挂剪贴板监听')
            .enabled(!this.clipboardWatching)
            .onClick(() => {
              this.startClipboardWatching();
            })
          Button('撤剪贴板监听')
            .enabled(this.clipboardWatching)
            .onClick(() => {
              this.stopClipboardWatching();
            })
        }
        Row({ space: 8 }) {
          Button(this.screenshotRunning ? '截图监视运行中' : '启动截图监视')
            .enabled(!this.busy && !this.screenshotRunning)
            .onClick(() => {
              this.runPocAction('截图监视启动', (): Promise<void> => this.startScreenshotWatch());
            })
          Button('停止截图监视')
            .enabled(this.screenshotRunning)
            .onClick(() => {
              this.stopScreenshotWatch();
            })
        }
        Row({ space: 8 }) {
          Button('添加排除规则(Screenshot*)')
            .onClick(() => {
              this.addScreenshotExclude();
            })
          Button('移除排除规则(Screenshot*)')
            .onClick(() => {
              this.removeScreenshotExclude();
            })
        }
        Text(`截图监视 ${this.screenshotRunning ? '运行中' : '未启动'} · 排除规则 ${this.screenshotExcludeCount} 条 · ` +
          `最近命中 ${this.lastScreenshotHit === '' ? '无' : this.lastScreenshotHit}`)
          .fontSize(12)
        Text('剪贴板前台会话级·抑制门 500ms·64MB 预检 · 截图启动前申请 READ_IMAGEVIDEO+媒体库根订阅+新鲜度窗 60s（粒度/延迟实测后置）')
          .fontSize(12)

        Divider()
        Text('系统分享 / QR').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          TextInput({ placeholder: '本机 LAN IP', text: this.qrIp })
            .onChange((value: string) => {
              this.qrIp = value;
            })
            .layoutWeight(1)
          Button('生成 QR')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('QR 生成', (): Promise<void> => this.generateQr());
            })
        }
        if (this.qrPixelMap !== null) {
          Image(this.qrPixelMap)
            .width(200)
            .height(200)
            .objectFit(ImageFit.Contain)
        }
        Text(this.qrUrl === '' ? 'QR 未生成' : `${this.qrUrl} · ${this.qrInfo}`)
          .fontSize(12)
        Row({ space: 8 }) {
          Button('分享文本到系统面板')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('分享文本', (): Promise<void> => this.shareTextToPanel());
            })
          Button('分享文件到系统面板')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('分享文件', (): Promise<void> => this.shareFileToPanel());
            })
        }
        Row({ space: 8 }) {
          Button(`刷新待发送(${this.sharePendingCount})`)
            .onClick(() => {
              this.refreshSharePending();
            })
          Button('清空待发送')
            .onClick(() => {
              this.clearSharePending();
            })
        }
        Text('接收侧 ShareExtensionAbility 三载荷分流 · 发起侧隐式 Want sendData · ' +
          'QR @ohos/qr-code-generator(MIT)（面板呈现/富类型差异/真机回链实测后置）')
          .fontSize(12)

        Divider()
        Text('日志控制台').fontSize(14).fontWeight(FontWeight.Bold)
        Column({ space: 2 }) {
          ForEach(this.logLines, (line: string) => {
            Text(line)
              .fontSize(10)
              .fontFamily('monospace')
          }, (line: string, index: number) => `${index}:${line.length}`)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding(16)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Auto)
  }
}
