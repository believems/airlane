import { describe, it, expect } from '@ohos/hypium';
import { parseChunkSize, transferEncodingIsChunked, resolveBodyFraming, createChunkedState,
  feedChunked, ChunkedState, ChunkedFeedResult } from '../main/ets/netstack/ChunkedFraming';
import { encodeUtf8, decodeUtf8 } from '../main/ets/core/Text';

/**
 * ChunkedFraming 单测：RFC 7230 §4.1 chunked 增量解码纯函数——chunk-size 16 进制
 * 解析（大小写/前导零/;ext/非法/溢出）、TE:chunked 判定、CL 共存优先序（chunked
 * 优先 CL 忽略防 smuggling）、feedChunked 合法单/多块收拢、终止符 0\r\n\r\n 正确
 * 消费（不当独立请求线）、跨包分块（size 行/data/data-CRLF/trailer 各相续接）、
 * malformed fail-closed（非法 hex/缺 CRLF/超上限）、trailer 头忽略、done 幂等。
 */
export default function chunkedFramingTest() {
  describe('ChunkedFramingTest', () => {
    // ---- parseChunkSize ----
    it('parseChunkSize_hex', 0, () => {
      expect(parseChunkSize('a')).assertEqual(10);
      expect(parseChunkSize('FF')).assertEqual(255);
      expect(parseChunkSize('ff')).assertEqual(255);
      expect(parseChunkSize('0')).assertEqual(0);
      expect(parseChunkSize('0003')).assertEqual(3);
      expect(parseChunkSize('10')).assertEqual(16);
    });
    it('parseChunkSize_ext_and_trim', 0, () => {
      expect(parseChunkSize('10;ext=val')).assertEqual(16);
      expect(parseChunkSize('5;name=value;flag')).assertEqual(5);
      expect(parseChunkSize('  5  ')).assertEqual(5);
    });
    it('parseChunkSize_malformed', 0, () => {
      expect(parseChunkSize('')).assertEqual(-1);
      expect(parseChunkSize('xyz')).assertEqual(-1);
      expect(parseChunkSize('1g')).assertEqual(-1);
      expect(parseChunkSize(';ext')).assertEqual(-1);
      expect(parseChunkSize('FFFFFFFFFFFFFFFFF')).assertEqual(-1);
    });

    // ---- transferEncodingIsChunked ----
    it('transferEncodingIsChunked_cases', 0, () => {
      expect(transferEncodingIsChunked('chunked')).assertTrue();
      expect(transferEncodingIsChunked(' Chunked ')).assertTrue();
      expect(transferEncodingIsChunked('gzip, chunked')).assertTrue();
      expect(transferEncodingIsChunked('gzip')).assertFalse();
      expect(transferEncodingIsChunked('')).assertFalse();
      expect(transferEncodingIsChunked('chunkedx')).assertFalse();
    });

    // ---- resolveBodyFraming（CL 共存优先序）----
    it('resolveBodyFraming_chunked_priority', 0, () => {
      const both = resolveBodyFraming(true, 100);
      expect(both.useChunked).assertTrue();
      expect(both.contentLength).assertEqual(-1);
      const clOnly = resolveBodyFraming(false, 100);
      expect(clOnly.useChunked).assertFalse();
      expect(clOnly.contentLength).assertEqual(100);
      const none = resolveBodyFraming(false, -1);
      expect(none.useChunked).assertFalse();
      expect(none.contentLength).assertEqual(-1);
    });

    // ---- feedChunked 合法收拢 ----
    it('feedChunked_single_chunk', 0, () => {
      const state: ChunkedState = createChunkedState();
      const input: Uint8Array = encodeUtf8('5\r\nhello\r\n0\r\n\r\n');
      const result: ChunkedFeedResult = feedChunked(state, input, 1024);
      expect(result.status).assertEqual('complete');
      expect(decodeUtf8(result.produced)).assertEqual('hello');
      expect(result.consumed).assertEqual(input.length);
    });
    it('feedChunked_multi_chunk', 0, () => {
      const state: ChunkedState = createChunkedState();
      const input: Uint8Array = encodeUtf8('5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n');
      const result: ChunkedFeedResult = feedChunked(state, input, 1024);
      expect(result.status).assertEqual('complete');
      expect(decodeUtf8(result.produced)).assertEqual('hello world');
      expect(result.consumed).assertEqual(input.length);
    });
    it('feedChunked_empty_body', 0, () => {
      const state: ChunkedState = createChunkedState();
      const input: Uint8Array = encodeUtf8('0\r\n\r\n');
      const result: ChunkedFeedResult = feedChunked(state, input, 1024);
      expect(result.status).assertEqual('complete');
      expect(result.produced.length).assertEqual(0);
      expect(result.consumed).assertEqual(input.length);
    });
    it('feedChunked_terminator_fully_consumed', 0, () => {
      // 终止符 0\r\n\r\n 归 body 一部分消费，无残留字节（不当独立请求线）
      const state: ChunkedState = createChunkedState();
      const input: Uint8Array = encodeUtf8('3\r\nabc\r\n0\r\n\r\n');
      const result: ChunkedFeedResult = feedChunked(state, input, 1024);
      expect(result.status).assertEqual('complete');
      expect(result.consumed).assertEqual(input.length);
      expect(state.decodedTotal).assertEqual(3);
    });
    it('feedChunked_uppercase_and_leading_zero_size', 0, () => {
      const state: ChunkedState = createChunkedState();
      const input: Uint8Array = encodeUtf8('000A\r\n0123456789\r\n0\r\n\r\n');
      const result: ChunkedFeedResult = feedChunked(state, input, 1024);
      expect(result.status).assertEqual('complete');
      expect(decodeUtf8(result.produced)).assertEqual('0123456789');
    });
    it('feedChunked_chunk_ext_ignored', 0, () => {
      const state: ChunkedState = createChunkedState();
      const input: Uint8Array = encodeUtf8('5;name=val\r\nhello\r\n0;last\r\n\r\n');
      const result: ChunkedFeedResult = feedChunked(state, input, 1024);
      expect(result.status).assertEqual('complete');
      expect(decodeUtf8(result.produced)).assertEqual('hello');
    });
    it('feedChunked_trailer_headers_ignored', 0, () => {
      const state: ChunkedState = createChunkedState();
      const input: Uint8Array = encodeUtf8('5\r\nhello\r\n0\r\nX-Trailer: v\r\n\r\n');
      const result: ChunkedFeedResult = feedChunked(state, input, 1024);
      expect(result.status).assertEqual('complete');
      expect(decodeUtf8(result.produced)).assertEqual('hello');
      expect(result.consumed).assertEqual(input.length);
    });

    // ---- 跨包分块 ----
    it('feedChunked_cross_packet_data', 0, () => {
      const state: ChunkedState = createChunkedState();
      const r1: ChunkedFeedResult = feedChunked(state, encodeUtf8('5\r\nhel'), 1024);
      expect(r1.status).assertEqual('need-more');
      expect(decodeUtf8(r1.produced)).assertEqual('hel');
      const r2: ChunkedFeedResult = feedChunked(state, encodeUtf8('lo\r\n0\r\n\r\n'), 1024);
      expect(r2.status).assertEqual('complete');
      expect(decodeUtf8(r2.produced)).assertEqual('lo');
    });
    it('feedChunked_cross_packet_size_line', 0, () => {
      const state: ChunkedState = createChunkedState();
      const r1: ChunkedFeedResult = feedChunked(state, encodeUtf8('5'), 1024);
      expect(r1.status).assertEqual('need-more');
      expect(r1.produced.length).assertEqual(0);
      const r2: ChunkedFeedResult = feedChunked(state, encodeUtf8('\r\nhello\r\n0\r\n\r\n'), 1024);
      expect(r2.status).assertEqual('complete');
      expect(decodeUtf8(r2.produced)).assertEqual('hello');
    });
    it('feedChunked_cross_packet_data_crlf', 0, () => {
      const state: ChunkedState = createChunkedState();
      const r1: ChunkedFeedResult = feedChunked(state, encodeUtf8('5\r\nhello\r'), 1024);
      expect(r1.status).assertEqual('need-more');
      const r2: ChunkedFeedResult = feedChunked(state, encodeUtf8('\n0\r\n\r\n'), 1024);
      expect(r2.status).assertEqual('complete');
      expect(decodeUtf8(r2.produced)).assertEqual('');
    });
    it('feedChunked_cross_packet_trailer', 0, () => {
      const state: ChunkedState = createChunkedState();
      const r1: ChunkedFeedResult = feedChunked(state, encodeUtf8('5\r\nhello\r\n0\r\n'), 1024);
      expect(r1.status).assertEqual('need-more');
      const r2: ChunkedFeedResult = feedChunked(state, encodeUtf8('\r\n'), 1024);
      expect(r2.status).assertEqual('complete');
    });
    it('feedChunked_byte_by_byte', 0, () => {
      const state: ChunkedState = createChunkedState();
      const input: Uint8Array = encodeUtf8('5\r\nhello\r\n0\r\n\r\n');
      let decoded: string = '';
      let last: string = '';
      for (let i = 0; i < input.length; i++) {
        const r: ChunkedFeedResult = feedChunked(state, input.subarray(i, i + 1), 1024);
        decoded += decodeUtf8(r.produced);
        last = r.status;
        expect(r.consumed).assertEqual(1);
      }
      expect(last).assertEqual('complete');
      expect(decoded).assertEqual('hello');
    });

    // ---- malformed fail-closed ----
    it('feedChunked_malformed_invalid_hex', 0, () => {
      const state: ChunkedState = createChunkedState();
      const result: ChunkedFeedResult = feedChunked(state, encodeUtf8('xyz\r\nhello\r\n0\r\n\r\n'), 1024);
      expect(result.status).assertEqual('malformed');
    });
    it('feedChunked_malformed_missing_data_crlf', 0, () => {
      const state: ChunkedState = createChunkedState();
      const result: ChunkedFeedResult = feedChunked(state, encodeUtf8('5\r\nhelloXX'), 1024);
      expect(result.status).assertEqual('malformed');
    });
    it('feedChunked_malformed_wrong_crlf', 0, () => {
      const state: ChunkedState = createChunkedState();
      const result: ChunkedFeedResult = feedChunked(state, encodeUtf8('5\r\nhello\rX0\r\n\r\n'), 1024);
      expect(result.status).assertEqual('malformed');
    });
    it('feedChunked_limit_guard', 0, () => {
      const state: ChunkedState = createChunkedState();
      const result: ChunkedFeedResult = feedChunked(state, encodeUtf8('5\r\nhello\r\n0\r\n\r\n'), 3);
      expect(result.status).assertEqual('malformed');
    });

    // ---- done 幂等 ----
    it('feedChunked_done_idempotent', 0, () => {
      const state: ChunkedState = createChunkedState();
      feedChunked(state, encodeUtf8('0\r\n\r\n'), 1024);
      const again: ChunkedFeedResult = feedChunked(state, encodeUtf8('5\r\nhello\r\n'), 1024);
      expect(again.status).assertEqual('complete');
      expect(again.consumed).assertEqual(0);
      expect(again.produced.length).assertEqual(0);
    });
  });
}