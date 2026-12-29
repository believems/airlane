/**
 * LocalSend v2.2 发现域协议常量（ai-spec/protocol.md 钉值）：组播组/发现口、
 * 默认传输口、协议版本、移动设备类型、默认传输协议。
 */
export const DISCOVERY_PORT = 53317;
export const MULTICAST_GROUP = '224.0.0.167';
export const TRANSFER_PORT = 53317;
export const PROTOCOL_VERSION = '2.2';
export const DEVICE_TYPE_MOBILE = 'mobile';
export const DEFAULT_PROTOCOL = 'https';

/**
 * LocalSend v2.2 设备信息对象（register/announce 通用），字段集以
 * ai-spec/protocol.md 为准，零私有扩展。
 */
export interface DeviceInfo {
  alias: string;
  version: string;
  deviceModel: string;
  deviceType: string;
  fingerprint: string;
  port: number;
  protocol: string;
  download: boolean;
  announce: boolean;
}

/**
 * 本机设备信息构造：alias/port 由调用方注入（自检台固定值/生产配置值），
 * 协议常量取钉值；deviceModel 属设备 API 取值，由调用方供给。
 */
export function makeOwnDeviceInfo(fingerprint: string, model: string, announce: boolean,
  alias: string, port: number): DeviceInfo {
  const info: DeviceInfo = {
    alias: alias,
    version: PROTOCOL_VERSION,
    deviceModel: model,
    deviceType: DEVICE_TYPE_MOBILE,
    fingerprint: fingerprint,
    port: port,
    protocol: DEFAULT_PROTOCOL,
    download: false,
    announce: announce
  };
  return info;
}

export function deviceInfoToJson(info: DeviceInfo): string {
  return JSON.stringify(info);
}

/**
 * JSON 对象载荷解析核：坏 JSON/非对象载荷（null/数值/数组/字符串/布尔）返 null。
 * 'null'/'123'/'true' 等合法 JSON 非对象载荷取值前守卫，防 null 属性访问
 * TypeError 崩溃接收路径（数组虽属 object，必需字段判缺随后归 null）。
 */
function parseDeviceInfoRecord(text: string): Record<string, Object> | null {
  let parsed: Object;
  try {
    parsed = JSON.parse(text) as Object;
  } catch (err) {
    return null;
  }
  if (parsed === null || typeof parsed !== 'object') {
    return null;
  }
  return parsed as Record<string, Object>;
}

/**
 * 可选字段缺省兜底装配：version/deviceModel/deviceType=''、protocol='https'、
 * download/announce=false；alias/fingerprint/port 由调用方校验后注入。
 */
function assembleDeviceInfo(record: Record<string, Object>, alias: string, fingerprint: string,
  port: number): DeviceInfo {
  const info: DeviceInfo = {
    alias: alias,
    version: record['version'] === undefined ? '' : record['version'] as string,
    deviceModel: record['deviceModel'] === undefined ? '' : record['deviceModel'] as string,
    deviceType: record['deviceType'] === undefined ? '' : record['deviceType'] as string,
    fingerprint: fingerprint,
    port: port,
    protocol: record['protocol'] === undefined ? DEFAULT_PROTOCOL : record['protocol'] as string,
    download: record['download'] === undefined ? false : record['download'] as boolean,
    announce: record['announce'] === undefined ? false : record['announce'] as boolean
  };
  return info;
}

/**
 * 组播 announce 容错解析：坏 JSON/非对象载荷/缺必需字段（alias/fingerprint/port）
 * 返回 null 丢弃（组播噪声防护——announce 必携 port，R1「port 非数字」容错拒包）；
 * 可选字段缺省兜底。register 响应 port 可选另走 registerResponseFromJson。
 */
export function deviceInfoFromJson(text: string): DeviceInfo | null {
  const record: Record<string, Object> | null = parseDeviceInfoRecord(text);
  if (record === null) {
    return null;
  }
  const aliasValue = record['alias'];
  const fingerprintValue = record['fingerprint'];
  const portValue = record['port'];
  if (aliasValue === undefined || fingerprintValue === undefined || portValue === undefined) {
    return null;
  }
  // 必需字段类型校验：alias/fingerprint 须字符串、port 须有限数字
  if (typeof aliasValue !== 'string' || typeof fingerprintValue !== 'string' || typeof portValue !== 'number') {
    return null;
  }
  const portNumber: number = portValue as number;
  if (!Number.isFinite(portNumber)) {
    return null;
  }
  return assembleDeviceInfo(record, aliasValue as string, fingerprintValue as string, portNumber);
}

/**
 * register 响应解析（macOS 母本 RegisterDto port 可选——LocalSend register 响应
 * 省略 port，对端端口由连接面权威）：alias/fingerprint 必需字符串；port 缺省以
 * 连接端口 fallbackPort 兜底，存在则须有限数字（非数字 fail-closed）；其余可选
 * 字段缺省兜底同 deviceInfoFromJson。组播 announce 仍走 deviceInfoFromJson（port 必需）。
 */
export function registerResponseFromJson(text: string, fallbackPort: number): DeviceInfo | null {
  const record: Record<string, Object> | null = parseDeviceInfoRecord(text);
  if (record === null) {
    return null;
  }
  const aliasValue = record['alias'];
  const fingerprintValue = record['fingerprint'];
  if (aliasValue === undefined || fingerprintValue === undefined) {
    return null;
  }
  if (typeof aliasValue !== 'string' || typeof fingerprintValue !== 'string') {
    return null;
  }
  const portValue = record['port'];
  let portNumber: number = fallbackPort;
  if (portValue !== undefined) {
    if (typeof portValue !== 'number' || !Number.isFinite(portValue as number)) {
      return null;
    }
    portNumber = portValue as number;
  }
  return assembleDeviceInfo(record, aliasValue as string, fingerprintValue as string, portNumber);
}

/**
 * 组播自滤判定：loopback 开时本机 announce 会被自己收到，按指纹
 * trim+lowercase 容错比对（对端 hex 大小写形态不一）。
 */
export function isOwnAnnouncement(info: DeviceInfo, ownFingerprint: string): boolean {
  return info.fingerprint.trim().toLowerCase() === ownFingerprint.trim().toLowerCase();
}

/**
 * register 回应钉扎源：announce 自述指纹直传。回应目标与钉扎期望同源于
 * 触发回应的 announce 本身——设备表按地址反查在同地址多记录（多设备共址/
 * 回显报文/对端换身份）时命中陈旧指纹，出站会对正确证书误判失配断连。
 * 空指纹由 fingerprintsMatch 恒不匹配承载 fail-closed。
 */
export function replyExpectedFingerprint(announced: DeviceInfo): string {
  return announced.fingerprint;
}
