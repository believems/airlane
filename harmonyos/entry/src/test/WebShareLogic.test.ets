import { describe, it, expect } from '@ohos/hypium';
import { WEB_SHARE_PORT, WEB_PIN_MAX_ATTEMPTS, WEB_PIN_LOCKOUT_MS, WEB_TOKEN_LENGTH,
  WEB_PIN_ALPHABET, WEB_SESSION_PREFIX, generateWebShareToken, WebPinDecision, WebPinAttemptState,
  webPinAttempt, webPeerFingerprint, WebRoute, WebTokenIndexRoute, WebUploadRoute, WebDownloadRoute,
  webRouteOf, WebShareFileView, WebSharePageInput, escapeWebText, clampWebPinInput,
  renderWebSharePageHtml, WEB_PAGE_SESSION_TTL_MS, WEB_PAGE_SESSION_MAX, WebPageSessionEntry,
  pruneWebPageSessions, WebAuthorizedTokenTake, takeWebAuthorizedToken,
  pruneWebPinAttempts, pruneWebAuthorizedTokens, WEB_PIN_ATTEMPT_MAX, WEB_AUTHORIZED_TOKEN_MAX,
  isSafeUploadFileName } from '../main/ets/runtime/WebShareLogic';

/** 页面会话测试条目（约束面之上附 tag——证泛型携带富条目，淘汰只读 createdMs）。 */
interface TestPageSession extends WebPageSessionEntry {
  tag: string;
}

/** 确定性随机源：固定序列循环取样（令牌生成等值性/字符集断言用）。 */
function fixedRandom(values: number[]): () => number {
  let index: number = 0;
  return (): number => {
    const value: number = values[index % values.length];
    index += 1;
    return value;
  };
}

function countOccurrences(text: string, needle: string): number {
  let count: number = 0;
  let from: number = 0;
  let at: number = text.indexOf(needle, from);
  while (at >= 0) {
    count += 1;
    from = at + needle.length;
    at = text.indexOf(needle, from);
  }
  return count;
}

function attemptStateOf(attempts: Map<string, WebPinAttemptState>, address: string): WebPinAttemptState {
  const state: WebPinAttemptState | undefined = attempts.get(address);
  expect(state !== undefined).assertTrue();
  return state as WebPinAttemptState;
}

/**
 * Web 分享访问控制与页面纯逻辑单测（F2 咬人面钉死）：令牌长度/无歧义字符集/
 * 确定性等值；错令牌与错口令同计数错 3 锁定 60 秒（锁内一律 429 含正确口令、
 * 锁内错误不续锁、到期正确放行清零、口令关恒放行）；合成指纹大写十六进制；
 * 五路由正例+方法不符/未知/多段 token 反例；escapeWebText 封死脚本闭合五字符
 * 全覆盖；口令钳 4-16；页面全内插值转义（fileName 攻击面）+口令表单开关+
 * 下载项数=文件数+零外部资源；页面会话簿 TTL 过期淘汰（边界严格大于）+容量
 * FIFO 删最旧最新批保留+未过期未超容零淘汰；已授权令牌值比对（轮换旧授权
 * stale 清除、显式旧令牌仍计数 401、新令牌放行、口令关残留清除不阻断）；
 * 上传文件名拒路径分隔符/'..' 子串。令牌断言只比对长度/字符集/等值性，不回显值本体。
 */
export default function webShareLogicTest() {
  describe('WebShareLogicTest', () => {
    it('generateToken_lengthAndAlphabet', 0, () => {
      // 常量钉值（B 稿 §6/§8.3；令牌长度 8 为鸿蒙定档，macOS 母本默认 6 差异如实）
      expect(WEB_SHARE_PORT).assertEqual(53319);
      expect(WEB_PIN_MAX_ATTEMPTS).assertEqual(3);
      expect(WEB_PIN_LOCKOUT_MS).assertEqual(60000);
      expect(WEB_TOKEN_LENGTH).assertEqual(8);
      expect(WEB_SESSION_PREFIX).assertEqual('web-');
      // 无歧义字符集：剔除 0/O/1/I/l 易混字符
      expect(WEB_PIN_ALPHABET.indexOf('0')).assertEqual(-1);
      expect(WEB_PIN_ALPHABET.indexOf('O')).assertEqual(-1);
      expect(WEB_PIN_ALPHABET.indexOf('1')).assertEqual(-1);
      expect(WEB_PIN_ALPHABET.indexOf('I')).assertEqual(-1);
      expect(WEB_PIN_ALPHABET.indexOf('l')).assertEqual(-1);
      // 同随机源两次生成等值（随机源注入 host 确定性可测）
      const sequence: number[] = [0, 0.5, 0.99, 0.25, 0.1, 0.75, 0.33, 0.6];
      const first: string = generateWebShareToken(fixedRandom(sequence));
      const second: string = generateWebShareToken(fixedRandom(sequence));
      expect(first.length).assertEqual(WEB_TOKEN_LENGTH);
      expect(first).assertEqual(second);
      // 逐字符属无歧义字母表
      for (let i = 0; i < first.length; i++) {
        expect(WEB_PIN_ALPHABET.indexOf(first.charAt(i)) >= 0).assertTrue();
      }
    });

    it('webPinAttempt_lockoutMatrix', 0, () => {
      const address: string = '192.168.1.9';
      const expected: string = 'token-stub';
      const attempts: Map<string, WebPinAttemptState> = new Map();
      // 错 1/2 次→401 计数递增
      let decision: WebPinDecision = webPinAttempt(attempts, address, 'wrong-stub', expected, 1000);
      expect(decision.allowed).assertFalse();
      expect(decision.statusCode).assertEqual(401);
      expect(attemptStateOf(attempts, address).count).assertEqual(1);
      decision = webPinAttempt(attempts, address, 'wrong-stub', expected, 2000);
      expect(decision.statusCode).assertEqual(401);
      expect(attemptStateOf(attempts, address).count).assertEqual(2);
      // 第 3 错→401 且锁 60s
      decision = webPinAttempt(attempts, address, 'wrong-stub', expected, 3000);
      expect(decision.statusCode).assertEqual(401);
      expect(attemptStateOf(attempts, address).lockedUntilMs).assertEqual(63000);
      // 锁内正确口令→429（窗口固定不续锁）
      decision = webPinAttempt(attempts, address, expected, expected, 4000);
      expect(decision.allowed).assertFalse();
      expect(decision.statusCode).assertEqual(429);
      expect(attemptStateOf(attempts, address).lockedUntilMs).assertEqual(63000);
      // 锁内错误→429 不续锁
      decision = webPinAttempt(attempts, address, 'wrong-stub', expected, 5000);
      expect(decision.statusCode).assertEqual(429);
      expect(attemptStateOf(attempts, address).lockedUntilMs).assertEqual(63000);
      // 到期后正确→放行+计数清零
      decision = webPinAttempt(attempts, address, expected, expected, 63000);
      expect(decision.allowed).assertTrue();
      expect(decision.statusCode).assertEqual(0);
      expect(attempts.get(address)).assertUndefined();
      // 错令牌与错口令同一计数器（交替错误累计达 3 即锁）
      const mixed: Map<string, WebPinAttemptState> = new Map();
      webPinAttempt(mixed, address, 'wrong-token-stub', expected, 1000);
      webPinAttempt(mixed, address, 'wrong-pin-stub', expected, 2000);
      decision = webPinAttempt(mixed, address, 'wrong-token-stub', expected, 3000);
      expect(decision.statusCode).assertEqual(401);
      expect(attemptStateOf(mixed, address).lockedUntilMs).assertEqual(63000);
      // 缺口令（null）同错口径计数
      const missing: Map<string, WebPinAttemptState> = new Map();
      decision = webPinAttempt(missing, address, null, expected, 1000);
      expect(decision.statusCode).assertEqual(401);
      expect(attemptStateOf(missing, address).count).assertEqual(1);
      // 中途正确→清计数放行（后续错误从 1 重新计数不直接锁定）
      const reset: Map<string, WebPinAttemptState> = new Map();
      webPinAttempt(reset, address, 'wrong-stub', expected, 1000);
      webPinAttempt(reset, address, 'wrong-stub', expected, 2000);
      decision = webPinAttempt(reset, address, expected, expected, 3000);
      expect(decision.allowed).assertTrue();
      expect(reset.get(address)).assertUndefined();
      decision = webPinAttempt(reset, address, 'wrong-stub', expected, 4000);
      expect(decision.statusCode).assertEqual(401);
      expect(attemptStateOf(reset, address).count).assertEqual(1);
      // 口令关（expectedToken=''）→任意提交含 null 恒放行并清计数
      const disabled: Map<string, WebPinAttemptState> = new Map();
      webPinAttempt(disabled, address, 'wrong-stub', expected, 1000);
      webPinAttempt(disabled, address, 'wrong-stub', expected, 2000);
      decision = webPinAttempt(disabled, address, null, '', 3000);
      expect(decision.allowed).assertTrue();
      expect(decision.statusCode).assertEqual(0);
      expect(disabled.get(address)).assertUndefined();
      decision = webPinAttempt(disabled, address, 'anything-stub', '', 4000);
      expect(decision.allowed).assertTrue();
    });

    it('webPeerFingerprint_upperHex', 0, () => {
      let captured: string = '';
      const digest = (text: string): string => {
        captured = text;
        return 'abcdef0123456789';
      };
      const fingerprint: string = webPeerFingerprint('192.168.1.5', 'TestAgent/1.0', digest);
      // 入参拼接形态 "<ip>|<ua>"（母本同形态）+大写十六进制
      expect(captured).assertEqual('192.168.1.5|TestAgent/1.0');
      expect(fingerprint).assertEqual('ABCDEF0123456789');
    });

    it('webRouteOf_matrix', 0, () => {
      // 五路由正例
      const index: WebRoute | null = webRouteOf('/', 'GET');
      expect(index !== null).assertTrue();
      expect((index as WebRoute).kind).assertEqual('index');
      const tokenIndex: WebRoute | null = webRouteOf('/t/abcd2345', 'GET');
      expect(tokenIndex !== null).assertTrue();
      expect((tokenIndex as WebTokenIndexRoute).kind).assertEqual('tokenIndex');
      expect((tokenIndex as WebTokenIndexRoute).token).assertEqual('abcd2345');
      const prepare: WebRoute | null = webRouteOf('/api/localsend/v2/prepare-web-upload', 'POST');
      expect(prepare !== null).assertTrue();
      expect((prepare as WebRoute).kind).assertEqual('prepareUpload');
      const upload: WebRoute | null =
        webRouteOf('/api/localsend/v2/upload?sessionId=web-1&fileId=f1&token=tok-stub', 'POST');
      expect(upload !== null).assertTrue();
      expect((upload as WebUploadRoute).kind).assertEqual('upload');
      expect((upload as WebUploadRoute).sessionId).assertEqual('web-1');
      expect((upload as WebUploadRoute).fileId).assertEqual('f1');
      expect((upload as WebUploadRoute).token).assertEqual('tok-stub');
      const download: WebRoute | null = webRouteOf('/api/localsend/v2/download?sessionId=web-1&fileId=f1', 'GET');
      expect(download !== null).assertTrue();
      expect((download as WebDownloadRoute).kind).assertEqual('download');
      expect((download as WebDownloadRoute).sessionId).assertEqual('web-1');
      expect((download as WebDownloadRoute).fileId).assertEqual('f1');
      // 方法不符→null（404）
      expect(webRouteOf('/', 'POST')).assertNull();
      expect(webRouteOf('/t/abcd2345', 'POST')).assertNull();
      expect(webRouteOf('/api/localsend/v2/prepare-web-upload', 'GET')).assertNull();
      expect(webRouteOf('/api/localsend/v2/upload?sessionId=web-1&fileId=f1&token=tok-stub', 'GET')).assertNull();
      expect(webRouteOf('/api/localsend/v2/download?sessionId=web-1&fileId=f1', 'POST')).assertNull();
      // 未知路径→null
      expect(webRouteOf('/nope', 'GET')).assertNull();
      expect(webRouteOf('/api/localsend/v2/info', 'GET')).assertNull();
      // 多段 token/空 token→null
      expect(webRouteOf('/t/a/b', 'GET')).assertNull();
      expect(webRouteOf('/t/', 'GET')).assertNull();
      // upload/download 缺参→null
      expect(webRouteOf('/api/localsend/v2/upload?sessionId=web-1&fileId=f1', 'POST')).assertNull();
      expect(webRouteOf('/api/localsend/v2/download?sessionId=web-1', 'GET')).assertNull();
    });

    it('escapeWebText_closesScriptInjection', 0, () => {
      const attack: string = '</script><script>alert(1)</script>';
      const escaped: string = escapeWebText(attack);
      // 输出不含字面脚本闭合/开启标签（\x3C 形态封死 HTML 解析层注入）
      expect(escaped.indexOf('</script>')).assertEqual(-1);
      expect(escaped.indexOf('<script>')).assertEqual(-1);
      expect(escaped.indexOf('\\x3C') >= 0).assertTrue();
      // 五字符全覆盖（JS 字面量与 HTML 双上下文）
      expect(escapeWebText('<')).assertEqual('\\x3C');
      expect(escapeWebText('>')).assertEqual('\\x3E');
      expect(escapeWebText('&')).assertEqual('\\x26');
      expect(escapeWebText('"')).assertEqual('\\x22');
      expect(escapeWebText("'")).assertEqual('\\x27');
      // 普通文本原样
      expect(escapeWebText('plain.txt')).assertEqual('plain.txt');
    });

    it('clampWebPinInput_bounds', 0, () => {
      // 不足 4 原样返回（调用方拒）；16 原样；17 截 16
      expect(clampWebPinInput('abc')).assertEqual('abc');
      const sixteen: string = 'ABCDEFGHJKLMNPQR';
      expect(sixteen.length).assertEqual(16);
      expect(clampWebPinInput(sixteen)).assertEqual(sixteen);
      expect(clampWebPinInput(sixteen + 'S')).assertEqual(sixteen);
      expect(clampWebPinInput('')).assertEqual('');
    });

    it('renderPage_escapesAllInterpolation', 0, () => {
      const files: WebShareFileView[] = [
        { fileId: 'f1', fileName: '<img src=x onerror=alert(1)>', size: 10 },
        { fileId: 'f2', fileName: 'b.txt', size: 20 }
      ];
      const lockedInput: WebSharePageInput = {
        files: files, pinRequired: true, sessionId: 'web-page', peerAlias: 'Web browser'
      };
      const locked: string = renderWebSharePageHtml(lockedInput);
      // fileName 攻击面封死：无 <img 原文，含 \x3C 形态
      expect(locked.indexOf('<img')).assertEqual(-1);
      expect(locked.indexOf('\\x3Cimg') >= 0).assertTrue();
      // 口令开→口令表单呈现+maxlength=16
      expect(locked.indexOf('id="pin"') >= 0).assertTrue();
      expect(locked.indexOf('maxlength="16"') >= 0).assertTrue();
      // 下载列表项数=files 数
      expect(countOccurrences(locked, '/api/localsend/v2/download?sessionId=')).assertEqual(2);
      // 上传面在位+零外部资源引用
      expect(locked.indexOf('type="file"') >= 0).assertTrue();
      expect(locked.indexOf('http://')).assertEqual(-1);
      expect(locked.indexOf('https://')).assertEqual(-1);
      // 口令关→无口令表单（上传面保持）
      const openInput: WebSharePageInput = {
        files: files, pinRequired: false, sessionId: 'web-page', peerAlias: 'Web browser'
      };
      const open: string = renderWebSharePageHtml(openInput);
      expect(open.indexOf('id="pin"')).assertEqual(-1);
      expect(open.indexOf('maxlength')).assertEqual(-1);
      expect(open.indexOf('type="file"') >= 0).assertTrue();
      expect(countOccurrences(open, '/api/localsend/v2/download?sessionId=')).assertEqual(2);
      // peerAlias 同经转义（注入串原样呈现零执行）
      const aliasInput: WebSharePageInput = {
        files: [], pinRequired: false, sessionId: 'web-x', peerAlias: '<script>alert(2)</script>'
      };
      const aliasPage: string = renderWebSharePageHtml(aliasInput);
      expect(aliasPage.indexOf('<script>alert(2)')).assertEqual(-1);
      expect(countOccurrences(aliasPage, '/api/localsend/v2/download?sessionId=')).assertEqual(0);
    });

    it('pruneWebPageSessions_ttlExpiryAndNoop', 0, () => {
      // 定值钉死（TTL 30 分钟/容量 64）
      expect(WEB_PAGE_SESSION_TTL_MS).assertEqual(1800000);
      expect(WEB_PAGE_SESSION_MAX).assertEqual(64);
      const sessions: Map<string, TestPageSession> = new Map();
      sessions.set('expired', { createdMs: 4999, tag: 'old' });
      sessions.set('boundary', { createdMs: 5000, tag: 'edge' });
      sessions.set('fresh', { createdMs: 9000, tag: 'new' });
      // now-created>ttl 淘汰；==ttl 边界保留（严格大于口径）
      const evicted: number = pruneWebPageSessions(sessions, 10000, 5000, 64);
      expect(evicted).assertEqual(1);
      expect(sessions.size).assertEqual(2);
      expect(sessions.get('expired')).assertUndefined();
      expect(sessions.get('boundary') !== undefined).assertTrue();
      expect(sessions.get('fresh') !== undefined).assertTrue();
      // 未过期未超容→零淘汰簿不动
      const noop: number = pruneWebPageSessions(sessions, 10000, 5000, 64);
      expect(noop).assertEqual(0);
      expect(sessions.size).assertEqual(2);
      // 泛型约束面携带富条目（tag 字段原样保留）
      expect((sessions.get('fresh') as TestPageSession).tag).assertEqual('new');
    });

    it('pruneWebPageSessions_capacityFifo', 0, () => {
      // 插入序与时刻序乱序：FIFO 按 createdMs 升序删最旧（非插入序）
      const sessions: Map<string, TestPageSession> = new Map();
      sessions.set('newest', { createdMs: 5000, tag: 'e' });
      sessions.set('oldest', { createdMs: 1000, tag: 'a' });
      sessions.set('middle', { createdMs: 3000, tag: 'c' });
      const evicted: number = pruneWebPageSessions(sessions, 6000, 1800000, 2);
      expect(evicted).assertEqual(1);
      expect(sessions.size).assertEqual(2);
      expect(sessions.get('oldest')).assertUndefined();
      expect(sessions.get('middle') !== undefined).assertTrue();
      expect(sessions.get('newest') !== undefined).assertTrue();
      // 生产容量钉值：65 条同批渲染→淘汰最旧 1 条至 64（最新批保留）
      const bulk: Map<string, TestPageSession> = new Map();
      for (let i = 0; i < WEB_PAGE_SESSION_MAX + 1; i++) {
        bulk.set('s' + i, { createdMs: i, tag: 't' });
      }
      const bulkEvicted: number = pruneWebPageSessions(bulk, 1000, WEB_PAGE_SESSION_TTL_MS, WEB_PAGE_SESSION_MAX);
      expect(bulkEvicted).assertEqual(1);
      expect(bulk.size).assertEqual(WEB_PAGE_SESSION_MAX);
      expect(bulk.get('s0')).assertUndefined();
      expect(bulk.get('s64') !== undefined).assertTrue();
      // 过期+超容叠加：淘汰数=两段之和（先 TTL 后 FIFO）
      const mixed: Map<string, TestPageSession> = new Map();
      mixed.set('expired1', { createdMs: 0, tag: 'x' });
      mixed.set('expired2', { createdMs: 100, tag: 'x' });
      mixed.set('old', { createdMs: 6000, tag: 'x' });
      mixed.set('mid', { createdMs: 7000, tag: 'x' });
      mixed.set('new', { createdMs: 8000, tag: 'x' });
      const mixedEvicted: number = pruneWebPageSessions(mixed, 10000, 5000, 2);
      expect(mixedEvicted).assertEqual(3);
      expect(mixed.size).assertEqual(2);
      expect(mixed.get('expired1')).assertUndefined();
      expect(mixed.get('expired2')).assertUndefined();
      expect(mixed.get('old')).assertUndefined();
      expect(mixed.get('mid') !== undefined).assertTrue();
      expect(mixed.get('new') !== undefined).assertTrue();
    });

    it('takeWebAuthorizedToken_rotationMatrix', 0, () => {
      const address: string = '192.168.1.9';
      const authorized: Map<string, string> = new Map();
      // 无存储授权→{null,false} 零副作用
      let take: WebAuthorizedTokenTake = takeWebAuthorizedToken(authorized, address, 'token-stub');
      expect(take.token).assertNull();
      expect(take.stale).assertFalse();
      // 值相等→返回存储授权条目保留（令牌访客免输口令）
      authorized.set(address, 'token-stub');
      take = takeWebAuthorizedToken(authorized, address, 'token-stub');
      expect(take.token).assertEqual('token-stub');
      expect(take.stale).assertFalse();
      expect(authorized.get(address)).assertEqual('token-stub');
      // serveIndex 语义（值比对）：相等→不呈现口令表单
      const currentToken: string = 'token-stub';
      const matchedPinRequired: boolean = currentToken !== '' &&
        takeWebAuthorizedToken(authorized, address, currentToken).token === null;
      expect(matchedPinRequired).assertFalse();
      // 轮换旧≠新→stale 清除存储授权（旧授权即失效）
      take = takeWebAuthorizedToken(authorized, address, 'rotated-stub');
      expect(take.token).assertNull();
      expect(take.stale).assertTrue();
      expect(authorized.get(address)).assertUndefined();
      // serveIndex 语义：轮换后根页重新呈现口令表单
      const rotatedToken: string = 'rotated-stub';
      const rotatedPinRequired: boolean = rotatedToken !== '' &&
        takeWebAuthorizedToken(authorized, address, rotatedToken).token === null;
      expect(rotatedPinRequired).assertTrue();
      // stale 清除后再取→{null,false}（无残留）
      take = takeWebAuthorizedToken(authorized, address, 'rotated-stub');
      expect(take.token).assertNull();
      expect(take.stale).assertFalse();
      // 显式提交旧令牌（非空）仍走 webPinAttempt 计数→401（安全门不绕过）
      const attempts: Map<string, WebPinAttemptState> = new Map();
      let decision: WebPinDecision = webPinAttempt(attempts, address, 'token-stub', 'rotated-stub', 1000);
      expect(decision.allowed).assertFalse();
      expect(decision.statusCode).assertEqual(401);
      expect(attemptStateOf(attempts, address).count).assertEqual(1);
      // 正确新令牌→放行清计数
      decision = webPinAttempt(attempts, address, 'rotated-stub', 'rotated-stub', 2000);
      expect(decision.allowed).assertTrue();
      expect(attempts.get(address)).assertUndefined();
      // 口令关残留旧授权：take 清除但不阻断——空提交经 webPinAttempt 口令关恒放行
      authorized.set(address, 'token-stub');
      take = takeWebAuthorizedToken(authorized, address, '');
      expect(take.stale).assertTrue();
      expect(authorized.get(address)).assertUndefined();
      decision = webPinAttempt(attempts, address, null, '', 3000);
      expect(decision.allowed).assertTrue();
      expect(decision.statusCode).assertEqual(0);
    });

    it('isSafeUploadFileName_matrix', 0, () => {
      // 反例钉死：空串/独立 '.'/'..'/路径分隔符（穿越落盘根或 rename 失败攻击面）
      const rejected: string[] = ['', '/', '\\', '..', '.', '../x', 'a/b', 'a\\b', '/abs', 'C:\\x', '..\\x', 'a/../b'];
      for (const name of rejected) {
        expect(isSafeUploadFileName(name)).assertFalse();
      }
      // 正常名放行（扩展名/空格/中文/'..' 作子串无分隔符无穿越能力）
      const accepted: string[] = ['photo.jpg', 'a.b', 'file..txt', 'a..b', 'report-2026.pdf', '文件.txt', 'a b.txt'];
      for (const name of accepted) {
        expect(isSafeUploadFileName(name)).assertTrue();
      }
    });

    it('isSafeUploadFileName_tlsGateParity', 0, () => {
      // TLS 53317 upload 门卫与 Web 53319 共用 isSafeUploadFileName 单源——
      // 恶意名×6 拒（构造 InboundUploadStream 前 400 断连），合法名含 file..txt 放行
      const malicious: string[] = ['', '/', '\\', '..', '.', '../x'];
      for (const name of malicious) {
        expect(isSafeUploadFileName(name)).assertFalse();
      }
      const legal: string[] = ['file..txt', 'photo.jpg', '报告.pdf', 'a b.txt'];
      for (const name of legal) {
        expect(isSafeUploadFileName(name)).assertTrue();
      }
    });

    it('pruneWebPinAttempts_expiredLockAndAccumulationPreserved', 0, () => {
      expect(WEB_PIN_ATTEMPT_MAX).assertEqual(128);
      const attempts: Map<string, WebPinAttemptState> = new Map();
      // 锁定窗内（lockedUntilMs>now）恒保留——429 锁不失效
      attempts.set('locked', { count: 3, lockedUntilMs: 9000 });
      // 累积中未锁定（count>0, lockedUntilMs=0）正常负载保留——错 3 锁定门不被重置
      attempts.set('accumulating', { count: 2, lockedUntilMs: 0 });
      // 锁定窗已过（lockedUntilMs>0 且 <=now）淘汰——锁已解除簿记价值耗尽
      attempts.set('expiredLock', { count: 3, lockedUntilMs: 5000 });
      attempts.set('boundaryLock', { count: 3, lockedUntilMs: 8000 });
      const evicted: number = pruneWebPinAttempts(attempts, 8000, WEB_PIN_ATTEMPT_MAX);
      expect(evicted).assertEqual(2);
      expect(attempts.size).assertEqual(2);
      expect(attempts.get('expiredLock')).assertUndefined();
      expect(attempts.get('boundaryLock')).assertUndefined();
      expect(attemptStateOf(attempts, 'locked').lockedUntilMs).assertEqual(9000);
      expect(attemptStateOf(attempts, 'accumulating').count).assertEqual(2);
      // 未超容未过期→零淘汰簿不动
      const noop: number = pruneWebPinAttempts(attempts, 8000, WEB_PIN_ATTEMPT_MAX);
      expect(noop).assertEqual(0);
      expect(attempts.size).assertEqual(2);
    });

    it('pruneWebPinAttempts_capacityFifoPreservesLocked', 0, () => {
      // 容量超限按插入序 FIFO 淘汰未锁定最旧；锁定窗内条目恒保留（即便最旧）
      const attempts: Map<string, WebPinAttemptState> = new Map();
      attempts.set('lockedOldest', { count: 3, lockedUntilMs: 99999 });
      for (let i = 0; i < WEB_PIN_ATTEMPT_MAX; i++) {
        attempts.set('ip' + i, { count: 1, lockedUntilMs: 0 });
      }
      // 共 129 条（1 锁定 + 128 未锁定）→淘汰未锁定最旧 1 条至 128，锁定恒保留
      const evicted: number = pruneWebPinAttempts(attempts, 1000, WEB_PIN_ATTEMPT_MAX);
      expect(evicted).assertEqual(1);
      expect(attempts.size).assertEqual(WEB_PIN_ATTEMPT_MAX);
      expect(attempts.get('ip0')).assertUndefined();
      expect(attemptStateOf(attempts, 'lockedOldest').lockedUntilMs).assertEqual(99999);
      expect(attempts.get('ip127') !== undefined).assertTrue();
    });

    it('pruneWebAuthorizedTokens_capacityFifoKeepsActive', 0, () => {
      expect(WEB_AUTHORIZED_TOKEN_MAX).assertEqual(128);
      const authorized: Map<string, string> = new Map();
      for (let i = 0; i < WEB_AUTHORIZED_TOKEN_MAX + 1; i++) {
        authorized.set('ip' + i, 'token' + i);
      }
      // 当前活跃地址取最旧 ip0——恒保留不误撤（活跃会话授权不被挤掉）
      const evicted: number = pruneWebAuthorizedTokens(authorized, WEB_AUTHORIZED_TOKEN_MAX, 'ip0');
      expect(evicted).assertEqual(1);
      expect(authorized.size).assertEqual(WEB_AUTHORIZED_TOKEN_MAX);
      expect(authorized.get('ip0')).assertEqual('token0');
      expect(authorized.get('ip1')).assertUndefined();
      expect(authorized.get('ip128')).assertEqual('token128');
      // 未超容→零淘汰；keepAddress 不在簿亦零副作用
      const noop: number = pruneWebAuthorizedTokens(authorized, WEB_AUTHORIZED_TOKEN_MAX, 'absent');
      expect(noop).assertEqual(0);
      expect(authorized.size).assertEqual(WEB_AUTHORIZED_TOKEN_MAX);
    });
  });
}
