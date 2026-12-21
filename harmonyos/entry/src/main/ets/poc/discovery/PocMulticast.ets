import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PocIdentity } from '../identity/PocIdentity';
import { PocDeviceInfo, POC_DISCOVERY_PORT, POC_MULTICAST_GROUP, makeOwnDeviceInfo, pocDeviceInfoFromJson, pocDeviceInfoToJson } from './PocDeviceInfo';
import { PocPeerRegistry } from './PocPeerRegistry';
import { PocLog } from '../PocLog';
import { pocDecodeUtf8 } from '../PocText';
import { pocRegisterViaTls } from '../tls/PocTlsClient';

const POC_ANNOUNCE_FAST_MS = 5000;
const POC_ANNOUNCE_SLOW_MS = 30000;
const POC_ANNOUNCE_TTL = 255;

/**
 * 组播发现（LocalSend v2.2 发现面）：加组 224.0.0.167:53317、TTL 255、
 * loopback 开 + 指纹自滤；announce 定时自适应——无对端 5s / 有对端 30s；
 * 对端 announce=true 时回 POST /register（fire-and-forget）。
 */
export class PocMulticast {
  private sock: socket.MulticastSocket | null = null;
  private identity: PocIdentity | null = null;
  private registry: PocPeerRegistry | null = null;
  private deviceModel: string = '';
  private timerId: number = -1;
  private running: boolean = false;
  private announceCount: number = 0;

  async start(identity: PocIdentity, registry: PocPeerRegistry, deviceModel: string): Promise<void> {
    if (this.running) {
      return;
    }
    const sock: socket.MulticastSocket = socket.constructMulticastSocketInstance();
    sock.on('message', (info: socket.SocketMessageInfo) => {
      this.handleMessage(info);
    });
    // 逐调用打点定位失败步：addMembership/setMulticastTTL 文档列 2301022
    // Invalid argument（模拟器 slirp 网络栈可能不支持 IGMP 加组/setsockopt）；
    // 参数形态按 d.ts 核实合法（addMembership 单 NetAddress，family 缺省 1）。
    // 任一步失败清理 socket 后原样上抛，不静默吞错。
    try {
      const bindAddress: socket.NetAddress = { address: '0.0.0.0', port: POC_DISCOVERY_PORT };
      await this.runSocketStep(`bind 0.0.0.0:${POC_DISCOVERY_PORT}`, (): Promise<void> => sock.bind(bindAddress));
      const group: socket.NetAddress = { address: POC_MULTICAST_GROUP, port: POC_DISCOVERY_PORT };
      await this.runSocketStep(`addMembership ${POC_MULTICAST_GROUP}`, (): Promise<void> => sock.addMembership(group));
      await this.runSocketStep(`setMulticastTTL ${POC_ANNOUNCE_TTL}`,
        (): Promise<void> => sock.setMulticastTTL(POC_ANNOUNCE_TTL));
      await this.runSocketStep('setLoopbackMode on', (): Promise<void> => sock.setLoopbackMode(true));
    } catch (err) {
      sock.off('message');
      sock.close().catch((closeErr: BusinessError) => {
        PocLog.append('discovery', `启动失败清理 close 失败: ${(closeErr as Error).message}`);
      });
      throw err as Error;
    }
    this.sock = sock;
    this.identity = identity;
    this.registry = registry;
    this.deviceModel = deviceModel;
    this.running = true;
    this.announceCount = 0;
    PocLog.append('discovery',
      `组播就绪 ${POC_MULTICAST_GROUP}:${POC_DISCOVERY_PORT} TTL=${POC_ANNOUNCE_TTL} loopback=on`);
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
        PocLog.append('discovery', `close 失败: ${(err as Error).message}`);
      });
    }
    this.sock = null;
    this.identity = null;
    this.registry = null;
    PocLog.append('discovery', '组播已停止');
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
      PocLog.append('discovery', `${step} 成功`);
    } catch (err) {
      PocLog.append('discovery', `${step} 失败 code=${(err as BusinessError).code}: ${(err as Error).message}`);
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
    const delay: number = registry !== null && registry.size() > 0 ? POC_ANNOUNCE_SLOW_MS : POC_ANNOUNCE_FAST_MS;
    this.timerId = setTimeout(() => {
      this.timerId = -1;
      if (!this.running) {
        return;
      }
      this.sendAnnounce().catch((err: BusinessError) => {
        PocLog.append('discovery', `announce 失败: ${(err as Error).message}`);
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
    const info: PocDeviceInfo = makeOwnDeviceInfo(identity.fingerprintHex, this.deviceModel, true);
    const target: socket.NetAddress = { address: POC_MULTICAST_GROUP, port: POC_DISCOVERY_PORT };
    const options: socket.UDPSendOptions = { data: pocDeviceInfoToJson(info), address: target };
    await sock.send(options);
    this.announceCount += 1;
    PocLog.append('discovery', `announce #${this.announceCount} → ${POC_MULTICAST_GROUP}:${POC_DISCOVERY_PORT}`);
  }

  private handleMessage(info: socket.SocketMessageInfo): void {
    const identity = this.identity;
    if (identity === null) {
      return;
    }
    const text: string = pocDecodeUtf8(info.message);
    const peer: PocDeviceInfo | null = pocDeviceInfoFromJson(text);
    if (peer === null) {
      PocLog.append('discovery', `丢弃无法解析的报文 from ${info.remoteInfo.address}:${info.remoteInfo.port}`);
      return;
    }
    if (peer.fingerprint === identity.fingerprintHex) {
      return;
    }
    const registry = this.registry;
    if (registry !== null) {
      registry.upsert(peer, info.remoteInfo.address);
    }
    PocLog.append('discovery', `发现 ${peer.alias} fp=${peer.fingerprint.slice(0, 8)}… @ ${info.remoteInfo.address}`);
    if (peer.announce) {
      this.replyRegister(info.remoteInfo.address, peer);
    }
  }

  private replyRegister(host: string, peer: PocDeviceInfo): void {
    const identity = this.identity;
    if (identity === null) {
      return;
    }
    const own: PocDeviceInfo = makeOwnDeviceInfo(identity.fingerprintHex, this.deviceModel, false);
    pocRegisterViaTls(host, peer.port, identity, own, peer.fingerprint).catch((err: BusinessError) => {
      PocLog.append('discovery', `回 register 失败 → ${host}:${peer.port}: ${(err as Error).message}`);
    });
  }
}
