/**
 * 传输底座入站装配件（设备面）：TransportGlue＋TransportBridgeFFI 的
 * serverStart 装配（identity/handler/registry/pinGate/decisionResolver/
 * onSessionEstablished/onDeclined/onRegisterReceived/onServerFatal 注入面，
 * 引擎层零感知）。设备装配件（唯一 .so import 落点链），host 可测面归
 * TransportGlue（FakeTransportBridge 注入）。装配序：先起监听后建 glue
 * （起监听失败零监听器残留——净失败语义；glue 首建后进程复用，事件路由器
 * 单实例）；起停重入复用 glue（桥 TSF 注册制单份）。
 */
import { DeviceInfo, TRANSFER_PORT } from '../core/discovery/DeviceInfo';
import { PeerRegistry } from '../core/discovery/PeerRegistry';
import { IdentitySource } from '../core/identity/IdentitySource';
import { IncomingTransferHandler, IncomingRequest, AuthorizationResult } from '../policy/IncomingTransferHandler';
import { TransportBridgeFFI } from './TransportBridgeFFI';
import { TransportGlue } from './TransportGlue';

export class NativeServerGlue {
  private glue: TransportGlue | null = null;
  private readonly bridge: TransportBridgeFFI = new TransportBridgeFFI();
  private running: boolean = false;

  async start(identity: IdentitySource, handler: IncomingTransferHandler, registry: PeerRegistry,
    pinGate: (submittedPin: string | null) => boolean, deviceModel: string,
    ownInfoPayload: (fingerprint: string, model: string, announce: boolean) => string,
    log: (line: string) => void,
    decisionResolver: ((sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>) | null,
    onSessionEstablished: ((sessionId: string, request: IncomingRequest) => void) | null,
    onDeclined: ((request: IncomingRequest, reason: string) => void) | null = null,
    onRegisterReceived: ((info: DeviceInfo, remoteAddress: string) => void) | null = null,
    onServerFatal: ((errorText: string) => void) | null = null): Promise<void> {
    if (this.running) {
      return;
    }
    // 先起监听后建 glue：失败（端口占用等）零监听器残留（净失败语义）；
    // 成功后 glue 首建登记事件监听（同轮微任务先于事件投递——零丢事件窗）
    await this.bridge.startServer({ certPem: identity.certPem, keyPem: identity.keyPem, port: TRANSFER_PORT });
    if (this.glue === null) {
      this.glue = new TransportGlue({
        bridge: this.bridge,
        handler: handler,
        registry: registry,
        fingerprintHex: identity.fingerprintHex,
        deviceModel: deviceModel,
        ownInfoPayload: ownInfoPayload,
        log: log,
        pinGate: pinGate,
        decisionResolver: decisionResolver,
        onSessionEstablished: onSessionEstablished,
        onDeclined: onDeclined,
        onRegisterReceived: onRegisterReceived,
        onServerFatal: onServerFatal
      });
    }
    this.running = true;
  }

  stop(): void {
    const glue: TransportGlue | null = this.glue;
    if (glue !== null) {
      glue.stopServer();
    }
    this.running = false;
  }

  isRunning(): boolean {
    return this.running;
  }
}
