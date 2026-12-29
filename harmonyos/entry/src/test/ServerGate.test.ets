import { describe, it, expect } from '@ohos/hypium';
import { INBOUND_SESSION_IDLE_TIMEOUT_SECS, inboundSessionExpired, awaitDecisionOutcome,
  uploadFailureNotice, UploadFailureNotice, sanitizeLogPath, requestLogLine,
  declinedReasonForAuthorization, connectionLostNeedsFailure,
  uploadStallFailFastDue, UploadStallInputs, stallProbeTerminalReason } from '../main/ets/netstack/HttpServerSubset';
import { UPLOAD_STALL_FAIL_FAST_MS, uploadFeedStalled } from '../main/ets/core/transfer/InboundUploadStream';
import { V2_API_PREFIX } from '../main/ets/netstack/HttpWire';
import { AuthorizationDecision, AuthorizationResult, AcceptedFile } from '../main/ets/policy/IncomingTransferHandler';

/**
 * 服务器门纯函数单测：会话空闲过期判定边界（300s 钉值，锚=最后活动时刻）/
 * upload 失败通知判定矩阵（completed×sha256 两态+oversize+error，error reason
 * 透传）/收尾异常终态形态（500+settle_error）/连接断开需终态失败判定矩阵
 * （未收尾+会话在表才 failed）/upload 停摆 15s 快速失败判定矩阵（触发四守卫
 * +写活写死终态分族）/AWAIT 决策竞态单源（resolver 先到/超时先到/
 * null/reject 四路径，异常不外溢）/请求日志 PIN 脱敏（sanitizeLogPath 多形态+
 * 日志行单源零 PIN 值）/拒绝入史判定单源（仅 REJECT 产 declined，安全预检与
 * 空接受集不入史）。会话生命周期双钩与摘表通知时序为服务器运行面行为
 * （TLSSocketServer host 不可实例），落点经接收协调器容错测试与引擎装配链
 * 测试钉闭环，设备壳行为挂 emulator/真机验。
 */
function acceptResult(): AuthorizationResult {
  const files: AcceptedFile[] = [
    { fileId: 'f1', token: 'token-1' },
    { fileId: 'f2', token: 'token-2' }
  ];
  const accepted: AuthorizationResult = { decision: AuthorizationDecision.ACCEPT, acceptedFiles: files };
  return accepted;
}

export default function serverGateTest() {
  describe('ServerGateTest', () => {
    it('inboundSessionExpired_boundary', 0, () => {
      // 钉值 300s
      expect(INBOUND_SESSION_IDLE_TIMEOUT_SECS).assertEqual(300);
      // 299999ms 未过期 / 300000ms 恰过期（>= 边界）
      expect(inboundSessionExpired(0, 299999)).assertFalse();
      expect(inboundSessionExpired(0, 300000)).assertTrue();
      // 非零锚点同型（锚=最后活动时刻，喂入刷新）：now-lastActivity 差值判定
      expect(inboundSessionExpired(1000, 300999)).assertFalse();
      expect(inboundSessionExpired(1000, 301000)).assertTrue();
    });

    it('uploadFailureNotice_matrix', 0, () => {
      // completed + sha256 符→204 不通知
      const ok: UploadFailureNotice = uploadFailureNotice('completed', true, '');
      expect(ok.statusCode).assertEqual(204);
      expect(ok.notifyFailed).assertFalse();
      expect(ok.reason).assertEqual('');
      // completed + sha256 不符→422 通知 sha256_mismatch
      const mismatch: UploadFailureNotice = uploadFailureNotice('completed', false, '');
      expect(mismatch.statusCode).assertEqual(422);
      expect(mismatch.notifyFailed).assertTrue();
      expect(mismatch.reason).assertEqual('sha256_mismatch');
      // oversize→400 通知 upload_oversize（不看 sha256，两态同值）
      const oversizeTrue: UploadFailureNotice = uploadFailureNotice('oversize', true, 'ignored');
      expect(oversizeTrue.statusCode).assertEqual(400);
      expect(oversizeTrue.notifyFailed).assertTrue();
      expect(oversizeTrue.reason).assertEqual('upload_oversize');
      const oversizeFalse: UploadFailureNotice = uploadFailureNotice('oversize', false, 'ignored');
      expect(oversizeFalse.statusCode).assertEqual(400);
      expect(oversizeFalse.notifyFailed).assertTrue();
      expect(oversizeFalse.reason).assertEqual('upload_oversize');
      // error→500 通知 reason=errorText 透传（不看 sha256，诊断不丢失）
      const errorTrue: UploadFailureNotice = uploadFailureNotice('error', true, 'disk full');
      expect(errorTrue.statusCode).assertEqual(500);
      expect(errorTrue.notifyFailed).assertTrue();
      expect(errorTrue.reason).assertEqual('disk full');
      const errorFalse: UploadFailureNotice = uploadFailureNotice('error', false, 'io exception');
      expect(errorFalse.statusCode).assertEqual(500);
      expect(errorFalse.notifyFailed).assertTrue();
      expect(errorFalse.reason).assertEqual('io exception');
    });

    it('settleException_errorNoticeTerminal500', 0, () => {
      // settleUpload 收尾同步段异常的终态形态（catch 消费 error 分档）：
      // 500+必通知，reason=settle_error——吞没通道封口后的固定终态
      const notice: UploadFailureNotice = uploadFailureNotice('error', false, 'settle_error');
      expect(notice.statusCode).assertEqual(500);
      expect(notice.notifyFailed).assertTrue();
      expect(notice.reason).assertEqual('settle_error');
    });

    it('connectionLost_matrix', 0, () => {
      // 连接断开需终态失败判定：未收尾+会话在表才 failed（connection_lost）；
      // 已收尾（终态/响应已走）/无会话登记幂等零动作
      expect(connectionLostNeedsFailure(false, 'sid', true)).assertTrue();
      expect(connectionLostNeedsFailure(true, 'sid', true)).assertFalse();
      expect(connectionLostNeedsFailure(false, '', true)).assertFalse();
      expect(connectionLostNeedsFailure(false, 'sid', false)).assertFalse();
      expect(connectionLostNeedsFailure(true, '', false)).assertFalse();
    });

    it('uploadStallFailFastDue_triggerMatrix', 0, () => {
      // 触发（netstack 尾损竞态形态）：在途未收尾+会话在表+定长未收满
      // （written 差额＝尾损 8192B 刻度）+链内停摆 ≥15s——四守卫全过
      const stalled: UploadStallInputs = {
        uploadSettled: false,
        sessionId: 'sid',
        sessionPresent: true,
        written: 52420608,
        expectedSize: 52428800,
        lastActivityAtMs: 1000,
        nowMs: 1000 + UPLOAD_STALL_FAIL_FAST_MS
      };
      expect(uploadStallFailFastDue(stalled)).assertTrue();
      // 守卫一：已收尾（settle/probe/close 先行）幂等跳过
      const settled: UploadStallInputs = {
        uploadSettled: true,
        sessionId: 'sid',
        sessionPresent: true,
        written: 52420608,
        expectedSize: 52428800,
        lastActivityAtMs: 1000,
        nowMs: 16000
      };
      expect(uploadStallFailFastDue(settled)).assertFalse();
      // 守卫二：无会话登记/会话已摘表（cancel/失败/完成终态先行）跳过
      const noSession: UploadStallInputs = {
        uploadSettled: false,
        sessionId: '',
        sessionPresent: false,
        written: 52420608,
        expectedSize: 52428800,
        lastActivityAtMs: 1000,
        nowMs: 16000
      };
      expect(uploadStallFailFastDue(noSession)).assertFalse();
      const removedSession: UploadStallInputs = {
        uploadSettled: false,
        sessionId: 'sid',
        sessionPresent: false,
        written: 52420608,
        expectedSize: 52428800,
        lastActivityAtMs: 1000,
        nowMs: 16000
      };
      expect(uploadStallFailFastDue(removedSession)).assertFalse();
      // 守卫三：定长已收满（fsync/摘要/rename 收尾窗）非停摆不误触——
      // 15s 停摆同时满足也零动作（正常流零扰动）
      const finishing: UploadStallInputs = {
        uploadSettled: false,
        sessionId: 'sid',
        sessionPresent: true,
        written: 52428800,
        expectedSize: 52428800,
        lastActivityAtMs: 1000,
        nowMs: 16000
      };
      expect(uploadStallFailFastDue(finishing)).assertFalse();
      // 守卫四：链内推进新鲜（慢速传输持续推进刷新锚）不误杀
      const slowTransfer: UploadStallInputs = {
        uploadSettled: false,
        sessionId: 'sid',
        sessionPresent: true,
        written: 26214400,
        expectedSize: 52428800,
        lastActivityAtMs: 15000,
        nowMs: 16000
      };
      expect(uploadStallFailFastDue(slowTransfer)).assertFalse();
      // 15s 边界：14999ms 不触发 / 15000ms 恰触发
      const justUnder: UploadStallInputs = {
        uploadSettled: false,
        sessionId: 'sid',
        sessionPresent: true,
        written: 52420608,
        expectedSize: 52428800,
        lastActivityAtMs: 1000,
        nowMs: 1000 + UPLOAD_STALL_FAIL_FAST_MS - 1
      };
      expect(uploadStallFailFastDue(justUnder)).assertFalse();
      // 判定锚复用 uploadFeedStalled 单源（差值判定）
      expect(uploadFeedStalled(1000, 15999)).assertFalse();
      expect(uploadFeedStalled(1000, 16000)).assertTrue();
    });

    it('stallFailFast_probeOutcomeForms', 0, () => {
      // 写活（响应写成功）＝读死写活确诊：reason=upload_stalled＋500 族终态
      // 形态（settle_error 同族——uploadFailureNotice error 档必通知必 500，
      // reason 透传）——sender 立即收失败信号可重发
      const writeAliveReason: string = stallProbeTerminalReason(true);
      expect(writeAliveReason).assertEqual('upload_stalled');
      const notice: UploadFailureNotice = uploadFailureNotice('error', false, writeAliveReason);
      expect(notice.statusCode).assertEqual(500);
      expect(notice.notifyFailed).assertTrue();
      expect(notice.reason).assertEqual('upload_stalled');
      // 写死（响应写抛异常）＝连接全死：reason=connection_lost（既有断连终态
      // 同族——与 abandonUpload 终态同字符串，写死路径复用既有语义）
      const writeDeadReason: string = stallProbeTerminalReason(false);
      expect(writeDeadReason).assertEqual('connection_lost');
      // 两种终态均在 connectionLostNeedsFailure 守卫面之外由 probe 一次性
      // 处置（probe 置位 uploadSettled 先于写回，迟到 close 不二次处置）：
      // 该守卫对已收尾形态恒否——幂等闭环钉
      expect(connectionLostNeedsFailure(true, 'sid', true)).assertFalse();
    });

    it('awaitDecisionOutcome_resolverFirst', 0, async () => {
      // resolver 立即 resolve ACCEPT→得该结果（先于超时）
      const accepted: AuthorizationResult = acceptResult();
      const resolver = (): Promise<AuthorizationResult | null> => Promise.resolve(accepted);
      const outcome: AuthorizationResult | null = await awaitDecisionOutcome(resolver, 60000);
      expect(outcome !== null).assertTrue();
      if (outcome !== null) {
        expect(outcome.decision).assertEqual(AuthorizationDecision.ACCEPT);
        expect(outcome.acceptedFiles.length).assertEqual(2);
        expect(outcome.acceptedFiles[0].token).assertEqual('token-1');
      }
    });

    it('awaitDecisionOutcome_timeoutWins', 0, async () => {
      // resolver 挂起 + timeoutMs=0→超时先到→null（declined 语义）
      const resolver = (): Promise<AuthorizationResult | null> => new Promise<AuthorizationResult | null>((): void => {});
      const outcome: AuthorizationResult | null = await awaitDecisionOutcome(resolver, 0);
      expect(outcome).assertEqual(null);
    });

    it('awaitDecisionOutcome_nullResolver', 0, async () => {
      // resolver resolve(null)→null（declined 语义）
      const resolver = (): Promise<AuthorizationResult | null> => Promise.resolve<AuthorizationResult | null>(null);
      const outcome: AuthorizationResult | null = await awaitDecisionOutcome(resolver, 60000);
      expect(outcome).assertEqual(null);
    });

    it('awaitDecisionOutcome_rejectYieldsNull', 0, async () => {
      // resolver reject→catch→null（异常不外溢炸请求路径）
      const resolver = (): Promise<AuthorizationResult | null> => Promise.reject(new Error('decision bridge failed'));
      const outcome: AuthorizationResult | null = await awaitDecisionOutcome(resolver, 60000);
      expect(outcome).assertEqual(null);
    });

    it('sanitizeLogPath_masksPinQuery', 0, () => {
      // 单 pin query→值遮蔽为 ***（路径与参数名保留，诊断不丢失）
      expect(sanitizeLogPath('/api/localsend/v2/prepare-upload?pin=pin-stub'))
        .assertEqual('/api/localsend/v2/prepare-upload?pin=***');
      // 多参数夹带 pin→仅 pin 值遮蔽，sessionId/fileId 等诊断 query 原样保留
      expect(sanitizeLogPath('/api/localsend/v2/prepare-upload?sessionId=s1&pin=pin-stub&fileId=f1'))
        .assertEqual('/api/localsend/v2/prepare-upload?sessionId=s1&pin=***&fileId=f1');
      // 大小写不敏感（PIN=/Pin= 同遮蔽）
      expect(sanitizeLogPath('/p?PIN=pin-stub')).assertEqual('/p?PIN=***');
      expect(sanitizeLogPath('/p?a=1&Pin=pin-stub')).assertEqual('/p?a=1&Pin=***');
      // 多 pin 参数全遮蔽
      expect(sanitizeLogPath('/p?pin=alpha-stub&pin=beta-stub')).assertEqual('/p?pin=***&pin=***');
      // 无 pin query 原样保留（cancel/upload 诊断路径不受影响）
      expect(sanitizeLogPath('/api/localsend/v2/cancel?sessionId=s1'))
        .assertEqual('/api/localsend/v2/cancel?sessionId=s1');
      // 无 query 原样保留
      expect(sanitizeLogPath('/api/localsend/v2/info')).assertEqual('/api/localsend/v2/info');
      // pin 仅作参数名边界匹配：spin= 等非 pin 参数不误遮蔽
      expect(sanitizeLogPath('/p?spin=keep')).assertEqual('/p?spin=keep');
      // 空值 pin 同样遮蔽形态
      expect(sanitizeLogPath('/p?pin=')).assertEqual('/p?pin=***');
    });

    it('serverLog_neverContainsPinValue', 0, () => {
      // prepare-upload 请求日志行（serveRequest 消费单源）：PIN 值零外露（Constraint 3）
      const line: string = requestLogLine(7, 'POST', V2_API_PREFIX + 'prepare-upload?pin=pin-stub', 128);
      expect(line.indexOf('pin-stub')).assertEqual(-1);
      expect(line.indexOf('pin=***') >= 0).assertTrue();
      // 诊断信息保留：连接号/方法/路径/_body 字节数
      expect(line.indexOf('conn#7')).assertEqual(0);
      expect(line.indexOf('POST') >= 0).assertTrue();
      expect(line.indexOf(V2_API_PREFIX + 'prepare-upload') >= 0).assertTrue();
      expect(line.indexOf('128') >= 0).assertTrue();
      // 非 pin 请求日志形态不变
      const info: string = requestLogLine(3, 'GET', V2_API_PREFIX + 'info', 0);
      expect(info.indexOf(V2_API_PREFIX + 'info') >= 0).assertTrue();
      expect(info.indexOf('pin=')).assertEqual(-1);
    });

    it('declinedReason_rejectOnlyNotSecurityOrEmptyAccept', 0, () => {
      // 拒绝入史判定单源（establishSession 非 200 分支消费）：仅 REJECT
      // （门卫拒/用户拒绝）产 declined 原因；安全预检（指纹 403/PIN 401/
      // 超限 400）在 request 构造前返回不经此判定不入史——母本 admitUpload
      // 守卫先于 register、finishDeclined 仅用户决策路径同语义
      const reject: AuthorizationResult = { decision: AuthorizationDecision.REJECT, acceptedFiles: [] };
      expect(declinedReasonForAuthorization(reject)).assertEqual('declined');
      // ACCEPT/部分收/AWAIT 不产拒绝入史
      const accept: AuthorizationResult = acceptResult();
      expect(declinedReasonForAuthorization(accept)).assertEqual(null);
      const awaiting: AuthorizationResult = { decision: AuthorizationDecision.AWAIT_DECISION, acceptedFiles: [] };
      expect(declinedReasonForAuthorization(awaiting)).assertEqual(null);
      // 空接受集视同全拒 403 但不入史（空载荷拒收母本同语义）
      const emptyPartial: AuthorizationResult = { decision: AuthorizationDecision.ACCEPT_PARTIAL, acceptedFiles: [] };
      expect(declinedReasonForAuthorization(emptyPartial)).assertEqual(null);
    });
  });
}
