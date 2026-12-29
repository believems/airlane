import { describe, it, expect } from '@ohos/hypium';
import { candidateOutboundPorts, prepareUploadPath, prepareUploadStatusLane,
  uploadPath, cancelPath, uploadStatusLane, closeSettleDecision, errorSettleDecision,
  shouldDisconnectOnFingerprintMismatch, streamUploadBody,
  PREPARE_UPLOAD_RESPONSE_TIMEOUT_MS } from '../main/ets/netstack/TlsOutboundClient';
import { INCOMING_DECISION_TIMEOUT_SECS } from '../main/ets/core/session/RetrySpec';
import { buildHttpRequest, V2_API_PREFIX } from '../main/ets/netstack/HttpWire';
import { PrepareUploadResponse, parsePrepareUploadResponse, acceptedFileIds,
  generateToken } from '../main/ets/core/transfer/ProtocolMessages';
import { encodeUtf8 } from '../main/ets/core/Text';

/**
 * 出站线格式单测：端口候选权威序（advertised 先去重保序）、prepare-upload
 * 路径 ?pin= 拼装（null 裸路径/保留字符 encodeURIComponent）、upload/cancel
 * 路径远端会话 ID 权威（本地/远端相异回归＋响应同源 fileId/token）、upload
 * 响应 2xx 成功档（接收方落盘回 200 不误判）、close/error 事件序 settle 决策
 * （close 先于 message 候宽限窗、收拢后迟到错误不掩成功）、E2 指纹失配断连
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

    it('prepareUploadStatusLane_204ShortCircuitSuccess', 0, () => {
      // 剪贴板文本短路完成档：204→short_circuit_success（成功不上传，对齐
      // 母本 V2HttpClient 204→null；语义仅限 prepare-upload 端点）
      expect(prepareUploadStatusLane(204)).assertEqual('short_circuit_success');
    });

    it('prepareUploadStatusLane_200NormalUploadChain', 0, () => {
      // 正常上传链档：200→upload（续走 parse＋逐文件 upload）
      expect(prepareUploadStatusLane(200)).assertEqual('upload');
    });

    it('prepareUploadStatusLane_failureLanes', 0, () => {
      // 401/403 各归其档；非 200 非 204 一律 server_error 仍败（不放行）
      expect(prepareUploadStatusLane(401)).assertEqual('unauthorized');
      expect(prepareUploadStatusLane(403)).assertEqual('declined');
      expect(prepareUploadStatusLane(500)).assertEqual('server_error');
      expect(prepareUploadStatusLane(201)).assertEqual('server_error');
      expect(prepareUploadStatusLane(302)).assertEqual('server_error');
      expect(prepareUploadStatusLane(0)).assertEqual('server_error');
    });

    it('uploadCancelPath_remoteSessionIdAuthority', 0, () => {
      // 会话 ID 权威＝接收方 prepare-upload 回传的远端会话 ID，非发送方本地
      // 会话 ID（接收方按远端 ID 建会话表，本地 ID 查无→404）——本地/远端相异
      // 回归：URL 必携远端 ID，绝不混入本地 ID
      const remoteId: string = '46ae3c6da36b423a968f5dc9fbe94c2e';
      const localId: string = 'local-session-7';
      const up: string = uploadPath(remoteId, 'file-1', 'tok-abc');
      expect(up).assertEqual(V2_API_PREFIX + 'upload?sessionId=' + remoteId + '&fileId=file-1&token=tok-abc');
      expect(up.includes(localId)).assertFalse();
      const cp: string = cancelPath(remoteId);
      expect(cp).assertEqual(V2_API_PREFIX + 'cancel?sessionId=' + remoteId);
      expect(cp.includes(localId)).assertFalse();
    });

    it('uploadPath_reservedCharsEncoded', 0, () => {
      // sessionId/fileId/token 保留字符 encodeURIComponent（token 含 &/= 不破参）
      const up: string = uploadPath('s id', 'f&1', 't=ok');
      expect(up).assertContain('sessionId=' + encodeURIComponent('s id'));
      expect(up).assertContain('fileId=' + encodeURIComponent('f&1'));
      expect(up).assertContain('token=' + encodeURIComponent('t=ok'));
    });

    it('uploadCancelPath_sourceFromPrepareResponse', 0, () => {
      // 响应同源全链：接收方 200 响应携远端会话 ID（≠发送方本地会话 ID）→
      // 解析→acceptedFileIds 取键、token 取 files[fileId]→upload/cancel URL
      // 必携远端 ID（接收方会话表按远端 ID 键控，本地 ID 查无→404）
      const localId: string = generateToken((): number => 0.5);
      const wire: string = '{"sessionId":"remote-9f3","files":{"f1":"tok-1","f2":"tok-2"}}';
      const resp: PrepareUploadResponse | null = parsePrepareUploadResponse(wire);
      expect(resp === null).assertFalse();
      if (resp !== null) {
        expect(resp.sessionId === localId).assertFalse();
        const ids: string[] = acceptedFileIds(resp);
        expect(ids.length).assertEqual(2);
        const up: string = uploadPath(resp.sessionId, ids[0], resp.files[ids[0]]);
        expect(up).assertEqual(V2_API_PREFIX + 'upload?sessionId=remote-9f3&fileId=f1&token=tok-1');
        expect(up.includes(localId)).assertFalse();
        const cp: string = cancelPath(resp.sessionId);
        expect(cp).assertEqual(V2_API_PREFIX + 'cancel?sessionId=remote-9f3');
        expect(cp.includes(localId)).assertFalse();
      }
      // 204 短路完成档不回退：非 upload 档→不建会话表项，upload/cancel 不参与
      expect(prepareUploadStatusLane(204) === 'upload').assertFalse();
    });

    it('uploadStatusLane_2xxSuccess', 0, () => {
      // 接收方落盘成功回 200（Win LocalSendNode 落盘终态／macOS
      // finishStagedUpload），204 空体成功同档——2xx 全区间成功（母本
      // FileSender 200..<300／V2HttpClient EnsureSuccessStatusCode 同口径），
      // 200 落盘成功不得误判 server_error
      expect(uploadStatusLane(200)).assertEqual('');
      expect(uploadStatusLane(204)).assertEqual('');
      expect(uploadStatusLane(201)).assertEqual('');
      expect(uploadStatusLane(299)).assertEqual('');
    });

    it('uploadStatusLane_failureLanes', 0, () => {
      // 401/403 各归其档；非 2xx 一律 server_error（含 404 会话查无、
      // 409 槽位冲突、422 校验失败、429 限流、302/0 非法档）
      expect(uploadStatusLane(401)).assertEqual('unauthorized');
      expect(uploadStatusLane(403)).assertEqual('declined');
      expect(uploadStatusLane(400)).assertEqual('server_error');
      expect(uploadStatusLane(404)).assertEqual('server_error');
      expect(uploadStatusLane(409)).assertEqual('server_error');
      expect(uploadStatusLane(422)).assertEqual('server_error');
      expect(uploadStatusLane(429)).assertEqual('server_error');
      expect(uploadStatusLane(500)).assertEqual('server_error');
      expect(uploadStatusLane(302)).assertEqual('server_error');
      expect(uploadStatusLane(199)).assertEqual('server_error');
      expect(uploadStatusLane(300)).assertEqual('server_error');
      expect(uploadStatusLane(0)).assertEqual('server_error');
    });

    it('closeSettleDecision_graceWhenIncomplete', 0, () => {
      // close 先于 message 的事件序防护：响应未收拢→grace 候宽限窗（在途字节
      // 送达即提前 settle），已收拢→immediate 立即 settle。close 即 settle 会把
      // 已发响应误判「未收到响应」假败（connection_lost 实证回归）
      expect(closeSettleDecision(false)).assertEqual('grace');
      expect(closeSettleDecision(true)).assertEqual('immediate');
    });

    it('errorSettleDecision_salvageWhenComplete', 0, () => {
      // 响应已收拢后迟到的 socket 错误不掩成功（salvage）；未收拢才 reject
      expect(errorSettleDecision(true)).assertEqual('salvage');
      expect(errorSettleDecision(false)).assertEqual('reject');
    });

    it('prepareUploadResponseTimeout_exceedsReceiverDecisionWindow', 0, () => {
      // prepare-upload 响应被接收方人工接受决策持留（决策窗 60s，期满自动拒绝才回
      // 响应）——发送方响应超时须跨过整个决策窗，否则先于接收方决策超时假败
      expect(PREPARE_UPLOAD_RESPONSE_TIMEOUT_MS > INCOMING_DECISION_TIMEOUT_SECS * 1000).assertTrue();
    });
  });
}
