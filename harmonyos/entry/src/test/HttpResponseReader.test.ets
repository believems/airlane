import { describe, it, expect } from '@ohos/hypium';
import { HttpResponseReader } from '../main/ets/netstack/HttpResponseReader';
import { encodeUtf8 } from '../main/ets/core/Text';

/** 字符串→UTF-8 字节（测试构造响应原文）。 */
function bytes(text: string): Uint8Array {
  return encodeUtf8(text);
}

/** 字节序拼接。 */
function join(parts: Uint8Array[]): Uint8Array {
  let total: number = 0;
  for (const p of parts) {
    total += p.length;
  }
  const out: Uint8Array = new Uint8Array(total);
  let off: number = 0;
  for (const p of parts) {
    out.set(p, off);
    off += p.length;
  }
  return out;
}

/** chunked 框体构造：body 字节按 chunkSize 切块（hex size CRLF data CRLF）＋终止符 0CRLFCRLF。 */
function chunkedBody(body: Uint8Array, chunkSize: number): Uint8Array {
  const parts: Uint8Array[] = [];
  let pos: number = 0;
  while (pos < body.length) {
    const take: number = Math.min(chunkSize, body.length - pos);
    parts.push(bytes(`${take.toString(16)}\r\n`));
    parts.push(body.subarray(pos, pos + take));
    parts.push(bytes('\r\n'));
    pos += take;
  }
  parts.push(bytes('0\r\n\r\n'));
  return join(parts);
}

const CHUNKED_HEADERS: string =
  'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n';

/**
 * HttpResponseReader 单测：出站响应增量读取（字节累积＋每连接 ChunkedState＋
 * complete 后整块一次解码）。CL 定长／chunked 终止符判完／跨包多 chunk／逐字节／
 * chunk-ext／空体／malformed fail-closed／无框头齐即完／跨包多字节 UTF-8 分裂无损
 * （消逐包 decodeUtf8 隐患）／register 大 body 非 ASCII／状态码解析。
 */
export default function httpResponseReaderTest() {
  describe('HttpResponseReaderTest', () => {
    it('clResponse_completeWhenBodyFull', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = '{"sessionId":"s1","files":{"f1":"t1"}}';
      const resp: string = `HTTP/1.1 200 OK\r\nContent-Length: ${encodeUtf8(body).length}\r\n\r\n${body}`;
      reader.append(bytes(resp));
      expect(reader.isComplete()).assertTrue();
      expect(reader.isMalformed()).assertFalse();
      expect(reader.statusCode()).assertEqual(200);
      expect(reader.bodyText()).assertEqual(body);
    });

    it('clResponse_incompleteUntilBodyFull', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = '{"a":1}';
      const full: Uint8Array = bytes(`HTTP/1.1 200 OK\r\nContent-Length: ${encodeUtf8(body).length}\r\n\r\n${body}`);
      reader.append(full.subarray(0, full.length - 2));
      expect(reader.isComplete()).assertFalse();
      reader.append(full.subarray(full.length - 2));
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });

    it('chunkedResponse_completeAtTerminator', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = '{"sessionId":"probe-session","files":{"file-1":"probe-token"}}';
      const resp: Uint8Array = join([bytes(CHUNKED_HEADERS), chunkedBody(encodeUtf8(body), 1000)]);
      reader.append(resp);
      expect(reader.isComplete()).assertTrue();
      expect(reader.isMalformed()).assertFalse();
      expect(reader.statusCode()).assertEqual(200);
      expect(reader.bodyText()).assertEqual(body);
    });

    it('chunkedResponse_crossPacket', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = '{"sessionId":"s","files":{"f":"t"}}';
      const resp: Uint8Array = join([bytes(CHUNKED_HEADERS), chunkedBody(encodeUtf8(body), 7)]);
      // 逐 5 字节喂入（跨 chunk 边界＋跨头体边界）
      for (let i: number = 0; i < resp.length; i += 5) {
        reader.append(resp.subarray(i, Math.min(i + 5, resp.length)));
      }
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });

    it('chunkedResponse_byteByByte', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = 'hello';
      const resp: Uint8Array = join([bytes(CHUNKED_HEADERS), chunkedBody(encodeUtf8(body), 2)]);
      for (let i: number = 0; i < resp.length; i += 1) {
        reader.append(resp.subarray(i, i + 1));
      }
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });

    it('chunkedResponse_multiChunkReassembly', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = 'abcdefghijklmnopqrstuvwxyz0123456789';
      const resp: Uint8Array = join([bytes(CHUNKED_HEADERS), chunkedBody(encodeUtf8(body), 4)]);
      reader.append(resp);
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });

    it('chunkedResponse_chunkExtensionIgnored', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = '{"k":"v"}';
      const size: string = encodeUtf8(body).length.toString(16);
      const framed: string = `${size};ext=1\r\n${body}\r\n0\r\n\r\n`;
      reader.append(join([bytes(CHUNKED_HEADERS), bytes(framed)]));
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });

    it('chunkedResponse_emptyBody', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      reader.append(join([bytes(CHUNKED_HEADERS), bytes('0\r\n\r\n')]));
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual('');
    });

    it('chunkedResponse_malformedFailClosed', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      reader.append(join([bytes(CHUNKED_HEADERS), bytes('ZZ\r\nbad\r\n0\r\n\r\n')]));
      expect(reader.isMalformed()).assertTrue();
      expect(reader.isComplete()).assertTrue();
    });

    it('noFraming_completeAfterHeaders', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      reader.append(bytes('HTTP/1.1 204 No Content\r\nServer: x\r\n\r\n'));
      expect(reader.isComplete()).assertTrue();
      expect(reader.statusCode()).assertEqual(204);
      expect(reader.bodyText()).assertEqual('');
    });

    it('headersPartial_notComplete', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      reader.append(bytes('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n'));
      expect(reader.isComplete()).assertFalse();
      expect(reader.statusCode()).assertEqual(0);
    });

    it('crossPacketUtf8_chineseAliasLossless', 0, () => {
      // register 响应中文 alias 多字节 UTF-8 跨包分裂（complete 后整块一次解码无损）
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = '{"alias":"我的鸿蒙设备","fingerprint":"abc","deviceModel":"phone"}';
      const bodyBytes: Uint8Array = encodeUtf8(body);
      const resp: Uint8Array = join([bytes(CHUNKED_HEADERS), chunkedBody(bodyBytes, 1000)]);
      // 逐字节喂入——中文字符（3 字节）必然跨包分裂
      for (let i: number = 0; i < resp.length; i += 1) {
        reader.append(resp.subarray(i, i + 1));
      }
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });

    it('crossPacketUtf8_splitMidCharacter', 0, () => {
      // 显式在中文字符中间切包（「设」3 字节 E8 AE BE 拆两包）
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = '设备';
      const bodyBytes: Uint8Array = encodeUtf8(body);
      const framed: Uint8Array = chunkedBody(bodyBytes, 1000);
      const headers: Uint8Array = bytes(CHUNKED_HEADERS);
      reader.append(headers);
      // chunked 框「6\r\n」+ body 首字节（E8）一包，余字节下一包
      const sizeLine: Uint8Array = bytes('6\r\n');
      reader.append(sizeLine);
      reader.append(bodyBytes.subarray(0, 1));
      reader.append(bodyBytes.subarray(1));
      reader.append(bytes('\r\n0\r\n\r\n'));
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });

    it('registerLargeBody_nonAscii', 0, () => {
      const reader: HttpResponseReader = new HttpResponseReader();
      let alias: string = '';
      for (let i: number = 0; i < 500; i += 1) {
        alias += '鸿蒙设备';
      }
      const body: string = `{"alias":"${alias}","fingerprint":"fp"}`;
      const resp: Uint8Array = join([bytes(CHUNKED_HEADERS), chunkedBody(encodeUtf8(body), 64)]);
      for (let i: number = 0; i < resp.length; i += 37) {
        reader.append(resp.subarray(i, Math.min(i + 37, resp.length)));
      }
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });

    it('statusCode_403AndInvalid', 0, () => {
      const r403: HttpResponseReader = new HttpResponseReader();
      r403.append(bytes('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n'));
      expect(r403.statusCode()).assertEqual(403);
      const rBad: HttpResponseReader = new HttpResponseReader();
      rBad.append(bytes('GARBAGE\r\n\r\n'));
      expect(rBad.statusCode()).assertEqual(0);
    });

    it('clResponse_chunkedPriorityOverCL', 0, () => {
      // TE:chunked 与 CL 共存→chunked 优先（CL 忽略，防 smuggling）
      const reader: HttpResponseReader = new HttpResponseReader();
      const body: string = '{"x":1}';
      const headers: string =
        'HTTP/1.1 200 OK\r\nContent-Length: 999\r\nTransfer-Encoding: chunked\r\n\r\n';
      reader.append(join([bytes(headers), chunkedBody(encodeUtf8(body), 1000)]));
      expect(reader.isComplete()).assertTrue();
      expect(reader.bodyText()).assertEqual(body);
    });
  });
}