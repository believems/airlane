/**
 * 传输底座桥纯接口（host 可 import，零 kit 依赖——FakeTransportBridge 注入
 * 面与 TransportBridgeFFI 设备壳共认单源）：事件十类联合＋控制面方法签名
 * ＋配置形态。语义与 types/libairlanetrans/Index.d.ts 契约同构（字段与
 * 判定责任面见 napi_glue.cpp 导出注释）。
 */

export type TransportEventKind =
  'log' | 'request' | 'uploadProgress' | 'uploadSettled' | 'sessionIdleTimeout' |
  'decisionTimeout' | 'outboundOutcome' | 'exchangeFlowCredit' | 'outboundProgress' | 'serverFatal';

export interface TransportLogEvent {
  kind: 'log';
  line: string;
}

export interface TransportRequestEvent {
  kind: 'request';
  reqId: number;
  method: string;
  /** 原始未脱敏 path（路由与请求日志行原封消费，脱敏在打点侧）。 */
  path: string;
  /** raw query 提取的 pin 值（仅字段供给；401 判定责任单源在 ArkTS 安全门）。 */
  submittedPin: string;
  bodyText: string;
  /** bodyText 超限幅时正文所在的 staging 临时文件路径。 */
  bodyTextFile: string;
  bodyTruncated: boolean;
  remoteAddress: string;
}

export interface TransportUploadProgressEvent {
  kind: 'uploadProgress';
  sessionId: string;
  fileId: string;
  percent: number;
}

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

export interface TransportSessionIdleTimeoutEvent {
  kind: 'sessionIdleTimeout';
  sessionId: string;
}

export interface TransportDecisionTimeoutEvent {
  kind: 'decisionTimeout';
  sessionId: string;
  reqId: number;
}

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

export interface TransportExchangeFlowCreditEvent {
  kind: 'exchangeFlowCredit';
  reqId: number;
}

/** fd 直读档出站进度（C++ 逐整数百分点呈报，终了 100；reqId 键合并快照）。 */
export interface TransportOutboundProgressEvent {
  kind: 'outboundProgress';
  reqId: number;
  percent: number;
  /** 已写出正文字节。 */
  bytes: number;
  /** 声明正文总量。 */
  size: number;
}

export interface TransportServerFatalEvent {
  kind: 'serverFatal';
  errorText: string;
}

export type TransportEvent = TransportLogEvent | TransportRequestEvent | TransportUploadProgressEvent |
  TransportUploadSettledEvent | TransportSessionIdleTimeoutEvent | TransportDecisionTimeoutEvent |
  TransportOutboundOutcomeEvent | TransportExchangeFlowCreditEvent | TransportOutboundProgressEvent |
  TransportServerFatalEvent;

export interface TransportServerConfig {
  certPem: string;
  keyPem: string;
  port: number;
}

export interface TransportExchangeSpec {
  address: string;
  port: number;
  certPem: string;
  keyPem: string;
  expectedFingerprint: string;
  requestText: string;
  timeoutMs: number;
}

export interface TransportUploadFdSpec extends TransportExchangeSpec {
  headerText: string;
  sourcePath: string;
  size: number;
}

export interface TransportUploadChunkedSpec extends TransportExchangeSpec {
  headerText: string;
  size: number;
}

export interface TransportSessionFile {
  fileId: string;
  fileName: string;
  sha256: string;
  size: number;
  token: string;
}

/** testRunner errno 分族矩阵结果项（诊断自检面：NetSyscall errno 传播的
 * 设备面回归；不属桥契约，仅设备壳直供）。 */
export interface TransportErrnoMatrixEntry {
  name: string;
  ok: boolean;
  errorText: string;
}

/**
 * 桥契约（控制面方法全部主线程同步发起；出站/决策/落盘结果经事件面回投）：
 * - onEvent：事件监听器登记（C++ 侧单 TSF 注册位——底座契约；ArkTS 侧进程
 *   级扇出：入站路由器/出站客户端/自检台多消费方共存，各登记各收全事件）；
 * - startServer：TLS 服务端起监听（listen 失败 reject）；
 * - stopServer：五步停止序列（停 acceptor→关活跃 fd→join 线程→排空
 *   TSF→释放），期间全事件 NonBlocking 投递口径保持；
 * - respondControl：控制面响应回写（写失败＝连接已关，静默容错）；
 * - registerSession：会话/令牌表登记（prepare 200 后；stagingDir=引擎
 *   stagingRoot 现势）；
 * - cancelSession：摘表＋在途 upload 按取消语义处置（幂等）；
 * - updatePinGate：仅通知语义（enabled 单参；401 判定责任单源在 ArkTS
 *   安全门，PIN 值零跨层）；
 * - exchange/exchangeUpload/exchangeUploadChunked：出站三档（文本/fd 直
 *   读/桥喂兜底；单 exchange 语义，端口候选循环归 ArkTS 编排；fd 直读档
 *   进度以 outboundProgress 事件回投，桥喂档进度由 ArkTS 按供块计量）；
 * - chunkProvide：桥喂档数据供给——true 受理入窗／false 信用窗满拒收
 *   （停推，待 exchangeFlowCredit 事件续推）；
 * - cancelExchange：出站取消（关连接，outcome 按取消收尾）；
 * - setDebugLog：日志事件开关；
 * - discoveryAnnounce/discoveryRecv：BD9 占位方法位（发现层承载面，
 *   调用即 reject）。
 */
export interface TransportBridge {
  onEvent(cb: (event: TransportEvent) => void): void;
  startServer(config: TransportServerConfig): Promise<void>;
  stopServer(): void;
  respondControl(reqId: number, statusCode: number, contentType: string, body: string): void;
  registerSession(sessionId: string, files: TransportSessionFile[], stagingDir: string): void;
  cancelSession(sessionId: string): void;
  updatePinGate(enabled: boolean): void;
  exchange(reqId: number, spec: TransportExchangeSpec): void;
  exchangeUpload(reqId: number, spec: TransportUploadFdSpec): void;
  exchangeUploadChunked(reqId: number, spec: TransportUploadChunkedSpec): void;
  chunkProvide(reqId: number, data: ArrayBuffer): boolean;
  cancelExchange(reqId: number): void;
  setDebugLog(enabled: boolean): void;
  discoveryAnnounce(): Promise<void>;
  discoveryRecv(): Promise<void>;
}
