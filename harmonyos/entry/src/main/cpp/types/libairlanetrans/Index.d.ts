/**
 * libairlanetrans.so napi 导出面类型声明（与 cpp/transport/napi_glue.cpp
 * 注册面一致）：onEvent 单 TSF 注册制（全事件 NonBlocking 投递，事件十类
 * 全 string/number/boolean 字段）；控制面 14 方法（12 实义＋
 * discoveryAnnounce/discoveryRecv 两 BD9 占位——最小占位签名，调用即
 * reject）。PIN 值仅随 request 事件 submittedPin 字段供给（401 判定责任
 * 单源在 ArkTS 安全门）。
 */

/** 诊断日志事件（C++ 投递前完成脱敏）。 */
export interface TransportLogEvent {
  kind: 'log';
  line: string;
}

/** 控制面请求整块上抛（path 原始未脱敏；bodyText 超限改携 bodyTextFile）。 */
export interface TransportRequestEvent {
  kind: 'request';
  reqId: number;
  method: string;
  path: string;
  submittedPin: string;
  bodyText: string;
  bodyTextFile: string;
  bodyTruncated: boolean;
  remoteAddress: string;
}

/** upload 增量进度（≥5% 步进＋99 钳，C++ 单源）。 */
export interface TransportUploadProgressEvent {
  kind: 'uploadProgress';
  sessionId: string;
  fileId: string;
  percent: number;
}

/** upload 终态（completed/oversize/error×reason 族；终态必达）。 */
export interface TransportUploadSettledEvent {
  kind: 'uploadSettled';
  sessionId: string;
  fileId: string;
  outcome: 'completed' | 'oversize' | 'error';
  statusCode: number;
  reason: string;
  finalPath: string;
  size: number;
  sha256Hex: string;
  sha256Matched: boolean;
  renamed: boolean;
}

/** 会话空闲回收终态（300s，onFailed(session_idle_timeout) 消费）。 */
export interface TransportSessionIdleTimeoutEvent {
  kind: 'sessionIdleTimeout';
  sessionId: string;
}

/** 决策回传超时（60s C++ 单源；reqId 供 ArkTS 待决请求表回查）。 */
export interface TransportDecisionTimeoutEvent {
  kind: 'decisionTimeout';
  sessionId: string;
  reqId: number;
}

/** 出站 exchange 结果（ExchangeOutcome 同构）。 */
export interface TransportOutboundOutcomeEvent {
  kind: 'outboundOutcome';
  reqId: number;
  ok: boolean;
  statusCode: number;
  responseText: string;
  bodyText: string;
  errorText: string;
  timedOut: boolean;
  fingerprintHex: string;
  fingerprintMatches: boolean;
}

/** 兜底桥喂档信用窗空出通知（收到即续推 chunkProvide）。 */
export interface TransportExchangeFlowCreditEvent {
  kind: 'exchangeFlowCredit';
  reqId: number;
}

/** fd 直读档出站进度（逐整数百分点呈报，终了 100；reqId 键合并快照）。 */
export interface TransportOutboundProgressEvent {
  kind: 'outboundProgress';
  reqId: number;
  percent: number;
  bytes: number;
  size: number;
}

/** acceptor 致命判死（引擎 error 态呈现，可走重启路径）。 */
export interface TransportServerFatalEvent {
  kind: 'serverFatal';
  errorText: string;
}

export type TransportEvent = TransportLogEvent | TransportRequestEvent | TransportUploadProgressEvent |
  TransportUploadSettledEvent | TransportSessionIdleTimeoutEvent | TransportDecisionTimeoutEvent |
  TransportOutboundOutcomeEvent | TransportExchangeFlowCreditEvent | TransportOutboundProgressEvent |
  TransportServerFatalEvent;

/** TLS 服务端起监听配置（listen 失败 reject）。 */
export interface TransportServerConfig {
  certPem: string;
  keyPem: string;
  port: number;
}

/** 出站 exchange 规格（connect→指纹自比→发送→收拢→outcome 事件）。 */
export interface TransportExchangeSpec {
  address: string;
  port: number;
  certPem: string;
  keyPem: string;
  expectedFingerprint: string;
  requestText: string;
  timeoutMs: number;
}

/** 出站上传 exchange 规格（源 fd 直读流送）。 */
export interface TransportUploadFdSpec extends TransportExchangeSpec {
  headerText: string;
  sourcePath: string;
  size: number;
}

/** 兜底桥喂档规格（ArkTS chunkProvide 供块）。 */
export interface TransportUploadChunkedSpec extends TransportExchangeSpec {
  headerText: string;
  size: number;
}

/** 会话登记文件项（prepare 200 后 registerSession 回传）。 */
export interface TransportSessionFile {
  fileId: string;
  fileName: string;
  sha256: string;
  size: number;
  token: string;
}

/** testRunner errno 分族矩阵结果项（诊断自检面：ECONNREFUSED/EPIPE/
 * EACCES/EMFILE 各族经 NetSyscall 传播为 -errno 的设备面回归）。 */
export interface TransportErrnoMatrixEntry {
  name: string;
  ok: boolean;
  errorText: string;
}

export function onEvent(cb: (event: TransportEvent) => void): void;
export function startServer(config: TransportServerConfig): Promise<void>;
export function stopServer(): void;
export function respondControl(reqId: number, statusCode: number, contentType: string, body: string): void;
export function registerSession(sessionId: string, files: TransportSessionFile[], stagingDir: string): void;
export function cancelSession(sessionId: string): void;
export function updatePinGate(enabled: boolean): void;
export function exchange(reqId: number, spec: TransportExchangeSpec): void;
export function exchangeUpload(reqId: number, spec: TransportUploadFdSpec): void;
export function exchangeUploadChunked(reqId: number, spec: TransportUploadChunkedSpec): void;
export function chunkProvide(reqId: number, data: ArrayBuffer): boolean;
export function cancelExchange(reqId: number): void;
export function setDebugLog(enabled: boolean): void;
export function testRunner(): TransportErrnoMatrixEntry[];
export function discoveryAnnounce(): Promise<void>;
export function discoveryRecv(): Promise<void>;
