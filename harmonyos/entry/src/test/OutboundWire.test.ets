import { describe, it, expect } from '@ohos/hypium';
import { candidateOutboundPorts, prepareUploadPath,
  shouldDisconnectOnFingerprintMismatch, streamUploadBody } from '../main/ets/netstack/TlsOutboundClient';
import { buildHttpRequest, V2_API_PREFIX } from '../main/ets/netstack/HttpWire';
import { encodeUtf8 } from '../main/ets/core/Text';

/**
 * 出站线格式单测：端口候选权威序（advertised 先去重保序）、prepare-upload
 * 路径 ?pin= 拼装（null 裸路径/保留字符 encodeURIComponent）、E2 指纹失配断连
 * 单档（false→true 必断开，无容忍档）、请求构造（POST 带 body Content-Length=
 * utf8 字节数；GET 无 body 不带 Content-Type/Length）。PIN 一律占位串。
 */
export default function outboundWireTest() {
  describe('OutboundWireTest', () => {
    it('candidateOutboundPorts_advertisedFirst', 0, () => {
      // advertised=53318→[53318,53317,53319]（advertised 权威先去重保序）
      const a: number[] = candidateOutboundPorts(53318);
      expect(a.length).assertEqual(3);
      expect(a[0]).assertEqual(53318);
      expect(a[1]).assertEqual(53317);
      expect(a[2]).assertEqual(53319);
      // advertised=53317→[53317,53318,53319]
      const b: number[] = candidateOutboundPorts(53317);
      expect(b.length).assertEqual(3);
      expect(b[0]).assertEqual(53317);
      expect(b[1]).assertEqual(53318);
      expect(b[2]).assertEqual(53319);
    });

    it('prepareUploadPath_pinAppended', 0, () => {
      // null→裸路径
      expect(prepareUploadPath(null)).assertEqual(V2_API_PREFIX + 'prepare-upload');
      // 占位 pin→?pin=pin-stub
      expect(prepareUploadPath('pin-stub')).assertEqual(V2_API_PREFIX + 'prepare-upload?pin=pin-stub');
      // 含保留字符→encodeURIComponent
      expect(prepareUploadPath('a b&c=d')).assertEqual(V2_API_PREFIX + 'prepare-upload?pin=' + encodeURIComponent('a b&c=d'));
    });

    it('shouldDisconnectOnFingerprintMismatch_singleLane', 0, () => {
      // E2 单档：失配必断开（true），匹配不断（false）——无容忍档
      expect(shouldDisconnectOnFingerprintMismatch(false)).assertTrue();
      expect(shouldDisconnectOnFingerprintMismatch(true)).assertFalse();
    });

    it('buildHttpRequest_shape', 0, () => {
      // POST 带 body：请求行+Host+Content-Type+Content-Length=utf8 字节数+Connection: close
      const post: string = buildHttpRequest('POST', 'h', 53317, V2_API_PREFIX + 'register', 'application/json', '中文');
      expect(post.startsWith('POST ' + V2_API_PREFIX + 'register HTTP/1.1\r\n')).assertTrue();
      expect(post).assertContain('Host: h:53317\r\n');
      expect(post).assertContain('Content-Type: application/json\r\n');
      expect(post).assertContain('Content-Length: ' + encodeUtf8('中文').length + '\r\n');
      expect(post).assertContain('Connection: close\r\n');
      expect(post.endsWith('\r\n\r\n中文')).assertTrue();
      // GET 无 body：无 Content-Type/Length 头
      const get: string = buildHttpRequest('GET', 'h', 53317, V2_API_PREFIX + 'info', '', '');
      expect(get.startsWith('GET ' + V2_API_PREFIX + 'info HTTP/1.1\r\n')).assertTrue();
      expect(get).assertContain('Host: h:53317\r\n');
      expect(get).assertContain('Connection: close\r\n');
      expect(get.includes('Content-Type')).assertFalse();
      expect(get.includes('Content-Length')).assertFalse();
    });

    it('streamUploadBody_sequentialChunks', 0, async () => {
      // 逐块读+送：offset 递进、末块取余长，总送出字节=文件大小（不全量读入拼接）
      const data: Uint8Array = new Uint8Array([10, 20, 30, 40, 50]);
      const reads: string[] = [];
      const sent: number[] = [];
      await streamUploadBody(5, 2,
        (offset: number, length: number): Promise<ArrayBuffer> => {
          reads.push(`${offset}:${length}`);
          return Promise.resolve(data.buffer.slice(offset, offset + length));
        },
        (chunk: ArrayBuffer): Promise<void> => {
          sent.push(chunk.byteLength);
          return Promise.resolve();
        });
      expect(reads.length).assertEqual(3);
      expect(reads[0]).assertEqual('0:2');
      expect(reads[1]).assertEqual('2:2');
      expect(reads[2]).assertEqual('4:1');
      expect(sent.length).assertEqual(3);
      expect(sent[0] + sent[1] + sent[2]).assertEqual(5);
    });

    it('streamUploadBody_zeroSizeNoIO', 0, async () => {
      let reads: number = 0;
      let sends: number = 0;
      await streamUploadBody(0, 2,
        (offset: number, length: number): Promise<ArrayBuffer> => {
          reads += 1;
          return Promise.resolve(new ArrayBuffer(0));
        },
        (chunk: ArrayBuffer): Promise<void> => {
          sends += 1;
          return Promise.resolve();
        });
      expect(reads).assertEqual(0);
      expect(sends).assertEqual(0);
    });

    it('streamUploadBody_shortReadThrows', 0, async () => {
      // 短读（offset 未达 size 即 EOF）→抛错防死循环
      let threw: boolean = false;
      try {
        await streamUploadBody(5, 2,
          (offset: number, length: number): Promise<ArrayBuffer> => Promise.resolve(new ArrayBuffer(0)),
          (chunk: ArrayBuffer): Promise<void> => Promise.resolve());
      } catch (err) {
        threw = true;
      }
      expect(threw).assertTrue();
    });

    it('streamUploadBody_readErrorPropagates', 0, async () => {
      let threw: boolean = false;
      try {
        await streamUploadBody(5, 2,
          (offset: number, length: number): Promise<ArrayBuffer> => Promise.reject(new Error('io fail')),
          (chunk: ArrayBuffer): Promise<void> => Promise.resolve());
      } catch (err) {
        threw = true;
        expect((err as Error).message).assertEqual('io fail');
      }
      expect(threw).assertTrue();
    });
  });
}
