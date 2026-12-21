import { deviceInfo } from '@kit.BasicServicesKit';

export const POC_DISCOVERY_PORT = 53317;
export const POC_MULTICAST_GROUP = '224.0.0.167';
export const POC_TRANSFER_PORT = 53317;
export const POC_PROTOCOL_VERSION = '2.2';
export const POC_DEVICE_TYPE_MOBILE = 'mobile';
export const POC_ALIAS = 'AirLane-PoC';

/**
 * LocalSend v2.2 设备信息对象（register/announce 通用），字段集以 ai-spec/protocol.md 为准。
 */
export interface PocDeviceInfo {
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

export function pocDeviceModel(): string {
  return deviceInfo.productModel;
}

export function makeOwnDeviceInfo(fingerprint: string, model: string, announce: boolean): PocDeviceInfo {
  const info: PocDeviceInfo = {
    alias: POC_ALIAS,
    version: POC_PROTOCOL_VERSION,
    deviceModel: model,
    deviceType: POC_DEVICE_TYPE_MOBILE,
    fingerprint: fingerprint,
    port: POC_TRANSFER_PORT,
    protocol: 'https',
    download: false,
    announce: announce
  };
  return info;
}

export function pocDeviceInfoToJson(info: PocDeviceInfo): string {
  return JSON.stringify(info);
}

export function pocDeviceInfoFromJson(text: string): PocDeviceInfo | null {
  let record: Record<string, Object>;
  try {
    record = JSON.parse(text) as Record<string, Object>;
  } catch (err) {
    return null;
  }
  const aliasValue = record['alias'];
  const fingerprintValue = record['fingerprint'];
  const portValue = record['port'];
  if (aliasValue === undefined || fingerprintValue === undefined || portValue === undefined) {
    return null;
  }
  const info: PocDeviceInfo = {
    alias: aliasValue as string,
    version: record['version'] === undefined ? '' : record['version'] as string,
    deviceModel: record['deviceModel'] === undefined ? '' : record['deviceModel'] as string,
    deviceType: record['deviceType'] === undefined ? '' : record['deviceType'] as string,
    fingerprint: fingerprintValue as string,
    port: portValue as number,
    protocol: record['protocol'] === undefined ? 'https' : record['protocol'] as string,
    download: record['download'] === undefined ? false : record['download'] as boolean,
    announce: record['announce'] === undefined ? false : record['announce'] as boolean
  };
  return info;
}
