import { describe, it, expect } from '@ohos/hypium';
import { RouteSecurityInputs, routePrepareUploadSecurity, PreparedResponse, buildPrepareUploadResponse,
  uploadTokenValid, HTTP_BODY_LIMIT_BYTES, awaitFingerprintFailClosed, buildRegisterResponse } from '../main/ets/netstack/HttpWire';
import { AuthorizationDecision, AuthorizationResult, AcceptedFile } from '../main/ets/policy/IncomingTransferHandler';
import { PrepareUploadRequest, makeFileMetadata, parsePrepareUploadResponse } from '../main/ets/core/transfer/ProtocolMessages';
import { DeviceInfo, makeOwnDeviceInfo, deviceInfoToJson } from '../main/ets/core/discovery/DeviceInfo';
import { fingerprintsMatch } from '../main/ets/core/identity/Fingerprint';
import { inboundRejectStatus } from '../main/ets/core/security/ReceiverPinGate';

/**
 * prepare-upload 路由判定单测：安全门判序（body 超限/解析失败 400 → 指纹 403
 * 先于 PIN 401 → 0 放行交门卫）；响应构造（REJECT/空接受集 403、全收/部分收 200
 * 子集 token——空接受集全拒依据 macOS 母本 allowed=false→403 口径）；
 * upload token 闸矩阵（会话在+文件在接受集+token 匹配）。
 */
function validRequest(): PrepareUploadRequest {
  const req: PrepareUploadRequest = {
    info: makeOwnDeviceInfo('abcd1234', 'ALN-AL00', false, 'AirLane-Test', 53317),
    files: [makeFileMetadata('f1', 'a.txt', 10, 'others', null, null)]
  };
  return req;
}

export default function prepareUploadRoutingTest() {
  describe('PrepareUploadRoutingTest', () => {
    it('routePrepareUploadSecurity_ordering403First', 0, () => {
      // 指纹不符 + PIN 错→403（403 先于 401，此时不看 pinOk）
      const inputs: RouteSecurityInputs = {
        fingerprintMatches: false, pinOk: false, parsedRequest: validRequest(), bodyBytes: 100
      };
      expect(routePrepareUploadSecurity(inputs)).assertEqual(403);
      // 指纹不符 + PIN 对→仍 403
      const pinOkInputs: RouteSecurityInputs = {
        fingerprintMatches: false, pinOk: true, parsedRequest: validRequest(), bodyBytes: 100
      };
      expect(routePrepareUploadSecurity(pinOkInputs)).assertEqual(403);
    });

    it('401WhenPinWrong', 0, () => {
      // 指纹符 + PIN 错→401
      const inputs: RouteSecurityInputs = {
        fingerprintMatches: true, pinOk: false, parsedRequest: validRequest(), bodyBytes: 100
      };
      expect(routePrepareUploadSecurity(inputs)).assertEqual(401);
      // 指纹符 + PIN 对→0 放行交门卫
      const pass: RouteSecurityInputs = {
        fingerprintMatches: true, pinOk: true, parsedRequest: validRequest(), bodyBytes: 100
      };
      expect(routePrepareUploadSecurity(pass)).assertEqual(0);
    });

    it('badBody400', 0, () => {
      // 解析失败（parsedRequest null）→400
      const inputs: RouteSecurityInputs = {
        fingerprintMatches: true, pinOk: true, parsedRequest: null, bodyBytes: 100
      };
      expect(routePrepareUploadSecurity(inputs)).assertEqual(400);
    });

    it('bodyOverLimit400', 0, () => {
      // body 超 1GiB→400（状态码族无 413，族内归 400）
      const inputs: RouteSecurityInputs = {
        fingerprintMatches: true, pinOk: true, parsedRequest: validRequest(),
        bodyBytes: HTTP_BODY_LIMIT_BYTES + 1
      };
      expect(routePrepareUploadSecurity(inputs)).assertEqual(400);
      // 恰等于上限不算超限→放行
      const atLimit: RouteSecurityInputs = {
        fingerprintMatches: true, pinOk: true, parsedRequest: validRequest(),
        bodyBytes: HTTP_BODY_LIMIT_BYTES
      };
      expect(routePrepareUploadSecurity(atLimit)).assertEqual(0);
    });

    it('fingerprintPending_prepareUploadWaitsForResolve', 0, async () => {
      // 受控 Promise 复现竞态：指纹未就绪时 prepare-upload 安全判定挂起，
      // 待证书指纹 resolve 后按真实指纹判序（合法指纹不再误 403）
      let resolveFp: (value: string) => void = (): void => {};
      const pending: Promise<string> = new Promise<string>((resolve: (value: string) => void): void => {
        resolveFp = resolve;
      });
      let settled: boolean = false;
      let resolved: string = '';
      const waiting: Promise<void> = awaitFingerprintFailClosed(pending, 5000).then((fp: string): void => {
        resolved = fp;
        settled = true;
      });
      // 让出事件循环：指纹未 resolve 前等待不落地（挂起）
      await new Promise<void>((r: () => void): void => { setTimeout(r, 20); });
      expect(settled).assertFalse();
      resolveFp('abcd1234');
      await waiting;
      expect(settled).assertTrue();
      expect(resolved).assertEqual('abcd1234');
      // resolve 后指纹匹配（trim+lowercase 容错）→判序放行交门卫
      const inputs: RouteSecurityInputs = {
        fingerprintMatches: fingerprintsMatch(resolved, 'ABCD1234'),
        pinOk: true, parsedRequest: validRequest(), bodyBytes: 100
      };
      expect(routePrepareUploadSecurity(inputs)).assertEqual(0);
    });

    it('fingerprintTimeout_failClosedEmpty403', 0, async () => {
      // 指纹提取超时→置空（fail-closed 方向不变）→恒 403
      const never: Promise<string> = new Promise<string>((): void => {});
      const fp: string = await awaitFingerprintFailClosed(never, 20);
      expect(fp).assertEqual('');
      const inputs: RouteSecurityInputs = {
        fingerprintMatches: fingerprintsMatch(fp, 'abcd1234'),
        pinOk: true, parsedRequest: validRequest(), bodyBytes: 100
      };
      expect(routePrepareUploadSecurity(inputs)).assertEqual(403);
    });

    it('fingerprintRejection_failClosedEmpty', 0, async () => {
      // 取证书失败（Promise reject）→置空，不上抛（安全面降级显式归 403）
      const rejected: Promise<string> = Promise.reject(new Error('cert unavailable'));
      const fp: string = await awaitFingerprintFailClosed(rejected, 5000);
      expect(fp).assertEqual('');
    });

    it('buildPrepareUploadResponse_rejectForbidden403', 0, () => {
      // REJECT→403 空体（macOS 母本 allowed=false→finishDeclined+403 拒收口径）
      const reject: AuthorizationResult = { decision: AuthorizationDecision.REJECT, acceptedFiles: [] };
      const resp: PreparedResponse = buildPrepareUploadResponse(reject, 's1');
      expect(resp.statusCode).assertEqual(403);
      expect(resp.body).assertEqual('');
    });

    it('emptyAcceptedSetTreatedAsReject403', 0, () => {
      // ACCEPT_PARTIAL 但 acceptedFiles 空集→视同全拒 403（非 200+空 files）
      const emptyPartial: AuthorizationResult = { decision: AuthorizationDecision.ACCEPT_PARTIAL, acceptedFiles: [] };
      const resp: PreparedResponse = buildPrepareUploadResponse(emptyPartial, 's1');
      expect(resp.statusCode).assertEqual(403);
      expect(resp.body).assertEqual('');
    });

    it('accepted200', 0, () => {
      // ACCEPT 全收→200 + sessionId + 全 token 映射
      const accepted: AcceptedFile[] = [
        { fileId: 'f1', token: 'token-1' },
        { fileId: 'f2', token: 'token-2' }
      ];
      const result: AuthorizationResult = { decision: AuthorizationDecision.ACCEPT, acceptedFiles: accepted };
      const resp: PreparedResponse = buildPrepareUploadResponse(result, 'session-1');
      expect(resp.statusCode).assertEqual(200);
      const parsed = parsePrepareUploadResponse(resp.body);
      expect(parsed === null).assertFalse();
      if (parsed !== null) {
        expect(parsed.sessionId).assertEqual('session-1');
        expect(parsed.files['f1']).assertEqual('token-1');
        expect(parsed.files['f2']).assertEqual('token-2');
      }
    });

    it('partialAccept200subsetTokens', 0, () => {
      // ACCEPT_PARTIAL 子集→200 只含子集 token（部分接收语义）
      const subset: AcceptedFile[] = [{ fileId: 'f1', token: 'token-1' }];
      const result: AuthorizationResult = { decision: AuthorizationDecision.ACCEPT_PARTIAL, acceptedFiles: subset };
      const resp: PreparedResponse = buildPrepareUploadResponse(result, 'session-1');
      expect(resp.statusCode).assertEqual(200);
      const parsed = parsePrepareUploadResponse(resp.body);
      expect(parsed === null).assertFalse();
      if (parsed !== null) {
        expect(parsed.files['f1']).assertEqual('token-1');
        expect(parsed.files['f2'] === undefined).assertTrue();
      }
    });

    it('uploadTokenValid_matrix', 0, () => {
      const sessionTokens: Map<string, string> = new Map();
      sessionTokens.set('f1', 't1');
      sessionTokens.set('f2', 't2');
      const activeTokens: Map<string, Map<string, string>> = new Map();
      activeTokens.set('s1', sessionTokens);
      // 会话在 + 文件在接受集 + token 对→true
      expect(uploadTokenValid('s1', 'f1', 't1', activeTokens)).assertTrue();
      // 会话在 + token 错→false
      expect(uploadTokenValid('s1', 'f1', 'wrong', activeTokens)).assertFalse();
      // 会话不在→false
      expect(uploadTokenValid('sX', 'f1', 't1', activeTokens)).assertFalse();
      // 文件不在接受集→false
      expect(uploadTokenValid('s1', 'fX', 't1', activeTokens)).assertFalse();
    });

    it('routePrepareUploadSecurity_delegatesInboundRejectStatus', 0, () => {
      // 判序单源：400 分支后的 403/401/0 判定与 inboundRejectStatus 逐组合一致
      // （消除双份判序实现，inboundRejectStatus 为生产消费单源）
      const combos: boolean[][] = [[false, false], [false, true], [true, false], [true, true]];
      for (const c of combos) {
        const inputs: RouteSecurityInputs = {
          fingerprintMatches: c[0], pinOk: c[1], parsedRequest: validRequest(), bodyBytes: 100
        };
        expect(routePrepareUploadSecurity(inputs)).assertEqual(inboundRejectStatus(c[0], c[1]));
      }
    });

    it('registerResponse_200WithOwnInfoBody', 0, () => {
      // register 双向：回 200+本机 DeviceInfo JSON（对齐 protocol.md「双向」+
      // macOS 母本 HTTPTransferServer register 200+RegisterDto，非 204 空体）
      const ownPayload: string = deviceInfoToJson(makeOwnDeviceInfo('abcd1234', 'ALN-AL00', false, 'AirLane-Test', 53317));
      const peer: DeviceInfo = makeOwnDeviceInfo('ffff9999', 'Peer-Model', false, 'Peer', 53317);
      const resp: PreparedResponse = buildRegisterResponse(peer, ownPayload);
      expect(resp.statusCode).assertEqual(200);
      expect(resp.body).assertEqual(ownPayload);
      expect(resp.statusCode === 204).assertFalse();
    });

    it('registerResponse_badJson400', 0, () => {
      // 对端 register 载荷不可解析→400 空体
      const resp: PreparedResponse = buildRegisterResponse(null, '{}');
      expect(resp.statusCode).assertEqual(400);
      expect(resp.body).assertEqual('');
    });
  });
}
