/**
 * 传输底座 FFI 薄壳（全仓唯一 libairlanetrans.so import 落点，照
 * CertSignerFFI 先例）：implements TransportBridge——控制面方法直转 napi
 * 导出面；事件回调 onEvent 为监听器登记制：C++ 侧单 TSF 注册位（底座
 * 契约），JS 侧进程级扇出（首个登记落 C++ 唯一注册位，后续登记为扇出
 * 追加——入站路由器/出站客户端/自检台多消费方共存，全事件 NonBlocking
 * 投递口径不变）；startServer 失败映射 Error 透传上抛（消息仅含错误描述）。
 * 设备壳不入 host 测试 import 图（host 注入 FakeTransportBridge）；运行验收
 * 归模拟器冒烟与真机矩阵。
 */
import airlanetrans from 'libairlanetrans.so';
import { BusinessError } from '@kit.BasicServicesKit';
import { TransportBridge, TransportEvent, TransportServerConfig, TransportExchangeSpec,
  TransportUploadFdSpec, TransportUploadChunkedSpec, TransportSessionFile,
  TransportErrnoMatrixEntry } from './TransportBridge';

type BridgeListener = (event: TransportEvent) => void;

// 进程级事件扇出面（模块级单份——跨 FFI 实例共享；C++ 单 TSF 注册位由
// 首个登记落位，后续 onEvent 仅追加扇出监听器）
let bridgeListeners: BridgeListener[] = [];
let bridgeRegistered: boolean = false;

function ensureBridgeRegistered(): void {
  if (bridgeRegistered) {
    return;
  }
  bridgeRegistered = true;
  airlanetrans.onEvent((event: TransportEvent): void => {
    // 快照遍历（登记/摘除互不干扰投递进行中）
    for (const listener of bridgeListeners.slice()) {
      listener(event);
    }
  });
}

export class TransportBridgeFFI implements TransportBridge {
  onEvent(cb: BridgeListener): void {
    ensureBridgeRegistered();
    bridgeListeners.push(cb);
  }

  async startServer(config: TransportServerConfig): Promise<void> {
    try {
      await airlanetrans.startServer(config);
    } catch (err) {
      throw new Error(`传输底座监听失败（NDK）: ${(err as BusinessError).message}`);
    }
  }

  stopServer(): void {
    airlanetrans.stopServer();
  }

  respondControl(reqId: number, statusCode: number, contentType: string, body: string): void {
    airlanetrans.respondControl(reqId, statusCode, contentType, body);
  }

  registerSession(sessionId: string, files: TransportSessionFile[], stagingDir: string): void {
    airlanetrans.registerSession(sessionId, files, stagingDir);
  }

  cancelSession(sessionId: string): void {
    airlanetrans.cancelSession(sessionId);
  }

  updatePinGate(enabled: boolean): void {
    airlanetrans.updatePinGate(enabled);
  }

  exchange(reqId: number, spec: TransportExchangeSpec): void {
    airlanetrans.exchange(reqId, spec);
  }

  exchangeUpload(reqId: number, spec: TransportUploadFdSpec): void {
    airlanetrans.exchangeUpload(reqId, spec);
  }

  exchangeUploadChunked(reqId: number, spec: TransportUploadChunkedSpec): void {
    airlanetrans.exchangeUploadChunked(reqId, spec);
  }

  chunkProvide(reqId: number, data: ArrayBuffer): boolean {
    return airlanetrans.chunkProvide(reqId, data);
  }

  cancelExchange(reqId: number): void {
    airlanetrans.cancelExchange(reqId);
  }

  setDebugLog(enabled: boolean): void {
    airlanetrans.setDebugLog(enabled);
  }

  testRunner(): TransportErrnoMatrixEntry[] {
    return airlanetrans.testRunner();
  }

  async discoveryAnnounce(): Promise<void> {
    await airlanetrans.discoveryAnnounce();
  }

  async discoveryRecv(): Promise<void> {
    await airlanetrans.discoveryRecv();
  }
}
