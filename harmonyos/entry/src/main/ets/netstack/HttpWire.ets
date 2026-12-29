/**
 * HTTP/1.1 线格式纯函数层（LocalSend v2.2 传输面，netstack 逻辑下沉件）：
 * 请求解析（请求行+小写键 headers+Content-Length 定长 body 完整性，不足返回
 * null 等更多分片；无 Content-Length 视 body 空）、响应构造（Content-Length=
 * utf8 字节数+恒 Connection: close）、五端点查询路由、prepare-upload 安全门
 * 判序（400/403/401，403 指纹先于 401 PIN）与响应构造（空接受集视同全拒 403）、
 * upload token 闸。纯函数零设备依赖，host 单测可验。
 */
import { encodeUtf8 } from '../core/Text';
import { DeviceInfo } from '../core/discovery/DeviceInfo';
import { PrepareUploadRequest, PrepareUploadResponse, prepareUploadResponseToJson } from '../core/transfer/ProtocolMessages';
import { AuthorizationDecision, AuthorizationResult } from '../policy/IncomingTransferHandler';
import { inboundRejectStatus } from '../core/security/ReceiverPinGate';

export const V2_API_PREFIX = '/api/localsend/v2/';
// body 上限 1GiB（对齐 AirSend http.rs 先例，决策点 D5 甲）；超限归 400
// （协议状态码族无 413，族内归 400）
export const HTTP_BODY_LIMIT_BYTES = 1073741824;

/** BusinessError 兼容形（code 可选，结构化直依不引入 kit——保 host 纯净）。 */
interface CodedError extends Error {
  code?: number;
}

/**
 * 设备错误消息兜底单源（error: undefined 消音）：BusinessError 常仅 code 无
 * message——message 缺失回落 `code N`，code 亦缺回落 JSON 串，诊断零丢失。
 * 服务器 error/conn error 打点同源消费。
 */
export function errorTextOf(err: Error): string {
  const message: string | undefined = err.message;
  if (message !== undefined && message !== '') {
    return message;
  }
  const coded: CodedError = err as CodedError;
  if (coded.code !== undefined) {
    return `code ${coded.code}`;
  }
  // 裸 Error（无 message 无 code）JSON 串化为空对象 {}——补 name 兜底
  // （错误类型名不丢，如 'TypeError'）
  const serialized: string = JSON.stringify(err);
  return serialized === '{}' ? err.name : serialized;
}

const HTTP_HEADER_END = '\r\n\r\n';

export interface HttpRequestParts {
  method: string;
  path: string;
  headers: Record<string, string>;
  body: string;
}

export interface UploadRoute {
  sessionId: string;
  fileId: string;
  token: string;
}

export interface RouteSecurityInputs {
  fingerprintPresent: boolean;
  pinOk: boolean;
  parsedRequest: PrepareUploadRequest | null;
  bodyBytes: number;
}

export interface PreparedResponse {
  statusCode: number;
  body: string;
}

interface PathParts {
  endpoint: string;
  params: Record<string, string>;
}

/**
 * 请求解析：头区终结（\r\n\r\n）+ Content-Length 定长 body 满足才完整，
 * 否则返回 null（等待更多分片）；无 Content-Length 视 body 空（头区终结即完整）。
 * header 键统一小写；Content-Length 完整性按 utf8 字节数计（非字符串长度）。
 */
export function parseHttpRequest(text: string): HttpRequestParts | null {
  const headerEnd: number = text.indexOf(HTTP_HEADER_END);
  if (headerEnd < 0) {
    return null;
  }
  const headerBlock: string = text.substring(0, headerEnd);
  const lines: string[] = headerBlock.split('\r\n');
  const requestLine: string[] = lines[0].split(' ');
  if (requestLine.length < 2) {
    return null;
  }
  const method: string = requestLine[0];
  const path: string = requestLine[1];
  const headers: Record<string, string> = {};
  let hasContentLength: boolean = false;
  let contentLength: number = 0;
  for (let i = 1; i < lines.length; i++) {
    const line: string = lines[i];
    const colon: number = line.indexOf(':');
    if (colon <= 0) {
      continue;
    }
    const key: string = line.substring(0, colon).trim().toLowerCase();
    const value: string = line.substring(colon + 1).trim();
    headers[key] = value;
    if (key === 'content-length') {
      hasContentLength = true;
      contentLength = Number(value);
    }
  }
  const bodyPart: string = text.substring(headerEnd + 4);
  let body: string = '';
  if (hasContentLength) {
    if (!Number.isFinite(contentLength) || contentLength < 0) {
      return null;
    }
    if (encodeUtf8(bodyPart).length < contentLength) {
      return null;
    }
    body = bodyPart;
  }
  const parts: HttpRequestParts = { method: method, path: path, headers: headers, body: body };
  return parts;
}

/**
 * 请求构造（出站三请求共用）：请求行 + Host + Connection: close；非 GET 带
 * Content-Type + Content-Length（body utf8 字节数）；GET 无 body 不带
 * Content-Type/Length。
 */
export function buildHttpRequest(method: string, host: string, port: number, path: string,
  contentType: string, body: string): string {
  const requestLine: string = `${method} ${path} HTTP/1.1\r\nHost: ${host}:${port}\r\n`;
  if (method === 'GET') {
    return `${requestLine}Connection: close\r\n\r\n`;
  }
  const bodyBytes: number = encodeUtf8(body).length;
  return `${requestLine}Content-Type: ${contentType}\r\nContent-Length: ${bodyBytes}\r\n` +
    `Connection: close\r\n\r\n${body}`;
}

function httpStatusText(status: number): string {
  switch (status) {
    case 200: return 'OK';
    case 204: return 'No Content';
    case 400: return 'Bad Request';
    case 401: return 'Unauthorized';
    case 403: return 'Forbidden';
    case 404: return 'Not Found';
    case 409: return 'Conflict';
    case 422: return 'Unprocessable Entity';
    case 429: return 'Too Many Requests';
    case 500: return 'Internal Server Error';
    default: return 'Unknown';
  }
}

/**
 * 响应构造：状态行 + Content-Type + Content-Length（body utf8 字节数）+
 * Connection: close（默认无 keepalive，逐请求即关）。
 */
export function buildHttpResponse(status: number, contentType: string, body: string): string {
  const bodyBytes: number = encodeUtf8(body).length;
  return `HTTP/1.1 ${status} ${httpStatusText(status)}\r\nContent-Type: ${contentType}\r\n` +
    `Content-Length: ${bodyBytes}\r\nConnection: close\r\n\r\n${body}`;
}

function parseQueryParams(query: string): Record<string, string> {
  const params: Record<string, string> = {};
  if (query === '') {
    return params;
  }
  const pairs: string[] = query.split('&');
  for (const pair of pairs) {
    if (pair === '') {
      continue;
    }
    const eq: number = pair.indexOf('=');
    if (eq <= 0) {
      continue;
    }
    const key: string = pair.substring(0, eq);
    let value: string = pair.substring(eq + 1);
    try {
      value = decodeURIComponent(value);
    } catch (err) {
      // 非法百分号编码保留原值（路由层按值匹配，不因此崩）
    }
    params[key] = value;
  }
  return params;
}

function getParam(params: Record<string, string>, key: string): string | null {
  const keys: string[] = Object.keys(params);
  if (!keys.includes(key)) {
    return null;
  }
  return params[key];
}

function splitPath(path: string): PathParts {
  const qIndex: number = path.indexOf('?');
  const base: string = qIndex >= 0 ? path.substring(0, qIndex) : path;
  const query: string = qIndex >= 0 ? path.substring(qIndex + 1) : '';
  let endpoint: string = base;
  if (base.startsWith(V2_API_PREFIX)) {
    endpoint = base.substring(V2_API_PREFIX.length);
  }
  const parts: PathParts = { endpoint: endpoint, params: parseQueryParams(query) };
  return parts;
}

/**
 * upload 路由：解析 /upload?sessionId=&fileId=&token= 三参，缺参/空值 null。
 */
export function uploadRequestRoute(path: string): UploadRoute | null {
  const parts: PathParts = splitPath(path);
  if (parts.endpoint !== 'upload' && parts.endpoint !== '/upload') {
    return null;
  }
  const sessionId: string | null = getParam(parts.params, 'sessionId');
  const fileId: string | null = getParam(parts.params, 'fileId');
  const token: string | null = getParam(parts.params, 'token');
  if (sessionId === null || fileId === null || token === null) {
    return null;
  }
  if (sessionId === '' || fileId === '' || token === '') {
    return null;
  }
  const route: UploadRoute = { sessionId: sessionId, fileId: fileId, token: token };
  return route;
}

/**
 * cancel 路由：解析 /cancel?sessionId=，缺参/空值 null。
 */
export function cancelRequestRoute(path: string): string | null {
  const parts: PathParts = splitPath(path);
  if (parts.endpoint !== 'cancel' && parts.endpoint !== '/cancel') {
    return null;
  }
  const sessionId: string | null = getParam(parts.params, 'sessionId');
  if (sessionId === null || sessionId === '') {
    return null;
  }
  return sessionId;
}

/**
 * prepare-upload 安全门判序（B 稿 §7）：body 超限→400（族内无 413）；
 * 解析失败→400；其后 403/401/0 判序委托 inboundRejectStatus 单源
 * （403 指纹先于 401 PIN 先于门卫，消除双份判序实现）。
 */
export function routePrepareUploadSecurity(inputs: RouteSecurityInputs): number {
  if (inputs.bodyBytes > HTTP_BODY_LIMIT_BYTES) {
    return 400;
  }
  if (inputs.parsedRequest === null) {
    return 400;
  }
  return inboundRejectStatus(inputs.fingerprintPresent, inputs.pinOk);
}

/**
 * GET /info 路由前缀匹配：带 query 的旧发现路由（/info?…）亦命中不 404。
 */
export function isInfoRequestPath(path: string): boolean {
  return path.startsWith(V2_API_PREFIX + 'info');
}

/**
 * Content-Length 合法性守卫：有限非负且不超 body 上限才接受（非法→400 断，
 * 防 NaN 挂死收拢与恶意无限 body 撑爆）。
 */
export function contentLengthAcceptable(contentLength: number): boolean {
  return Number.isFinite(contentLength) && contentLength >= 0 && contentLength <= HTTP_BODY_LIMIT_BYTES;
}

/**
 * 入站指纹就绪等待（fail-closed）：await 证书指纹 Promise，超时/失败置空串
 * ——空指纹经 fingerprintsMatch 恒不匹配→prepare-upload 403（安全方向不降级）。
 * 受控 Promise 注入可 host 复现「指纹未就绪→挂起待 resolve」竞态。
 */
export async function awaitFingerprintFailClosed(pending: Promise<string>, timeoutMs: number): Promise<string> {
  let timerId: number = -1;
  const timeout: Promise<string> = new Promise<string>((resolve: (value: string) => void): void => {
    timerId = setTimeout((): void => {
      resolve('');
    }, timeoutMs);
  });
  // 失败置空（reject 不上抛）；与超时竞速，先到者定值
  const guarded: Promise<string> = pending.catch((): string => '');
  try {
    return await Promise.race([guarded, timeout]);
  } finally {
    if (timerId >= 0) {
      clearTimeout(timerId);
    }
  }
}

/**
 * prepare-upload 响应构造：REJECT 或 acceptedFiles 空集→403 空体（空接受集
 * 视同全拒——macOS 母本 HTTPTransferServer allowed=false→finishDeclined+403
 * 拒收口径，只读语义参考）；ACCEPT/ACCEPT_PARTIAL→200+sessionId+被接受文件
 * id→token 映射（部分接收=子集 token，protocol.md「只回接受的文件 token」）。
 */
export function buildPrepareUploadResponse(authorization: AuthorizationResult, sessionId: string): PreparedResponse {
  if (authorization.decision === AuthorizationDecision.REJECT || authorization.acceptedFiles.length === 0) {
    const rejected: PreparedResponse = { statusCode: 403, body: '' };
    return rejected;
  }
  const files: Record<string, string> = {};
  for (const file of authorization.acceptedFiles) {
    files[file.fileId] = file.token;
  }
  const resp: PrepareUploadResponse = { sessionId: sessionId, files: files };
  const accepted: PreparedResponse = { statusCode: 200, body: prepareUploadResponseToJson(resp) };
  return accepted;
}

/**
 * register 响应构造（protocol.md「双向」+ macOS 母本 HTTPTransferServer register
 * 200+RegisterDto 同形态，只读语义参考）：对端信息可解析→200+本机 DeviceInfo
 * JSON（回应方亦出示自身信息）；不可解析→400 空体。
 */
export function buildRegisterResponse(parsed: DeviceInfo | null, ownInfoPayload: string): PreparedResponse {
  if (parsed === null) {
    const bad: PreparedResponse = { statusCode: 400, body: '' };
    return bad;
  }
  const ok: PreparedResponse = { statusCode: 200, body: ownInfoPayload };
  return ok;
}

/**
 * register 应用层 payload 身份闸判定（macOS 母本语义）：不索取客户端证书，
 * 身份取 register payload 自述指纹，空/纯空白→403 fail-closed（防把缺失当吻合），
 * 非空→0 放行。netstack 服务端无「强制呈现＋免链校验」中间档，证书指纹比对不可行，
 * 钉扎退 payload 自述（protocol.md 注记）；出向 clientCert 呈现保 Win 应用层闸互操作。
 */
export function registerPayloadRejectStatus(payloadFingerprint: string): number {
  return payloadFingerprint.trim() === '' ? 403 : 0;
}

/**
 * upload token 闸：会话存在 + 文件在接受集 + token 匹配（409/400 判定前置）。
 */
export function uploadTokenValid(sessionId: string, fileId: string, token: string,
  activeTokens: Map<string, Map<string, string>>): boolean {
  const session: Map<string, string> | undefined = activeTokens.get(sessionId);
  if (session === undefined) {
    return false;
  }
  const expected: string | undefined = session.get(fileId);
  if (expected === undefined) {
    return false;
  }
  return expected === token;
}
