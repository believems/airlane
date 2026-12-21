import { describe, it, expect } from '@ohos/hypium';
import { DeviceInfo, deviceInfoFromJson, deviceInfoToJson, isOwnAnnouncement,
  makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';
import { encodeUtf8, decodeUtf8 } from '../main/ets/core/Text';

/**
 * DeviceInfo 模型单测：JSON 容错编解码（坏包丢弃/可选字段缺省兜底/必需字段
 * 缺判 null）+ makeOwnDeviceInfo 参数化 + 组播自滤判定（指纹 trim+lowercase
 * 容错）+ UTF-8 纯函数往返。
 */
export default function deviceInfoTest() {
  describe('DeviceInfoTest', () => {
    it('decodeRoundtrip_validAnnouncement', 0, () => {
      const wire: string = '{"alias":"AirLane-PoC","version":"2.2","deviceModel":"ALN-AL00",' +
        '"deviceType":"mobile","fingerprint":"abcd1234","port":53317,"protocol":"https",' +
        '"download":false,"announce":true}';
      const parsed: DeviceInfo | null = deviceInfoFromJson(wire);
      expect(parsed === null).assertFalse();
      if (parsed === null) {
        return;
      }
      expect(parsed.alias).assertEqual('AirLane-PoC');
      expect(parsed.version).assertEqual('2.2');
      expect(parsed.deviceModel).assertEqual('ALN-AL00');
      expect(parsed.deviceType).assertEqual('mobile');
      expect(parsed.fingerprint).assertEqual('abcd1234');
      expect(parsed.port).assertEqual(53317);
      expect(parsed.protocol).assertEqual('https');
      expect(parsed.download).assertFalse();
      expect(parsed.announce).assertTrue();
      expect(deviceInfoToJson(parsed)).assertEqual(wire);
      // alias/port 由调用方注入，协议常量取钉值
      const own: DeviceInfo = makeOwnDeviceInfo('abcd1234', 'ALN-AL00', true, 'Custom-Alias', 53318);
      expect(own.alias).assertEqual('Custom-Alias');
      expect(own.port).assertEqual(53318);
      expect(own.version).assertEqual('2.2');
      expect(own.deviceType).assertEqual('mobile');
      expect(own.protocol).assertEqual('https');
      expect(own.download).assertFalse();
      expect(own.announce).assertTrue();
      const ownParsed: DeviceInfo | null = deviceInfoFromJson(deviceInfoToJson(own));
      expect(ownParsed === null).assertFalse();
      if (ownParsed === null) {
        return;
      }
      expect(deviceInfoToJson(ownParsed)).assertEqual(deviceInfoToJson(own));
    });

    it('malformedJson_returnsNull', 0, () => {
      expect(deviceInfoFromJson('not-json{')).assertNull();
      expect(deviceInfoFromJson('')).assertNull();
    });

    it('missingOptionalFields_getDefaults', 0, () => {
      const parsed: DeviceInfo | null = deviceInfoFromJson('{"alias":"a","fingerprint":"f","port":53317}');
      expect(parsed === null).assertFalse();
      if (parsed === null) {
        return;
      }
      expect(parsed.version).assertEqual('');
      expect(parsed.deviceModel).assertEqual('');
      expect(parsed.deviceType).assertEqual('');
      expect(parsed.protocol).assertEqual('https');
      expect(parsed.download).assertFalse();
      expect(parsed.announce).assertFalse();
    });

    it('missingRequiredFields_returnsNull', 0, () => {
      expect(deviceInfoFromJson('{"fingerprint":"f","port":53317}')).assertNull();
      expect(deviceInfoFromJson('{"alias":"a","port":53317}')).assertNull();
      expect(deviceInfoFromJson('{"alias":"a","fingerprint":"f"}')).assertNull();
    });

    it('nonObjectJson_returnsNull', 0, () => {
      // 'null' 是合法 JSON（JSON.parse 返 null），取值前须对象守卫防 TypeError
      // ——LAN 任意 4 字节 null 组播报文不可崩溃接收路径
      expect(deviceInfoFromJson('null')).assertNull();
      expect(deviceInfoFromJson('123')).assertNull();
      expect(deviceInfoFromJson('[]')).assertNull();
      expect(deviceInfoFromJson('"str"')).assertNull();
      expect(deviceInfoFromJson('true')).assertNull();
    });

    it('wrongRequiredFieldTypes_returnsNull', 0, () => {
      // port 字符串 "53317" 不直通（R1「port 非数字」）；null port 亦拒
      expect(deviceInfoFromJson('{"alias":"a","fingerprint":"f","port":"53317"}')).assertNull();
      expect(deviceInfoFromJson('{"alias":"a","fingerprint":"f","port":null}')).assertNull();
      // alias/fingerprint 非字符串拒
      expect(deviceInfoFromJson('{"alias":123,"fingerprint":"f","port":53317}')).assertNull();
      expect(deviceInfoFromJson('{"alias":"a","fingerprint":456,"port":53317}')).assertNull();
    });

    it('isOwnAnnouncement_caseInsensitive', 0, () => {
      const info: DeviceInfo = makeOwnDeviceInfo('ABCD1234', 'model', true, 'alias', 53317);
      expect(isOwnAnnouncement(info, 'abcd1234')).assertTrue();
      expect(isOwnAnnouncement(info, ' abcd1234 ')).assertTrue();
      expect(isOwnAnnouncement(info, 'ffff9999')).assertFalse();
    });

    it('encodeUtf8_roundtrip', 0, () => {
      const text: string = 'AirLane 空航局域网互传 · mixed 中英混排 123';
      const bytes: Uint8Array = encodeUtf8(text);
      expect(decodeUtf8(bytes)).assertEqual(text);
      expect(encodeUtf8('A').length).assertEqual(1);
      expect(encodeUtf8('中').length).assertEqual(3);
      // 已知字节向量：'中' = E4 B8 AD（RFC 3629 三字节形态）
      const zh: Uint8Array = encodeUtf8('中');
      expect(zh[0]).assertEqual(0xE4);
      expect(zh[1]).assertEqual(0xB8);
      expect(zh[2]).assertEqual(0xAD);
      // 边界码点：U+07FF 两字节 / U+0800 三字节 / U+FFFF 三字节 / U+10000 四字节
      expect(encodeUtf8(String.fromCharCode(0x07FF)).length).assertEqual(2);
      expect(encodeUtf8(String.fromCharCode(0x0800)).length).assertEqual(3);
      expect(encodeUtf8(String.fromCharCode(0xFFFF)).length).assertEqual(3);
      expect(encodeUtf8(String.fromCodePoint(0x10000)).length).assertEqual(4);
      // 补充平面（UTF-16 代理对）：emoji 往返全等
      const emoji: string = 'AirLane 🚀✈️ 互传';
      expect(decodeUtf8(encodeUtf8(emoji))).assertEqual(emoji);
      expect(encodeUtf8('🚀').length).assertEqual(4);
      // 孤立代理项按 U+FFFD 替换（WHATWG TextEncoder 口径）
      const lone: Uint8Array = encodeUtf8(String.fromCharCode(0xD800));
      expect(lone.length).assertEqual(3);
      expect(lone[0]).assertEqual(0xEF);
      expect(lone[1]).assertEqual(0xBF);
      expect(lone[2]).assertEqual(0xBD);
      // 非法首字节容错：0xFF → U+FFFD，不崩
      expect(decodeUtf8(new Uint8Array([0xFF]))).assertEqual(String.fromCharCode(0xFFFD));
      // 空串/空数组往返
      expect(encodeUtf8('').length).assertEqual(0);
      expect(decodeUtf8(new Uint8Array(0))).assertEqual('');
    });
  });
}
