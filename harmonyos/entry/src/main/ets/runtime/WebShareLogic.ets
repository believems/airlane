/**
 * Web 分享访问控制与页面纯逻辑（B 稿 §8.3，host 单测直测）：8 位无歧义令牌、
 * 错口令与错令牌同计数错 3 锁定 60 秒、逐地址已授权令牌值比对取用（令牌轮换
 * 旧授权即失效）、Web 对端合成指纹、五路由判定、分享页渲染全内插值转义、
 * 页面会话簿/口令尝试簿/已授权令牌簿有界淘汰、上传文件名安全拒收（Web 与 TLS
 * 共用单源）。零设备 API 直依——
 * 随机源与摘要函数注入，服务器侧（netstack/WebShareServer）消费本面装配响应。
 * Web 53319 明文 HTTP 为协议规范形态（浏览器拒绝自签证书），访问控制=口令/
 * 令牌门+接收门卫四档链路。
 */

/** Web 分享明文 HTTP 固定口（B 稿 §6 端口表，固定不配置）。 */
export const WEB_SHARE_PORT = 53319;
/** 错口令/错令牌同计数上限（母本 maximumPinAttempts 同值）。 */
export const WEB_PIN_MAX_ATTEMPTS = 3;
/** 错 3 锁定窗（母本 pinLockoutDuration 同值；锁内一律 429 含正确口令）。 */
export const WEB_PIN_LOCKOUT_MS = 60000;
/** 令牌长度 8（B 稿钉值；macOS 母本默认 6，鸿蒙按 B 稿定档差异如实）。 */
export const WEB_TOKEN_LENGTH = 8;
/** 无歧义字符集（剔除 0/O/1/I/l 易混字符，全部 URL 路径安全，母本同表）。 */
export const WEB_PIN_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
/** Web 会话 id 前缀单源（服务器会话簿生成与决策导航判别共用，零魔串漂移）。 */
export const WEB_SESSION_PREFIX = 'web-';
/** 页面会话 TTL（30 分钟）：渲染时刻起算，过期页面会话淘汰（下载链接随会话失效）。 */
export const WEB_PAGE_SESSION_TTL_MS = 1800000;
/** 页面会话容量上限：超出按渲染时刻升序 FIFO 淘汰最旧（最新批保留）。 */
export const WEB_PAGE_SESSION_MAX = 64;
/** 口令尝试簿容量上限：超出按插入序 FIFO 淘汰未锁定最旧（锁定窗内条目恒保留）。 */
export const WEB_PIN_ATTEMPT_MAX = 128;
/** 已授权令牌簿容量上限：超出按插入序 FIFO 淘汰最旧（当前活跃地址恒保留）。 */
export const WEB_AUTHORIZED_TOKEN_MAX = 128;

/**
 * 令牌生成：8 位逐字符从字母表均匀取样。随机源注入——生产侧 CSPRNG 等价
 * Math.random 注入面，host 确定性注入可测。
 */
export function generateWebShareToken(random: () => number): string {
  let token: string = '';
  for (let i = 0; i < WEB_TOKEN_LENGTH; i++) {
    const sampled: number = Math.floor(random() * WEB_PIN_ALPHABET.length);
    const index: number = Math.min(WEB_PIN_ALPHABET.length - 1, Math.max(0, sampled));
    token += WEB_PIN_ALPHABET.charAt(index);
  }
  return token;
}

/** 逐地址口令尝试簿记值（count 错误计数/lockedUntilMs 锁定窗终点）。 */
export interface WebPinAttemptState {
  count: number;
  lockedUntilMs: number;
}

/**
 * 口令门判定结果：allowed 为放行判定主面；statusCode 仅供服务器响应码映射——
 * 0=纯函数放行哨兵（非 HTTP 语义，服务器侧 0 映射 200）、401=错口令/缺口令、
 * 429=锁定窗内直传。
 */
export interface WebPinDecision {
  allowed: boolean;
  statusCode: number;
}

/**
 * 口令/令牌门判定（错令牌与错口令同一计数器——expectedToken 单源比对，
 * 路径令牌与表单口令都以 submitted 入参走同一计数）：锁定窗内
 * （lockedUntilMs>now）一律 429 含正确口令、不续锁；口令关（expectedToken=''）
 * 恒放行并清计数；错/缺→count++、达 3→lockedUntilMs=now+60000 回 401；
 * 对→清计数放行。
 */
export function webPinAttempt(attempts: Map<string, WebPinAttemptState>, address: string,
  submitted: string | null, expectedToken: string, nowMs: number): WebPinDecision {
  let state: WebPinAttemptState | undefined = attempts.get(address);
  if (state === undefined) {
    const fresh: WebPinAttemptState = { count: 0, lockedUntilMs: 0 };
    attempts.set(address, fresh);
    state = fresh;
  }
  if (state.lockedUntilMs > nowMs) {
    const locked: WebPinDecision = { allowed: false, statusCode: 429 };
    return locked;
  }
  if (expectedToken === '') {
    attempts.delete(address);
    const open: WebPinDecision = { allowed: true, statusCode: 0 };
    return open;
  }
  if (submitted !== null && submitted === expectedToken) {
    attempts.delete(address);
    const passed: WebPinDecision = { allowed: true, statusCode: 0 };
    return passed;
  }
  state.count += 1;
  if (state.count >= WEB_PIN_MAX_ATTEMPTS) {
    state.lockedUntilMs = nowMs + WEB_PIN_LOCKOUT_MS;
  }
  const rejected: WebPinDecision = { allowed: false, statusCode: 401 };
  return rejected;
}

/** 逐地址已授权令牌取用结果：token=值比对通过的存储授权（null=无可用授权）；stale=存储授权与当前令牌不符且已清除。 */
export interface WebAuthorizedTokenTake {
  token: string | null;
  stale: boolean;
}

/**
 * 逐地址已授权令牌值比对取用（令牌轮换旧授权即失效）：无存储→{null,false}；
 * 存储与当前令牌值相等→{stored,false}（令牌访客免输口令）；不符（含轮换后
 * 残留旧值）→清除存储回 {null,true}——调用方据 stale 呈现口令表单或 401 拒，
 * 不经错口令计数（旧授权残留不致误锁）。
 */
export function takeWebAuthorizedToken(authorized: Map<string, string>, address: string,
  expectedToken: string): WebAuthorizedTokenTake {
  const stored: string | undefined = authorized.get(address);
  if (stored === undefined) {
    const absent: WebAuthorizedTokenTake = { token: null, stale: false };
    return absent;
  }
  if (expectedToken !== '' && stored === expectedToken) {
    const matched: WebAuthorizedTokenTake = { token: stored, stale: false };
    return matched;
  }
  authorized.delete(address);
  const stale: WebAuthorizedTokenTake = { token: null, stale: true };
  return stale;
}

/**
 * Web 合成对端指纹：SHA-256("<ip>|<ua>") 大写十六进制（母本同形态，与真 peer
 * 同为 SHA-256 形态不可判来源）。摘要函数注入（设备侧 cryptoFramework，host fake）。
 */
export function webPeerFingerprint(ip: string, userAgent: string, sha256Hex: (text: string) => string): string {
  return sha256Hex(`${ip}|${userAgent}`).toUpperCase();
}

/** 根路径页（GET /）。 */
export interface WebIndexRoute {
  kind: 'index';
}

/** 令牌路径页（GET /t/<token>，单段非空令牌）。 */
export interface WebTokenIndexRoute {
  kind: 'tokenIndex';
  token: string;
}

/** 上传协商（POST /api/localsend/v2/prepare-web-upload，单文件一协商）。 */
export interface WebPrepareUploadRoute {
  kind: 'prepareUpload';
}

/** 上传 body（POST /api/localsend/v2/upload?sessionId&fileId&token）。 */
export interface WebUploadRoute {
  kind: 'upload';
  sessionId: string;
  fileId: string;
  token: string;
}

/** 下载（GET /api/localsend/v2/download?sessionId&fileId）。 */
export interface WebDownloadRoute {
  kind: 'download';
  sessionId: string;
  fileId: string;
}

/** 五路由判别联合（ArkTS 具名接口承载判别联合）。 */
export type WebRoute = WebIndexRoute | WebTokenIndexRoute | WebPrepareUploadRoute | WebUploadRoute | WebDownloadRoute;

/** URI 组件解码（畸形转义回落原值，路由判定不抛）。 */
function decodeUriComponentSafe(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch (err) {
    return value;
  }
}

/** 查询串按键取值（首个同名键生效，缺键 ''）。 */
function queryParamOf(query: string, key: string): string {
  const pairs: string[] = query.split('&');
  for (const pair of pairs) {
    const eq: number = pair.indexOf('=');
    if (eq > 0 && pair.substring(0, eq) === key) {
      return decodeUriComponentSafe(pair.substring(eq + 1));
    }
  }
  return '';
}

/**
 * 路由判定：/ GET、/t/<token> GET、prepare-web-upload POST、upload?… POST、
 * download?… GET；方法不符/未知路径/多段或空 token/upload 与 download 缺参
 * →null（服务器侧 404）。
 */
export function webRouteOf(path: string, method: string): WebRoute | null {
  const questionMark: number = path.indexOf('?');
  const pathname: string = questionMark >= 0 ? path.substring(0, questionMark) : path;
  const query: string = questionMark >= 0 ? path.substring(questionMark + 1) : '';
  const verb: string = method.toUpperCase();
  if (pathname === '/' && verb === 'GET') {
    const index: WebIndexRoute = { kind: 'index' };
    return index;
  }
  if (pathname.startsWith('/t/')) {
    const token: string = pathname.substring(3);
    if (verb !== 'GET' || token === '' || token.indexOf('/') >= 0) {
      return null;
    }
    const tokenIndex: WebTokenIndexRoute = { kind: 'tokenIndex', token: token };
    return tokenIndex;
  }
  if (pathname === '/api/localsend/v2/prepare-web-upload' && verb === 'POST') {
    const prepare: WebPrepareUploadRoute = { kind: 'prepareUpload' };
    return prepare;
  }
  if (pathname === '/api/localsend/v2/upload' && verb === 'POST') {
    const sessionId: string = queryParamOf(query, 'sessionId');
    const fileId: string = queryParamOf(query, 'fileId');
    const token: string = queryParamOf(query, 'token');
    if (sessionId === '' || fileId === '' || token === '') {
      return null;
    }
    const upload: WebUploadRoute = { kind: 'upload', sessionId: sessionId, fileId: fileId, token: token };
    return upload;
  }
  if (pathname === '/api/localsend/v2/download' && verb === 'GET') {
    const sessionId: string = queryParamOf(query, 'sessionId');
    const fileId: string = queryParamOf(query, 'fileId');
    if (sessionId === '' || fileId === '') {
      return null;
    }
    const download: WebDownloadRoute = { kind: 'download', sessionId: sessionId, fileId: fileId };
    return download;
  }
  return null;
}

/** 下载列表文件视图（stagingRoot 现势扫描投影，P2 决策）。 */
export interface WebShareFileView {
  fileId: string;
  fileName: string;
  size: number;
}

/** 页面会话淘汰约束面（createdMs=渲染时刻戳，pruneWebPageSessions 泛型下界）。 */
export interface WebPageSessionEntry {
  createdMs: number;
}

/** 淘汰排序项（sessionId+渲染时刻，容量超限按时刻升序删最旧）。 */
interface WebPageSessionAge {
  sessionId: string;
  createdMs: number;
}

/**
 * 页面会话簿有界淘汰（原地变更，返回淘汰数）：先删 nowMs-createdMs>ttlMs
 * 过期项；再若 size>maxCount 按 createdMs 升序 FIFO 删最旧至 maxCount（最新批
 * 保留）。渲染路径每次调用——长跑服务页面会话簿 TTL+容量双界不无界增长。
 */
export function pruneWebPageSessions<V extends WebPageSessionEntry>(sessions: Map<string, V>,
  nowMs: number, ttlMs: number, maxCount: number): number {
  let evicted: number = 0;
  const expired: string[] = [];
  sessions.forEach((entry: V, sessionId: string): void => {
    if (nowMs - entry.createdMs > ttlMs) {
      expired.push(sessionId);
    }
  });
  for (const sessionId of expired) {
    sessions.delete(sessionId);
    evicted += 1;
  }
  if (sessions.size <= maxCount) {
    return evicted;
  }
  const ages: WebPageSessionAge[] = [];
  sessions.forEach((entry: V, sessionId: string): void => {
    const age: WebPageSessionAge = { sessionId: sessionId, createdMs: entry.createdMs };
    ages.push(age);
  });
  ages.sort((a: WebPageSessionAge, b: WebPageSessionAge): number => a.createdMs - b.createdMs);
  const overflow: number = sessions.size - maxCount;
  for (let i = 0; i < overflow; i++) {
    sessions.delete(ages[i].sessionId);
    evicted += 1;
  }
  return evicted;
}

/**
 * 口令尝试簿有界治理（原地变更，返回淘汰数）：先删锁定窗已过条目
 * （lockedUntilMs>0 且 <=nowMs——锁已解除，簿记价值耗尽）；再若 size>maxCount
 * 按插入序 FIFO 淘汰未锁定最旧至 maxCount。锁定窗内（lockedUntilMs>nowMs）
 * 条目恒保留——429 锁不失效；未锁定条目正常负载下保留（错口令累积计数不被
 * 重置，错 3 锁定门不受影响），仅容量超限淘汰最旧。serveRequest 入口每次调用，
 * 长跑服务尝试簿不无界增长。
 */
export function pruneWebPinAttempts(attempts: Map<string, WebPinAttemptState>,
  nowMs: number, maxCount: number): number {
  let evicted: number = 0;
  const expired: string[] = [];
  attempts.forEach((state: WebPinAttemptState, address: string): void => {
    if (state.lockedUntilMs > 0 && state.lockedUntilMs <= nowMs) {
      expired.push(address);
    }
  });
  for (const address of expired) {
    attempts.delete(address);
    evicted += 1;
  }
  if (attempts.size <= maxCount) {
    return evicted;
  }
  const evictable: string[] = [];
  attempts.forEach((state: WebPinAttemptState, address: string): void => {
    if (state.lockedUntilMs <= nowMs) {
      evictable.push(address);
    }
  });
  for (const address of evictable) {
    if (attempts.size <= maxCount) {
      break;
    }
    attempts.delete(address);
    evicted += 1;
  }
  return evicted;
}

/**
 * 已授权令牌簿容量有界治理（原地变更，返回淘汰数）：size>maxCount 时按插入序
 * FIFO 淘汰最旧至 maxCount，keepAddress（当前请求地址）恒保留——活跃会话授权
 * 不被挤掉（误撤即强制重输口令）。令牌值比对/stale-401 判定不经此面（安全门
 * 行为零变更）。serveRequest 入口每次调用，长跑服务授权簿不无界增长。
 */
export function pruneWebAuthorizedTokens(authorized: Map<string, string>,
  maxCount: number, keepAddress: string): number {
  if (authorized.size <= maxCount) {
    return 0;
  }
  let evicted: number = 0;
  const addresses: string[] = Array.from(authorized.keys());
  for (const address of addresses) {
    if (authorized.size <= maxCount) {
      break;
    }
    if (address === keepAddress) {
      continue;
    }
    authorized.delete(address);
    evicted += 1;
  }
  return evicted;
}

/**
 * JS 字面量与 HTML 双上下文转义：<→\x3C、>→\x3E、&→\x26、"→\x22、'→\x27。
 * \x3C 形态封死 </script> 提前闭合（HTML 解析层无标签可成，JS 字面量层值不变），
 * 五字符全覆盖——所有页内插值点统一经此收口（母本 1.1 批教训对齐）。
 */
export function escapeWebText(value: string): string {
  let escaped: string = '';
  for (let i = 0; i < value.length; i++) {
    const ch: string = value.charAt(i);
    if (ch === '<') {
      escaped += '\\x3C';
    } else if (ch === '>') {
      escaped += '\\x3E';
    } else if (ch === '&') {
      escaped += '\\x26';
    } else if (ch === '"') {
      escaped += '\\x22';
    } else if (ch === "'") {
      escaped += '\\x27';
    } else {
      escaped += ch;
    }
  }
  return escaped;
}

/** 口令输入长度钳 4-16：超 16 截断；不足 4 原样返回由调用方拒（母本同口径）。 */
export function clampWebPinInput(raw: string): string {
  return raw.length > 16 ? raw.substring(0, 16) : raw;
}

/**
 * 上传文件名安全判定（Web 53319 与 TLS 53317 上传共用单源）：拒空串、独立
 * '.'/'..' 与路径分隔符（'/' '\\'）——staging joinPath 直拼文件名，含分隔符或
 * 独立父目录引用即穿越落盘根（路径遍历）；独立 '.' 落盘 rename 指向目录自身
 * 失败亦拒。'..' 作子串（如 file..txt）在无分隔符时无穿越能力，放行。
 */
export function isSafeUploadFileName(name: string): boolean {
  return name !== '' && name !== '.' && name !== '..' &&
    name.indexOf('/') < 0 && name.indexOf('\\') < 0;
}

/** 分享页渲染输入（files 下载列表/pinRequired 口令开关/sessionId 页面会话/peerAlias 对端别名）。 */
export interface WebSharePageInput {
  files: WebShareFileView[];
  pinRequired: boolean;
  sessionId: string;
  peerAlias: string;
}

/** 页内上传脚本（静态零插值）：逐文件 prepare-web-upload→upload，ArrayBuffer 定长 body。 */
const WEB_PAGE_SCRIPT: string = `(function () {
  var pinInput = document.getElementById('pin');
  var fileInput = document.getElementById('files');
  var statusEl = document.getElementById('status');
  document.getElementById('send').addEventListener('click', async function () {
    var selected = fileInput.files;
    if (!selected || selected.length === 0) {
      statusEl.textContent = 'No files selected';
      return;
    }
    statusEl.textContent = 'Uploading...';
    try {
      for (var i = 0; i < selected.length; i++) {
        var file = selected[i];
        var pin = pinInput ? pinInput.value : '';
        var prep = await fetch('/api/localsend/v2/prepare-web-upload', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ fileName: file.name, size: file.size, pin: pin })
        });
        if (!prep.ok) {
          statusEl.textContent = 'Prepare failed: ' + prep.status;
          return;
        }
        var meta = await prep.json();
        var buf = await file.arrayBuffer();
        var up = await fetch('/api/localsend/v2/upload?sessionId=' + encodeURIComponent(meta.sessionId) +
          '&fileId=' + encodeURIComponent(meta.fileId) + '&token=' + encodeURIComponent(meta.token),
          { method: 'POST', body: buf });
        if (!up.ok) {
          statusEl.textContent = 'Upload failed: ' + up.status;
          return;
        }
      }
      statusEl.textContent = 'Sent ' + selected.length + ' file(s)';
    } catch (err) {
      statusEl.textContent = 'Failed: ' + err.message;
    }
  });
})();`;

/**
 * 分享页单页 HTML：上传表单（JS fetch 逐文件 prepare-web-upload→upload）+
 * 下载列表锚点+口令输入框 maxlength=16（口令开呈现，口令关无口令表单）。
 * 全部字符串内插值经 escapeWebText（fileName/peerAlias/sessionId/fileId 攻击面
 * 封死）；零外部资源引用（样式与脚本全内联）。
 */
export function renderWebSharePageHtml(input: WebSharePageInput): string {
  const sessionId: string = escapeWebText(input.sessionId);
  const peerAlias: string = escapeWebText(input.peerAlias);
  let pinSection: string = '';
  if (input.pinRequired) {
    pinSection = '<form id="pinForm"><label for="pin">PIN</label>' +
      '<input id="pin" name="pin" type="password" maxlength="16" autocomplete="off"></form>';
  }
  let downloadItems: string = '';
  for (const file of input.files) {
    downloadItems += '<li><a href="/api/localsend/v2/download?sessionId=' + sessionId +
      '&amp;fileId=' + escapeWebText(file.fileId) + '">' + escapeWebText(file.fileName) +
      '</a> (' + file.size + ' B)</li>';
  }
  return '<!DOCTYPE html>\n' +
    '<html lang="en">\n' +
    '<head>\n' +
    '<meta charset="utf-8">\n' +
    '<meta name="viewport" content="width=device-width, initial-scale=1">\n' +
    '<title>AirLane Web Share</title>\n' +
    '<style>\n' +
    'body{font-family:sans-serif;max-width:640px;margin:24px auto;padding:0 16px;color:#222}\n' +
    'h1{font-size:20px}h2{font-size:16px}\n' +
    'input,button{font-size:14px;padding:6px 10px;margin:4px 0}\n' +
    'ul{list-style:none;padding:0}li{padding:4px 0}\n' +
    'a{color:#0a57d0}#status{color:#555}\n' +
    '</style>\n' +
    '</head>\n' +
    '<body>\n' +
    '<h1>AirLane Web Share</h1>\n' +
    '<p>Peer: ' + peerAlias + '</p>\n' +
    pinSection + '\n' +
    '<h2>Upload</h2>\n' +
    '<form id="uploadForm" onsubmit="return false">\n' +
    '<input id="files" type="file" multiple>\n' +
    '<button id="send" type="button">Upload</button>\n' +
    '</form>\n' +
    '<p id="status"></p>\n' +
    '<h2>Downloads</h2>\n' +
    '<ul>' + downloadItems + '</ul>\n' +
    '<script>\n' + WEB_PAGE_SCRIPT + '\n</script>\n' +
    '</body>\n' +
    '</html>\n';
}
