/**
 * 出站 exchange 结果契约（编排域类型，零 kit 依赖）：ok 判定（2xx 档归
 * 消费方 HttpWire 纯函数）/指纹自比呈现/状态码/原始响应全文与解码体/错误
 * 呈文/超时标记。底座 outboundOutcome 事件字段与之同构（TransportGlue 封送）。
 */
export interface ExchangeOutcome {
  ok: boolean;
  fingerprintHex: string;
  fingerprintMatches: boolean;
  statusCode: number;
  /** 原始响应全文（头＋体原文，诊断/错误呈现用）。 */
  responseText: string;
  /** 解码后响应体（chunked 解码／CL 定长取体，complete 后整块一次解码——供 JSON 解析）。 */
  bodyText: string;
  errorText: string;
  timedOut: boolean;
}
