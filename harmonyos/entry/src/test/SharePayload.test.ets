import { describe, it, expect } from '@ohos/hypium';
import { shareClassify, shareExtractFromWant, shareHandoffEligible, SharePayload, SharePayloadKind,
  SHARE_KEY_STREAM, SHARE_KEY_TEXT, SHARE_MIME_TEXT } from '../main/ets/share/SharePayload';

/**
 * 系统分享载荷判定纯函数单测：三载荷分流（文本/单uri/多uri/空）+
 * 经典 sendData 隐式 Want 直解（stream 数组/单串/非串过滤、text 键、
 * want.uri 补入去重、text/plain 回退）+空载荷回链资格判定。
 * 纯函数零 kit 依赖，本地单测直跑。
 */
export default function sharePayloadTest() {
  describe('SharePayloadTest', () => {
    it('classify_empty', 0, () => {
      const payload: SharePayload = shareClassify('', []);
      expect(payload.kind).assertEqual(SharePayloadKind.EMPTY);
    });

    it('classify_textOnly', 0, () => {
      const payload: SharePayload = shareClassify('hello', []);
      expect(payload.kind).assertEqual(SharePayloadKind.TEXT);
      expect(payload.text).assertEqual('hello');
      expect(payload.uris.length).assertEqual(0);
    });

    it('classify_singleUri', 0, () => {
      const payload: SharePayload = shareClassify('', ['file://a.txt']);
      expect(payload.kind).assertEqual(SharePayloadKind.SINGLE_URI);
      expect(payload.uris.length).assertEqual(1);
    });

    it('classify_multiUri', 0, () => {
      const payload: SharePayload = shareClassify('', ['file://a.txt', 'file://b.txt']);
      expect(payload.kind).assertEqual(SharePayloadKind.MULTI_URI);
      expect(payload.uris.length).assertEqual(2);
    });

    it('classify_uriTakesPrecedenceOverText', 0, () => {
      const single: SharePayload = shareClassify('hello', ['file://a.txt']);
      expect(single.kind).assertEqual(SharePayloadKind.SINGLE_URI);
      const multi: SharePayload = shareClassify('hello', ['file://a.txt', 'file://b.txt']);
      expect(multi.kind).assertEqual(SharePayloadKind.MULTI_URI);
    });

    it('extract_streamArray_multiUri', 0, () => {
      const params: Record<string, Object> = {};
      const uris: string[] = ['file://a.txt', 'file://b.txt'];
      params[SHARE_KEY_STREAM] = uris;
      const payload: SharePayload = shareExtractFromWant(params, '', '');
      expect(payload.kind).assertEqual(SharePayloadKind.MULTI_URI);
      expect(payload.uris.length).assertEqual(2);
    });

    it('extract_streamArraySingle_singleUri', 0, () => {
      const params: Record<string, Object> = {};
      const uris: string[] = ['file://a.txt'];
      params[SHARE_KEY_STREAM] = uris;
      const payload: SharePayload = shareExtractFromWant(params, '', '');
      expect(payload.kind).assertEqual(SharePayloadKind.SINGLE_URI);
    });

    it('extract_streamSingleString_singleUri', 0, () => {
      const params: Record<string, Object> = {};
      params[SHARE_KEY_STREAM] = 'file://a.txt';
      const payload: SharePayload = shareExtractFromWant(params, '', '');
      expect(payload.kind).assertEqual(SharePayloadKind.SINGLE_URI);
      expect(payload.uris[0]).assertEqual('file://a.txt');
    });

    it('extract_textKey_text', 0, () => {
      const params: Record<string, Object> = {};
      params[SHARE_KEY_TEXT] = 'shared text';
      const payload: SharePayload = shareExtractFromWant(params, '', '');
      expect(payload.kind).assertEqual(SharePayloadKind.TEXT);
      expect(payload.text).assertEqual('shared text');
    });

    it('extract_wantUriNonText_singleUri', 0, () => {
      const payload: SharePayload = shareExtractFromWant(undefined, 'file://pic.png', 'image/png');
      expect(payload.kind).assertEqual(SharePayloadKind.SINGLE_URI);
      expect(payload.uris[0]).assertEqual('file://pic.png');
    });

    it('extract_wantUriTextPlain_fallbackText', 0, () => {
      const payload: SharePayload = shareExtractFromWant(undefined, 'plain text body', SHARE_MIME_TEXT);
      expect(payload.kind).assertEqual(SharePayloadKind.TEXT);
      expect(payload.text).assertEqual('plain text body');
    });

    it('extract_emptyParams_empty', 0, () => {
      const payload: SharePayload = shareExtractFromWant(undefined, '', '');
      expect(payload.kind).assertEqual(SharePayloadKind.EMPTY);
    });

    it('extract_streamFiltersNonStringAndEmpty', 0, () => {
      const params: Record<string, Object> = {};
      const mixed: Object[] = ['file://a.txt', 42, '', 'file://b.txt'];
      params[SHARE_KEY_STREAM] = mixed;
      const payload: SharePayload = shareExtractFromWant(params, '', '');
      expect(payload.kind).assertEqual(SharePayloadKind.MULTI_URI);
      expect(payload.uris.length).assertEqual(2);
      expect(payload.uris[0]).assertEqual('file://a.txt');
      expect(payload.uris[1]).assertEqual('file://b.txt');
    });

    it('extract_wantUriDedupAgainstStream', 0, () => {
      const params: Record<string, Object> = {};
      const uris: string[] = ['file://a.txt'];
      params[SHARE_KEY_STREAM] = uris;
      const payload: SharePayload = shareExtractFromWant(params, 'file://a.txt', 'text/plain');
      // want.uri 与 stream 重复不去重叠加；type=text/plain 不再补 uri
      expect(payload.kind).assertEqual(SharePayloadKind.SINGLE_URI);
      expect(payload.uris.length).assertEqual(1);
    });

    it('shareHandoffEligible_emptyRejected', 0, () => {
      // 空载荷不进 S04 回链；其余三形全过
      expect(shareHandoffEligible(shareClassify('', []))).assertFalse();
      expect(shareHandoffEligible(shareClassify('hello', []))).assertTrue();
      expect(shareHandoffEligible(shareClassify('', ['file://a.txt']))).assertTrue();
      expect(shareHandoffEligible(shareClassify('', ['file://a.txt', 'file://b.txt']))).assertTrue();
    });
  });
}