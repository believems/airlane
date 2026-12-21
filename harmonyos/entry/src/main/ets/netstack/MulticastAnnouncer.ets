/**
 * 组播发现集成层（LocalSend v2.2 发现面，netstack 设备 API 薄壳）：
 * 加组 224.0.0.167:53317、TTL 255、loopback 开 + 注册表指纹自滤；
 * announce 定时自适应——无对端 5s / 有对端 30s（决策抽纯函数 host 可验）；
 * 对端 announce=true 时经注入的 sendRegister 回调回 POST /register
 * （出站真实实现归 TlsOutboundClient 接线）。
 * 日志经构造注入回调（netstack 零 PocLog 直依）；任一 socket 步失败
 * 原样上抛保留逐调用打点诊断面。运行时行为挂真机（模拟器 addMembership
 * 平台缺陷：slirp 网络栈不支持 IGMP 加组）。
 */
import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DeviceInfo, DISCOVERY_PORT, MULTICAST_GROUP, deviceInfoFromJson } from '../core/discovery/DeviceInfo';
import { PeerRegistry } from '../core/discovery/PeerRegistry';
import { IdentitySource } from '../core/identity/IdentitySource';
import { decodeUtf8 } from '../core/Text';

const ANNOUNCE_FAST_MS = 5000;
const ANNOUNCE_SLOW_MS = 30000;
const ANNOUNCE_TTL = 255;

/**
 * announce 自适应间隔决策（纯函数）：无对端快 announce 快速发现，
 * 有对端慢 announce 降组播噪声。
 */
export function nextAnnounceIntervalMs(hasPeers: boolean): number {
  return hasPeers ? ANNOUNCE_SLOW_MS : ANNOUNCE_FAST_MS;
}

export class MulticastAnnouncer {
  private sock: socket.MulticastSocket | null = null;
  private identity: IdentitySource | null = null;
  private registry: PeerRegistry | null = null;
  private deviceModel: string = '';
  private announcePayload: (fingerprint: string, model: string, announce: boolean) => string;
  private sendRegister: (address: string, port: number, own: DeviceInfo) => Promise<void>;
  private log: (line: string) => void;
  private timerId: number = -1;
  private running: boolean = false;
  private announceCount: number = 0;

  constructor(sendRegister: (address: string, port: number, own: DeviceInfo) => Promise<void>,
    log: (line: string) => void) {
    this.sendRegister = sendRegister;
    this.log = log;
    this.announcePayload = (fingerprint: string, model: string, announce: boolean): string => '';
  }

  async start(identity: IdentitySource, registry: PeerRegistry, deviceModel: string,
    announcePayload: (fingerprint: string, model: string, announce: boolean) => string): Promise<void> {
    if (this.running) {
      return;
    }
    const sock: socket.MulticastSocket = socket.constructMulticastSocketInstance();
    sock.on('message', (info: socket.SocketMessageInfo) => {
      this.handleMessage(info);
    });
    // 逐调用打点定位失败步：addMembership/setMulticastTTL 文档列 2301022
    // Invalid argument（模拟器 slirp 网络栈不支持 IGMP 加组/setsockopt）；
    // 参数形态按 d.ts 核实合法（addMembership 单 NetAddress，family 缺省 1）。
    // 任一步失败清理 socket 后原样上抛，不静默吞错。
    try {
      const bindAddress: socket.NetAddress = { address: '0.0.0.0', port: DISCOVERY_PORT };
      await this.runSocketStep(`bind 0.0.0.0:${DISCOVERY_PORT}`, (): Promise<void> => sock.bind(bindAddress));
      const group: socket.NetAddress = { address: MULTICAST_GROUP, port: DISCOVERY_PORT };
      await this.runSocketStep(`addMembership ${MULTICAST_GROUP}`, (): Promise<void> => sock.addMembership(group));
      await this.runSocketStep(`setMulticastTTL ${ANNOUNCE_TTL}`,
        (): Promise<void> => sock.setMulticastTTL(ANNOUNCE_TTL));
      await this.runSocketStep('setLoopbackMode on', (): Promise<void> => sock.setLoopbackMode(true));
    } catch (err) {
      sock.off('message');
      sock.close().catch((closeErr: BusinessError) => {
        this.log(`启动失败清理 close 失败: ${(closeErr as Error).message}`);
      });
      throw err as Error;
    }
    this.sock = sock;
    this.identity = identity;
    this.registry = registry;
    this.deviceModel = deviceModel;
    this.announcePayload = announcePayload;
    this.running = true;
    this.announceCount = 0;
    this.log(`组播就绪 ${MULTICAST_GROUP}:${DISCOVERY_PORT} TTL=${ANNOUNCE_TTL} loopback=on`);
    await this.sendAnnounce();
    this.scheduleAnnounce();
  }

  stop(): void {
    this.running = false;
    if (this.timerId >= 0) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
    const sock = this.sock;
    if (sock !== null) {
      sock.off('message');
      sock.close().catch((err: BusinessError) => {
        this.log(`close 失败: ${(err as Error).message}`);
      });
    }
    this.sock = null;
    this.identity = null;
    this.registry = null;
    this.log('组播已停止');
  }

  isRunning(): boolean {
    return this.running;
  }

  getAnnounceCount(): number {
    return this.announceCount;
  }

  /**
   * 组播启动单步执行器：成功/失败各自打点（失败带 BusinessError code），
   * 失败原样上抛由调用方清理。
   */
  private async runSocketStep(step: string, action: () => Promise<void>): Promise<void> {
    try {
      await action();
      this.log(`${step} 成功`);
    } catch (err) {
      this.log(`${step} 失败 code=${(err as BusinessError).code}: ${(err as Error).message}`);
      throw err as Error;
    }
  }

  private scheduleAnnounce(): void {
    if (!this.running) {
      return;
    }
    if (this.timerId >= 0) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
    const registry = this.registry;
    const delay: number = nextAnnounceIntervalMs(registry !== null && registry.size() > 0);
    this.timerId = setTimeout(() => {
      this.timerId = -1;
      if (!this.running) {
        return;
      }
      this.sendAnnounce().catch((err: BusinessError) => {
        this.log(`announce 失败: ${(err as Error).message}`);
      });
      this.scheduleAnnounce();
    }, delay);
  }

  private async sendAnnounce(): Promise<void> {
    const identity = this.identity;
    const sock = this.sock;
    if (identity === null || sock === null || !this.running) {
      return;
    }
    const payload: string = this.announcePayload(identity.fingerprintHex, this.deviceModel, true);
    const target: socket.NetAddress = { address: MULTICAST_GROUP, port: DISCOVERY_PORT };
    const options: socket.UDPSendOptions = { data: payload, address: target };
    await sock.send(options);
    this.announceCount += 1;
    this.log(`announce #${this.announceCount} → ${MULTICAST_GROUP}:${DISCOVERY_PORT}`);
  }

  private handleMessage(info: socket.SocketMessageInfo): void {
    const identity = this.identity;
    const registry = this.registry;
    if (identity === null || registry === null) {
      return;
    }
    const text: string = decodeUtf8(new Uint8Array(info.message));
    const peer: DeviceInfo | null = deviceInfoFromJson(text);
    if (peer === null) {
      this.log(`丢弃无法解析的报文 from ${info.remoteInfo.address}:${info.remoteInfo.port}`);
      return;
    }
    // 自滤在注册表内（指纹 trim+lowercase 容错）：本机 announce 不入表
    // 不回应；对端入表成功且 announce=true 才回 register
    const accepted: boolean = registry.upsert(peer, info.remoteInfo.address);
    if (!accepted) {
      return;
    }
    this.log(`发现 ${peer.alias} fp=${peer.fingerprint.slice(0, 8)}… @ ${info.remoteInfo.address}`);
    if (peer.announce) {
      this.replyRegister(info.remoteInfo.address, peer);
    }
  }

  private replyRegister(host: string, peer: DeviceInfo): void {
    const identity = this.identity;
    if (identity === null) {
      return;
    }
    // register 回应载荷复用同一注入构造器（announce=false）——alias/port
    // 配置单源在调用方，解析回 DeviceInfo 供出站回调消费
    const ownJson: string = this.announcePayload(identity.fingerprintHex, this.deviceModel, false);
    const own: DeviceInfo | null = deviceInfoFromJson(ownJson);
    if (own === null) {
      this.log('register 回应载荷构造失败（注入构造器输出不可解析）');
      return;
    }
    this.sendRegister(host, peer.port, own).catch((err: BusinessError) => {
      this.log(`回 register 失败 → ${host}:${peer.port}: ${(err as Error).message}`);
    });
  }
}
