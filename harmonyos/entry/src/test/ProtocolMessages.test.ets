import { describe, it, expect } from '@ohos/hypium';
import { DeviceInfo, makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';
import { FileMetadata, FileMetadataTimes, PrepareUploadRequest, PrepareUploadResponse,
  makeFileMetadata, prepareUploadRequestToJson, parsePrepareUploadRequest,
  prepareUploadResponseToJson, parsePrepareUploadResponse, generateToken,
  acceptedFileIds } from '../main/ets/core/transfer/ProtocolMessages';

/**
 * ProtocolMessages 单测：prepare-upload 请求/响应线形态编解码——
 * null 可选字段不出 wire（官方线形态）、files 为 fileId 键控映射
 * （protocol.md §prepare-upload）、部分接收 token 子集提取（R2）、
 * 坏 JSON/缺必需字段容错 null、UUID v4 token 形态（随机源参数化）。
 */
export default function protocolMessagesTest() {
  describe('ProtocolMessagesTest', () => {
    it('roundtrip_fullRequest', 0, () => {
      const info: DeviceInfo = makeOwnDeviceInfo('abcd1234', 'ALN-AL00', true, 'AirLane-Test', 53317);
      const times: FileMetadataTimes = { modified: '2021-01-01T12:34:56Z', accessed: '2021-01-02T08:00:00Z' };
      const full: FileMetadata = {
        id: 'f1',
        fileName: 'photo.jpg',
        size: 123456,
        fileType: 'image/jpeg',
        sha256: 'aabbccdd',
        preview: 'data:image/jpeg;base64,AAAA',
        metadata: times
      };
      const bare: FileMetadata = makeFileMetadata('f2', '文档.txt', 42, 'others', null, null);
      // makeFileMetadata：可选字段缺 null
      expect(bare.sha256).assertNull();
      expect(bare.preview).assertNull();
      expect(bare.metadata).assertNull();
      expect(bare.id).assertEqual('f2');
      expect(bare.fileName).assertEqual('文档.txt');
      expect(bare.size).assertEqual(42);
      expect(bare.fileType).assertEqual('others');

      const req: PrepareUploadRequest = { info: info, files: [full, bare] };
      const wire: string = prepareUploadRequestToJson(req);
      // files 为 fileId 键控映射（protocol.md「files 映射」，macOS 母本同形态）
      expect(wire).assertContain('"f1":{');
      expect(wire).assertContain('"f2":{');
      const parsed: PrepareUploadRequest | null = parsePrepareUploadRequest(wire);
      expect(parsed === null).assertFalse();
      if (parsed === null) {
        return;
      }
      expect(parsed.info.alias).assertEqual('AirLane-Test');
      expect(parsed.info.fingerprint).assertEqual('abcd1234');
      expect(parsed.info.port).assertEqual(53317);
      expect(parsed.files.length).assertEqual(2);
      const parsedFull: FileMetadata = parsed.files[0];
      expect(parsedFull.id).assertEqual('f1');
      expect(parsedFull.fileName).assertEqual('photo.jpg');
      expect(parsedFull.size).assertEqual(123456);
      expect(parsedFull.fileType).assertEqual('image/jpeg');
      expect(parsedFull.sha256).assertEqual('aabbccdd');
      expect(parsedFull.preview).assertEqual('data:image/jpeg;base64,AAAA');
      expect(parsedFull.metadata === null).assertFalse();
      if (parsedFull.metadata !== null) {
        expect(parsedFull.metadata.modified).assertEqual('2021-01-01T12:34:56Z');
        expect(parsedFull.metadata.accessed).assertEqual('2021-01-02T08:00:00Z');
      }
      const parsedBare: FileMetadata = parsed.files[1];
      expect(parsedBare.id).assertEqual('f2');
      expect(parsedBare.sha256).assertNull();
      expect(parsedBare.preview).assertNull();
      expect(parsedBare.metadata).assertNull();
      // 再序列化稳定（往返全等）
      expect(prepareUploadRequestToJson(parsed)).assertEqual(wire);

      // null 可选字段不出 wire：全 null 请求的序列化串不含三键名
      const nullsReq: PrepareUploadRequest = { info: info, files: [bare] };
      const nullsWire: string = prepareUploadRequestToJson(nullsReq);
      expect(nullsWire.includes('"sha256"')).assertFalse();
      expect(nullsWire.includes('"preview"')).assertFalse();
      expect(nullsWire.includes('"metadata"')).assertFalse();
      // 非 null 时字段在场
      expect(wire).assertContain('"sha256":"aabbccdd"');
      expect(wire).assertContain('"metadata":{');
    });

    it('metadata_iso8601NullableFields', 0, () => {
      // 官方规范钉值：modified/accessed 为可空 ISO 8601 字符串，部分在场各自独立
      const info: DeviceInfo = makeOwnDeviceInfo('abcd1234', 'ALN-AL00', false, 'AirLane-Test', 53317);
      const times: FileMetadataTimes = { modified: '2021-01-01T12:34:56Z', accessed: null };
      const partial: FileMetadata = {
        id: 'f1', fileName: 'a.txt', size: 1, fileType: 'others',
        sha256: null, preview: null, metadata: times
      };
      const req: PrepareUploadRequest = { info: info, files: [partial] };
      const wire: string = prepareUploadRequestToJson(req);
      // accessed null 不出 wire，modified 在场（ISO 8601 字符串原样）
      expect(wire).assertContain('"modified":"2021-01-01T12:34:56Z"');
      expect(wire.includes('"accessed"')).assertFalse();
      const parsed: PrepareUploadRequest | null = parsePrepareUploadRequest(wire);
      expect(parsed === null).assertFalse();
      if (parsed === null) {
        return;
      }
      const meta: FileMetadataTimes | null = parsed.files[0].metadata;
      expect(meta === null).assertFalse();
      if (meta !== null) {
        expect(meta.modified).assertEqual('2021-01-01T12:34:56Z');
        expect(meta.accessed).assertNull();
      }
      // 往返稳定
      expect(prepareUploadRequestToJson(parsed)).assertEqual(wire);
    });

    it('roundtrip_partialAcceptResponse', 0, () => {
      // 部分接收（R2）：3 文件请求只回 2 个 token，发送侧只对有 token 的文件发起 upload
      const files: Record<string, string> = { 'f1': 'token-1', 'f3': 'token-3' };
      const resp: PrepareUploadResponse = { sessionId: 'session-1', files: files };
      const wire: string = prepareUploadResponseToJson(resp);
      const parsed: PrepareUploadResponse | null = parsePrepareUploadResponse(wire);
      expect(parsed === null).assertFalse();
      if (parsed === null) {
        return;
      }
      expect(parsed.sessionId).assertEqual('session-1');
      const accepted: string[] = acceptedFileIds(parsed);
      expect(accepted.length).assertEqual(2);
      expect(accepted[0]).assertEqual('f1');
      expect(accepted[1]).assertEqual('f3');
      expect(parsed.files['f1']).assertEqual('token-1');
      expect(parsed.files['f3']).assertEqual('token-3');
      expect(parsed.files['f2'] === undefined).assertTrue();
    });

    it('emptyFilesResponse_parses', 0, () => {
      // files 空对象=协议解析容错边界（403 全拒不走此路径）
      const parsed: PrepareUploadResponse | null = parsePrepareUploadResponse('{"sessionId":"s-1","files":{}}');
      expect(parsed === null).assertFalse();
      if (parsed === null) {
        return;
      }
      expect(parsed.sessionId).assertEqual('s-1');
      expect(acceptedFileIds(parsed).length).assertEqual(0);
    });

    it('badJson_returnsNull', 0, () => {
      expect(parsePrepareUploadRequest('not-json{')).assertNull();
      expect(parsePrepareUploadRequest('')).assertNull();
      expect(parsePrepareUploadRequest('null')).assertNull();
      expect(parsePrepareUploadResponse('not-json{')).assertNull();
      expect(parsePrepareUploadResponse('')).assertNull();
      expect(parsePrepareUploadResponse('null')).assertNull();
      // 缺 info / 缺 files → null
      expect(parsePrepareUploadRequest('{"files":{}}')).assertNull();
      expect(parsePrepareUploadRequest('{"info":{"alias":"a","fingerprint":"f","port":53317}}')).assertNull();
      // 响应缺 sessionId / 缺 files → null
      expect(parsePrepareUploadResponse('{"files":{}}')).assertNull();
      expect(parsePrepareUploadResponse('{"sessionId":"s-1"}')).assertNull();
    });

    it('missingMandatoryFileField_returnsNull', 0, () => {
      const infoPart: string = '"info":{"alias":"a","fingerprint":"f","port":53317},';
      // 缺 size 一例（必需字段判缺即整包 null）
      expect(parsePrepareUploadRequest('{' + infoPart +
        '"files":{"f1":{"id":"f1","fileName":"a.txt","fileType":"others"}}}')).assertNull();
      // 其余必需字段缺判同口径
      expect(parsePrepareUploadRequest('{' + infoPart +
        '"files":{"f1":{"fileName":"a.txt","size":1,"fileType":"others"}}}')).assertNull();
      expect(parsePrepareUploadRequest('{' + infoPart +
        '"files":{"f1":{"id":"f1","size":1,"fileType":"others"}}}')).assertNull();
      expect(parsePrepareUploadRequest('{' + infoPart +
        '"files":{"f1":{"id":"f1","fileName":"a.txt","size":1}}}')).assertNull();
      // 可选字段缺省 null 不拒包
      const ok: PrepareUploadRequest | null = parsePrepareUploadRequest('{' + infoPart +
        '"files":{"f1":{"id":"f1","fileName":"a.txt","size":1,"fileType":"others"}}}');
      expect(ok === null).assertFalse();
      if (ok !== null) {
        expect(ok.files.length).assertEqual(1);
        expect(ok.files[0].sha256).assertNull();
        expect(ok.files[0].preview).assertNull();
        expect(ok.files[0].metadata).assertNull();
      }
    });

    it('generateToken_shapeAndUniqueness', 0, () => {
      // 确定性假源：恒 0 → 全 0 基底 + 版本位 '4' + variant 位 '8'
      const zeroToken: string = generateToken((): number => 0);
      expect(zeroToken).assertEqual('00000000-0000-4000-8000-000000000000');
      // 确定性假源：递增序列 → UUID v4 形态（8-4-4-4-12，第 13 hex 位 '4'，第 17 hex 位 [89ab]）
      let seed: number = 0;
      const fakeSource = (): number => {
        seed = (seed + 1) % 97;
        return seed / 97;
      };
      const token: string = generateToken(fakeSource);
      expect(token.length).assertEqual(36);
      expect(token.charAt(8)).assertEqual('-');
      expect(token.charAt(13)).assertEqual('-');
      expect(token.charAt(14)).assertEqual('4');
      expect(token.charAt(18)).assertEqual('-');
      expect(token.charAt(23)).assertEqual('-');
      expect('89ab'.includes(token.charAt(19))).assertTrue();
      const shape: RegExp = new RegExp('^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      expect(shape.test(token)).assertTrue();
      // 默认随机源 100 次无重复
      const seen: Set<string> = new Set();
      for (let i = 0; i < 100; i++) {
        const fresh: string = generateToken();
        expect(shape.test(fresh)).assertTrue();
        seen.add(fresh);
      }
      expect(seen.size).assertEqual(100);
    });

    it('metadataBothNull_omitsWholeKey', 0, () => {
      // modified/accessed 全 null→省略整个 metadata 键（不出 "metadata":{}）
      const times: FileMetadataTimes = { modified: null, accessed: null };
      const file: FileMetadata = {
        id: 'f1', fileName: 'a.txt', size: 10, fileType: 'others',
        sha256: null, preview: null, metadata: times
      };
      const req: PrepareUploadRequest = {
        info: makeOwnDeviceInfo('abcd1234', 'ALN-AL00', false, 'AirLane-Test', 53317),
        files: [file]
      };
      const json: string = prepareUploadRequestToJson(req);
      expect(json.includes('"metadata"')).assertFalse();
    });

    it('metadataPartial_keepsPresentFieldOnly', 0, () => {
      // 仅 modified 在场→metadata 块只含 modified（accessed null 不出 wire）
      const times: FileMetadataTimes = { modified: '2021-01-01T12:34:56Z', accessed: null };
      const file: FileMetadata = {
        id: 'f1', fileName: 'a.txt', size: 10, fileType: 'others',
        sha256: null, preview: null, metadata: times
      };
      const req: PrepareUploadRequest = {
        info: makeOwnDeviceInfo('abcd1234', 'ALN-AL00', false, 'AirLane-Test', 53317),
        files: [file]
      };
      const json: string = prepareUploadRequestToJson(req);
      expect(json.includes('"metadata"')).assertTrue();
      expect(json.includes('"modified"')).assertTrue();
      expect(json.includes('"accessed"')).assertFalse();
    });
  });
}