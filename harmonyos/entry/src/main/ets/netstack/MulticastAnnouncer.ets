/**
 * 组播发现集成层（LocalSend v2.2 发现面，netstack 设备 API 薄壳）：
 * 加组 224.0.0.167:53317、TTL 255、loopback 开 + 注册表指纹自滤；
 * announce 定时自适应——无对端 5s / 有对端 30s（决策抽纯函数 host 可验）；
 * 对端 announce=true 时经注入的 sendRegister 回调回 POST /register
 * （出站真实实现归 TlsOutboundClient 接线；钉扎期望直传 announce 自述指纹，
 * 不经设备表地址反查）。
 * 发现 RX 事件 seam：入表成功（accepted=true）经注入 onDiscovered 回调
 * 通知装配侧发引擎事件——loopback 自 announce 被注册表自滤拒（accepted
 * false）不触发，免 5s 回环自激事件风暴；未注入（null）零通知形态。
 * announce burst（主动重扫公共动作）：3 发×300ms 连发提高对端响应概率，
 * burst 中重入忽略、收尾 scheduleAnnounce 重置自适应倒计时（决策纯函数
 * host 可验）。
 * 加组免 JS bind 直 addMembership，netstack 内部自绑 ANY:port 建收包面：
 * JS bind 先行时加组经内核组地址路由查找选接口（netstack 加组
 * imr_interface=INADDR_ANY 硬编码，ip_mc_find_dev 不取 sk_mark/
 * sk_bound_dev_if），主表仅 LAN 子网路由无组播覆盖路由，查找必败
 * EINVAL；bindSocket 钉的路由上下文传不进加组查找，同败。免 bind
 * 形态真机实证加组成功（wlan0 IGMP 组表与 MAC 滤器在案）。
 * LAN 承载准入经 LanNetSelection 纯决策（WiFi/以太网，蜂窝/蓝牙/VPN
 * 排除），无 LAN 显式报错不静默降级。
 * 日志经构造注入回调（netstack 零 PocLog 直依）；任一 socket 步失败
 * 原样上抛保留逐调用打点诊断面。运行时行为挂真机验收。
 */
import { socket, connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DeviceInfo, DISCOVERY_PORT, MULTICAST_GROUP, deviceInfoFromJson,
  replyExpectedFingerprint } from '../core/discovery/DeviceInfo';
import { LanNetCandidate, orderLanNetCandidates } from '../core/discovery/LanNetSelection';
import { PeerRegistry } from '../core/discovery/PeerRegistry';
import { IdentitySource } from '../core/identity/IdentitySource';
import { decodeUtf8 } from '../core/Text';

const ANNOUNCE_FAST_MS = 5000;
const ANNOUNCE_SLOW_MS = 30000;
const ANNOUNCE_TTL = 255;

/** announce burst 连发数（主动重扫公共动作：3 发提高对端响应概率）。 */
export const ANNOUNCE_BURST_COUNT = 3;
/** announce burst 发间间隔（ms）。 */
export const ANNOUNCE_BURST_GAP_MS = 300;

/**
 * announce 自适应间隔决策（纯函数）：无对端快 announce 快速发现，
 * 有对端慢 announce 降组播噪声。
 */
export function nextAnnounceIntervalMs(hasPeers: boolean): number {
  return hasPeers ? ANNOUNCE_SLOW_MS : ANNOUNCE_FAST_MS;
}

/**
 * burst 准入决策（纯函数）：未 running no-op、burst 进行中重入忽略
 * （重入不叠发——连发窗口内再次重扫共享在途 burst）。
 */
export function burstAccepted(running: boolean, burstActive: boolean): boolean {
  return running && !burstActive;
}

/** burst 第 sendIndex 发（0 起）后的间隔（纯函数）：末发后零间隔即收尾。 */
export function burstGapMs(sendIndex: number): number {
  return sendIndex < ANNOUNCE_BURST_COUNT - 1 ? ANNOUNCE_BURST_GAP_MS : 0;
}

export class MulticastAnnouncer {
  private sock: socket.MulticastSocket | null = null;
  private identity: IdentitySource | null = null;
  private registry: PeerRegistry | null = null;
  private deviceModel: string = '';
  private announcePayload: (fingerprint: string, model: string, announce: boolean) => string;
  private sendRegister: (address: string, port: number, own: DeviceInfo,
    expectedFingerprint: string) => Promise<void>;
  private log: (line: string) => void;
  private onDiscovered: ((peer: DeviceInfo, address: string) => void) | null;
  private timerId: number = -1;
  private running: boolean = false;
  private announceCount: number = 0;
  private burstActive: boolean = false;

  constructor(sendRegister: (address: string, port: number, own: DeviceInfo,
    expectedFingerprint: string) => Promise<void>,
    log: (line: string) => void,
    onDiscovered: ((peer: DeviceInfo, address: string) => void) | null = null) {
    this.sendRegister = sendRegister;
    this.log = log;
    this.onDiscovered = onDiscovered;
    this.announcePayload = (fingerprint: string, model: string, announce: boolean): string => '';
  }

  async start(identity: IdentitySource, registry: PeerRegistry, deviceModel: string,
    announcePayload: (fingerprint: string, model: string, announce: boolean) => string): Promise<void> {
    if (this.running) {
      return;
    }
    const nets: connection.NetHandle[] = await connection.getAllNets();
    const candidates: LanNetCandidate[] = [];
    for (const net of nets) {
      const caps: connection.NetCapabilities = await connection.getNetCapabilities(net);
      this.log(`枚举网络 netId=${net.netId} bearer=[${caps.bearerTypes.join(',')}]`);
      candidates.push({ netId: net.netId, bearerTypes: caps.bearerTypes });
    }
    const ordered: LanNetCandidate[] = orderLanNetCandidates(candidates);
    if (ordered.length === 0) {
      throw new Error('无 WiFi/以太网 LAN 网络，组播加组不可行（蜂窝承载不支持 IGMP）');
    }
    // LAN 准入断言：加组接口选择归 netstack 内部路径（免 bind 形态），
    // 承载准入只判 LAN 存在性。
    const sock: socket.MulticastSocket = await this.open();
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

  /**
   * 开组播 socket：免 JS bind 直 addMembership→TTL→loopback，逐调用
   * 打点；任一步失败清理 socket 后原样上抛。addMembership 单
   * NetAddress 参（d.ts 无 interface 参/无 setMulticastInterface），
   * port 字段即 netstack 内部收包自绑口；JS bind 先行会致加组 EINVAL
   * （根因见文件头），故收包绑定全权交 netstack 加组内部路径。
   */
  private async open(): Promise<socket.MulticastSocket> {
    const sock: socket.MulticastSocket = socket.constructMulticastSocketInstance();
    sock.on('message', (info: socket.SocketMessageInfo) => {
      this.handleMessage(info);
    });
    try {
      const group: socket.NetAddress = { address: MULTICAST_GROUP, port: DISCOVERY_PORT };
      await this.runSocketStep(`addMembership ${MULTICAST_GROUP}`, (): Promise<void> => sock.addMembership(group));
      await this.runSocketStep(`setMulticastTTL ${ANNOUNCE_TTL}`,
        (): Promise<void> => sock.setMulticastTTL(ANNOUNCE_TTL));
      await this.runSocketStep('setLoopbackMode on', (): Promise<void> => sock.setLoopbackMode(true));
      return sock;
    } catch (err) {
      sock.off('message');
      sock.close().catch((closeErr: BusinessError) => {
        this.log(`启动失败清理 close 失败: ${(closeErr as Error).message}`);
      });
      throw err as Error;
    }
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

  /**
   * announce burst（主动重扫公共动作，EngineRuntime.rescan 经装配接线消费）：
   * 3 发×300ms 连发；准入决策 burstAccepted 单源（未 running no-op、burst
   * 中重入忽略）；单发失败吞掉续发（连发窗口尽力而为），收尾 scheduleAnnounce
   * 重置 5s/30s 自适应倒计时（burst 连发不挤占常态节拍）。
   */
  async announceBurst(): Promise<void> {
    if (!burstAccepted(this.running, this.burstActive)) {
      return;
    }
    this.burstActive = true;
    try {
      for (let i = 0; i < ANNOUNCE_BURST_COUNT; i++) {
        try {
          await this.sendAnnounce();
        } catch (err) {
          this.log(`burst announce 失败: ${(err as Error).message}`);
        }
        const gap: number = burstGapMs(i);
        if (gap > 0) {
          await new Promise<void>((resolve: () => void): void => {
            setTimeout(resolve, gap);
          });
        }
      }
    } finally {
      this.burstActive = false;
      this.scheduleAnnounce();
    }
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
    // 发现事件 seam 仅 accepted=true 触发（loopback 自 announce 被自滤拒，
    // 无条件回调会致 5s 回环自激事件风暴）；装配侧接 hub PEERS_CHANGED
    const discovered = this.onDiscovered;
    if (discovered !== null) {
      discovered(peer, info.remoteInfo.address);
    }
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
    // 钉扎期望直传 announce 自述指纹（同地址多记录时设备表反查会命中陈旧指纹）
    this.sendRegister(host, peer.port, own, replyExpectedFingerprint(peer)).catch((err: BusinessError) => {
      this.log(`回 register 失败 → ${host}:${peer.port}: ${(err as Error).message}`);
    });
  }
}
