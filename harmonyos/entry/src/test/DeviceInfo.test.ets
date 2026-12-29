import { describe, it, expect } from '@ohos/hypium';
import { DeviceInfo, deviceInfoFromJson, deviceInfoToJson, isOwnAnnouncement,
  makeOwnDeviceInfo, registerResponseFromJson, replyExpectedFingerprint } from '../main/ets/core/discovery/DeviceInfo';
import { PeerRegistry } from '../main/ets/core/discovery/PeerRegistry';
import { fingerprintsMatch } from '../main/ets/core/identity/Fingerprint';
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

    it('replyExpectedFingerprint_announceSelfDeclarationNotAddressLookup', 0, () => {
      // 同地址多记录碰撞场景：陈旧记录首插、真实对端 announce 后插——
      // 钉扎期望取 announce 自述，地址反查会命中陈旧指纹致正确证书误判失配
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      const stale: DeviceInfo = makeOwnDeviceInfo(
        'aaf74d0f00000000000000000000000000000000000000000000000000000000', 'TestModel', false, 'echo', 53317);
      const admin: DeviceInfo = makeOwnDeviceInfo(
        'A9025B2E6592230A59E22457EF15881574BD93614C31CCA69CADE8D794935391', 'TestModel', true, 'Admin', 53318);
      registry.upsert(stale, '192.168.123.67');
      registry.upsert(admin, '192.168.123.67');
      // 地址反查首匹配=陈旧记录（碰撞现实，钉住回归场景）
      expect(registry.snapshot()[0].info.fingerprint).assertEqual(stale.fingerprint);
      // 直传取 announce 自述，不受设备表状态影响
      expect(replyExpectedFingerprint(admin)).assertEqual(admin.fingerprint);
      expect(fingerprintsMatch(replyExpectedFingerprint(admin), admin.fingerprint.toLowerCase())).assertTrue();
      expect(fingerprintsMatch(replyExpectedFingerprint(admin), stale.fingerprint)).assertFalse();
      // 空指纹 fail-closed：空自述经 fingerprintsMatch 恒失配
      const empty: DeviceInfo = makeOwnDeviceInfo('', 'TestModel', true, 'alias', 53317);
      expect(replyExpectedFingerprint(empty)).assertEqual('');
      expect(fingerprintsMatch(replyExpectedFingerprint(empty), admin.fingerprint)).assertFalse();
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

    it('registerResponse_portAbsent_fallbackConnectionPort', 0, () => {
      // Win/LocalSend register 响应省略 port（macOS 母本 RegisterDto port 可选）——
      // 以连接端口兜底，alias/fingerprint 必需，其余可选字段缺省
      const winBody: string = '{"alias":"Admin","version":"2.2","deviceModel":"YOGA14",' +
        '"deviceType":"desktop","fingerprint":"A9025B2E6592230A59E22457EF15881574BD93614C31CCA69CADE8D794935391",' +
        '"download":false}';
      const parsed: DeviceInfo | null = registerResponseFromJson(winBody, 53318);
      expect(parsed === null).assertFalse();
      if (parsed === null) {
        return;
      }
      expect(parsed.alias).assertEqual('Admin');
      expect(parsed.fingerprint).assertEqual('A9025B2E6592230A59E22457EF15881574BD93614C31CCA69CADE8D794935391');
      expect(parsed.port).assertEqual(53318);
      expect(parsed.deviceModel).assertEqual('YOGA14');
      expect(parsed.deviceType).assertEqual('desktop');
      expect(parsed.protocol).assertEqual('https');
      expect(parsed.download).assertFalse();
      // 最小载荷：仅 alias/fingerprint，port 兜底＋可选字段全缺省
      const minimal: DeviceInfo | null = registerResponseFromJson('{"alias":"a","fingerprint":"f"}', 53319);
      expect(minimal === null).assertFalse();
      if (minimal === null) {
        return;
      }
      expect(minimal.port).assertEqual(53319);
      expect(minimal.version).assertEqual('');
      expect(minimal.deviceModel).assertEqual('');
      expect(minimal.protocol).assertEqual('https');
    });

    it('registerResponse_portPresent_precedenceOverFallback', 0, () => {
      // 响应携 port 则以响应为准（连接端口兜底仅缺省时生效）
      const parsed: DeviceInfo | null = registerResponseFromJson(
        '{"alias":"a","fingerprint":"f","port":53317}', 53318);
      expect(parsed === null).assertFalse();
      if (parsed === null) {
        return;
      }
      expect(parsed.port).assertEqual(53317);
    });

    it('registerResponse_portWrongType_failClosed', 0, () => {
      // port 存在但非有限数字（字符串/null/NaN）fail-closed，不静默兜底
      expect(registerResponseFromJson('{"alias":"a","fingerprint":"f","port":"53317"}', 53318)).assertNull();
      expect(registerResponseFromJson('{"alias":"a","fingerprint":"f","port":null}', 53318)).assertNull();
    });

    it('registerResponse_missingRequiredOrBadPayload_null', 0, () => {
      // alias/fingerprint 必需；坏 JSON/非对象载荷 null（同组播守卫）
      expect(registerResponseFromJson('{"fingerprint":"f"}', 53318)).assertNull();
      expect(registerResponseFromJson('{"alias":"a"}', 53318)).assertNull();
      expect(registerResponseFromJson('{"alias":123,"fingerprint":"f"}', 53318)).assertNull();
      expect(registerResponseFromJson('not-json{', 53318)).assertNull();
      expect(registerResponseFromJson('null', 53318)).assertNull();
      expect(registerResponseFromJson('[]', 53318)).assertNull();
      expect(registerResponseFromJson('123', 53318)).assertNull();
    });

    it('announceParse_portStillRequired_regression', 0, () => {
      // 组播 announce 解析严格态不变：port 缺省仍 null（噪声防护 R1），
      // register 响应 port 可选不波及组播路径
      expect(deviceInfoFromJson('{"alias":"a","fingerprint":"f"}')).assertNull();
      const ok: DeviceInfo | null = deviceInfoFromJson('{"alias":"a","fingerprint":"f","port":53317}');
      expect(ok === null).assertFalse();
    });
  });
}
