import { describe, it, expect } from '@ohos/hypium';
import { HttpRequestParts, parseHttpRequest, buildHttpResponse, V2_API_PREFIX,
  uploadRequestRoute, cancelRequestRoute, contentLengthAcceptable, HTTP_BODY_LIMIT_BYTES,
  isInfoRequestPath, registerPayloadRejectStatus, errorTextOf } from '../main/ets/netstack/HttpWire';
import { encodeUtf8 } from '../main/ets/core/Text';

/**
 * HttpWire 单测：HTTP/1.1 线格式解析/构造纯函数——请求行+小写键 headers+
 * Content-Length 定长 body 完整性（不足返回 null 等更多分片）、无 Content-Length
 * 视 body 空；响应 Content-Length=utf8 字节数（中文 body）+恒 Connection: close；
 * upload/cancel 查询参数路由解析（缺参 null）。
 */
export default function httpWireTest() {
  describe('HttpWireTest', () => {
    it('parseHttpRequest_complete', 0, () => {
      // GET 无 body：头区终结即完整
      const get: HttpRequestParts | null =
        parseHttpRequest('GET /api/localsend/v2/info HTTP/1.1\r\nHost: h:53317\r\n\r\n');
      expect(get === null).assertFalse();
      if (get !== null) {
        expect(get.method).assertEqual('GET');
        expect(get.path).assertEqual('/api/localsend/v2/info');
        expect(get.headers['host']).assertEqual('h:53317');
        expect(get.body).assertEqual('');
      }
      // POST 带 Content-Length 满足：method/path/小写键 headers/body 正确
      const body: string = '{"a":1}';
      const post: HttpRequestParts | null = parseHttpRequest(
        'POST /api/localsend/v2/register HTTP/1.1\r\nContent-Type: application/json\r\n' +
        'Content-Length: ' + encodeUtf8(body).length + '\r\n\r\n' + body);
      expect(post === null).assertFalse();
      if (post !== null) {
        expect(post.method).assertEqual('POST');
        expect(post.path).assertEqual('/api/localsend/v2/register');
        expect(post.headers['content-type']).assertEqual('application/json');
        expect(post.headers['content-length']).assertEqual('' + encodeUtf8(body).length);
        expect(post.body).assertEqual(body);
      }
    });

    it('parseHttpRequest_partialReturnsNull', 0, () => {
      // 只有请求行无头区终结→null
      expect(parseHttpRequest('GET /info HTTP/1.1\r\nHost: h')).assertNull();
      // 头区终结但 body 不足 Content-Length→null（等待更多分片）
      expect(parseHttpRequest('POST /upload HTTP/1.1\r\nContent-Length: 10\r\n\r\nshort')).assertNull();
    });

    it('parseHttpRequest_noContentLengthEmptyBody', 0, () => {
      // POST 无 Content-Length→body 空（头区终结即完整）
      const parts: HttpRequestParts | null = parseHttpRequest('POST /cancel HTTP/1.1\r\nHost: h\r\n\r\n');
      expect(parts === null).assertFalse();
      if (parts !== null) {
        expect(parts.body).assertEqual('');
      }
    });

    it('buildHttpResponse_shape', 0, () => {
      // 中文 body：Content-Length=utf8 字节数（非字符串长度），恒 Connection: close
      const resp: string = buildHttpResponse(200, 'application/json', '中文');
      expect(resp.startsWith('HTTP/1.1 200 OK\r\n')).assertTrue();
      expect(resp).assertContain('Content-Type: application/json\r\n');
      expect(resp).assertContain('Content-Length: ' + encodeUtf8('中文').length + '\r\n');
      expect(resp).assertContain('Connection: close\r\n');
      expect(resp.endsWith('\r\n\r\n中文')).assertTrue();
      // 空 body（204）：Content-Length: 0
      const noContent: string = buildHttpResponse(204, 'text/plain; charset=utf-8', '');
      expect(noContent.startsWith('HTTP/1.1 204 No Content\r\n')).assertTrue();
      expect(noContent).assertContain('Content-Length: 0\r\n');
      expect(noContent).assertContain('Connection: close\r\n');
    });

    it('uploadRequestRoute_parsesAndValidates', 0, () => {
      const route = uploadRequestRoute(V2_API_PREFIX + 'upload?sessionId=s1&fileId=f1&token=t1');
      expect(route === null).assertFalse();
      if (route !== null) {
        expect(route.sessionId).assertEqual('s1');
        expect(route.fileId).assertEqual('f1');
        expect(route.token).assertEqual('t1');
      }
      // 缺 token→null
      expect(uploadRequestRoute(V2_API_PREFIX + 'upload?sessionId=s1&fileId=f1')).assertNull();
      // 缺 sessionId→null
      expect(uploadRequestRoute(V2_API_PREFIX + 'upload?fileId=f1&token=t1')).assertNull();
    });

    it('cancelRequestRoute_parses', 0, () => {
      expect(cancelRequestRoute(V2_API_PREFIX + 'cancel?sessionId=s1')).assertEqual('s1');
      // 无参→null
      expect(cancelRequestRoute(V2_API_PREFIX + 'cancel')).assertNull();
    });

    it('contentLengthAcceptable_matrix', 0, () => {
      // 合法：0/正常值/恰等于上限
      expect(contentLengthAcceptable(0)).assertTrue();
      expect(contentLengthAcceptable(100)).assertTrue();
      expect(contentLengthAcceptable(HTTP_BODY_LIMIT_BYTES)).assertTrue();
      // 非法：超上限/负数/NaN/Infinity→拒（400 断，防 NaN 挂死与无限 body）
      expect(contentLengthAcceptable(HTTP_BODY_LIMIT_BYTES + 1)).assertFalse();
      expect(contentLengthAcceptable(-1)).assertFalse();
      expect(contentLengthAcceptable(NaN)).assertFalse();
      expect(contentLengthAcceptable(Infinity)).assertFalse();
    });

    it('isInfoRequestPath_prefixMatchToleratesQuery', 0, () => {
      // GET /info 前缀匹配：带 query 的旧发现路由不 404
      expect(isInfoRequestPath(V2_API_PREFIX + 'info')).assertTrue();
      expect(isInfoRequestPath(V2_API_PREFIX + 'info?sessionId=s1')).assertTrue();
      expect(isInfoRequestPath(V2_API_PREFIX + 'register')).assertFalse();
    });

    it('registerPayloadRejectStatus_gate', 0, () => {
      // payload 身份闸：非空自述指纹→过闸（大小写形态均放行，身份取 payload 自述）
      expect(registerPayloadRejectStatus('A9025B2E6592230A59E22457EF15881574BD93614C31CCA69CADE8D794935391'))
        .assertEqual(0);
      expect(registerPayloadRejectStatus('a9025b2e6592230a59e22457ef15881574bd93614c31cca69cade8d794935391'))
        .assertEqual(0);
      expect(registerPayloadRejectStatus('preview-mobile')).assertEqual(0);
      // 空/纯空白 fail-closed→403（防把缺失当吻合）
      expect(registerPayloadRejectStatus('')).assertEqual(403);
      expect(registerPayloadRejectStatus('  ')).assertEqual(403);
    });

    it('errorTextOf_fallbackChain', 0, () => {
      // message 优先直出
      expect(errorTextOf(new Error('boom'))).assertEqual('boom');
      // 裸 Error（无 message 无 code）JSON 串化空对象 {}→补 name 兜底（错误类型
      // 名不丢），不再输出无信息量的 '{}'
      expect(errorTextOf(new Error(''))).assertEqual('Error');
    });
  });
}
