/**
 * chunked 传输编码分帧（RFC 7230 §4.1，纯函数增量解码，host 可验）：
 * Transfer-Encoding:chunked body 逐块收拢——chunk-size(16 进制[;chunk-ext])CRLF
 * chunk-data CRLF 重复至 last-chunk(0[;ext]CRLF)+trailer-section(空行终结)。
 * 增量 feed 跨包分块（size 行/data/data-CRLF/trailer 各相跨包续接）；终止符
 * 0\r\n\r\n 正确消费为 body 一部分（不当独立请求线，防终止符被误解析为新请求）；
 * malformed（非法 hex size/缺 CRLF/解码 body 超上限）fail-closed。与 Content-Length
 * 双框时 TE:chunked 优先（RFC 7230 §3.3.3 防 request smuggling，CL 忽略归调用方）。
 * 状态机相：size→data→dataCrlf→size…→(size=0)trailer→(空行)done；error 终态。
 */
/** 解码相（size 行/data 字节/data 后 CRLF/trailer 行/完成/错误）。 */
export type ChunkedPhase = 'size' | 'data' | 'dataCrlf' | 'trailer' | 'done' | 'error';

/** 增量解码状态（跨 feed 续接；调用方每连接持一份）。 */
export interface ChunkedState {
  phase: ChunkedPhase;
  /** 当前 chunk data 剩余待读字节。 */
  remaining: number;
  /** size/trailer 行已累积前缀（ASCII，跨包续接）。 */
  line: string;
  /** size/trailer 行末孤立 CR 待 LF 续接（跨包 CRLF；消费全输入零回持）。 */
  linePendingCR: boolean;
  /** dataCrlf 相已匹配的 CRLF 前缀字节数（0/1，跨包续接）。 */
  crlfMatched: number;
  /** 已解码 body 总字节（上限守卫单源）。 */
  decodedTotal: number;
}

/** 新建解码状态（size 相起点）。 */
export function createChunkedState(): ChunkedState {
  const state: ChunkedState = {
    phase: 'size', remaining: 0, line: '', linePendingCR: false, crlfMatched: 0, decodedTotal: 0
  };
  return state;
}

/** 单次 feed 结果：status 三态＋本次新解码 body 字节＋本次消费输入字节数。 */
export interface ChunkedFeedResult {
  status: 'need-more' | 'complete' | 'malformed';
  produced: Uint8Array;
  consumed: number;
}

const CR: number = 0x0d;
const LF: number = 0x0a;

/** 字节片顺序拼接（零拷贝视图聚合）。 */
function concatParts(parts: Uint8Array[]): Uint8Array {
  let total: number = 0;
  for (const part of parts) {
    total += part.length;
  }
  const out: Uint8Array = new Uint8Array(total);
  let offset: number = 0;
  for (const part of parts) {
    out.set(part, offset);
    offset += part.length;
  }
  return out;
}

/**
 * chunk-size 行解析（纯函数）：1*HEXDIG [;chunk-ext]，前导零合法；非法 hex/空/
 * 负值归 -1（malformed）。chunk-ext（;后）忽略不消费语义。十进制溢出守卫
 * （超 Number 安全整数归 -1，防 remaining 失真）。
 */
export function parseChunkSize(line: string): number {
  const semi: number = line.indexOf(';');
  const sizeToken: string = (semi >= 0 ? line.substring(0, semi) : line).trim();
  if (sizeToken.length === 0) {
    return -1;
  }
  let value: number = 0;
  for (let i: number = 0; i < sizeToken.length; i += 1) {
    const code: number = sizeToken.charCodeAt(i);
    let digit: number;
    if (code >= 0x30 && code <= 0x39) {
      digit = code - 0x30;
    } else if (code >= 0x61 && code <= 0x66) {
      digit = code - 0x61 + 10;
    } else if (code >= 0x41 && code <= 0x46) {
      digit = code - 0x41 + 10;
    } else {
      return -1;
    }
    value = value * 16 + digit;
    if (value > Number.MAX_SAFE_INTEGER) {
      return -1;
    }
  }
  return value;
}

/**
 * 增量喂入原始 body 字节（头区后），推进状态机解码 chunked。一次 feed 处理尽可能
 * 多的输入（跨多 chunk），返回本次新解码字节（流式喂入/收拢）与消费字节数。
 * complete=last-chunk+trailer 空行已消费；malformed=非法编码/超限（fail-closed）；
 * need-more=输入耗尽待更多分片。done/error 终态后再 feed 零消费（幂等）。
 */
export function feedChunked(state: ChunkedState, input: Uint8Array, limit: number): ChunkedFeedResult {
  const parts: Uint8Array[] = [];
  let pos: number = 0;
  while (pos < input.length && state.phase !== 'done' && state.phase !== 'error') {
    if (state.phase === 'size' || state.phase === 'trailer') {
      // 逐字节累积行，linePendingCR 跨包续接 CRLF（消费全输入零回持，调用方免缓冲）
      while (pos < input.length) {
        const byte: number = input[pos];
        if (state.linePendingCR) {
          state.linePendingCR = false;
          if (byte === LF) {
            pos += 1;
            const line: string = state.line;
            state.line = '';
            if (state.phase === 'size') {
              const size: number = parseChunkSize(line);
              if (size < 0) {
                state.phase = 'error';
                break;
              }
              if (size === 0) {
                state.phase = 'trailer';
              } else {
                if (state.decodedTotal + size > limit) {
                  state.phase = 'error';
                  break;
                }
                state.remaining = size;
                state.phase = 'data';
              }
            } else if (line === '') {
              // trailer-section 空行终结；非空 trailer 头忽略（LocalSend 无 trailer 语义）
              state.phase = 'done';
            }
            break;
          }
          // 孤立 CR 非 CRLF：CR 归行内容（size 行含 CR 必 malformed），续处理当前字节
          state.line += '\r';
        }
        if (byte === CR) {
          state.linePendingCR = true;
        } else {
          state.line += String.fromCharCode(byte);
        }
        pos += 1;
      }
    } else if (state.phase === 'data') {
      const take: number = Math.min(state.remaining, input.length - pos);
      if (take > 0) {
        parts.push(input.subarray(pos, pos + take));
        state.decodedTotal += take;
        state.remaining -= take;
        pos += take;
      }
      if (state.remaining === 0) {
        state.phase = 'dataCrlf';
        state.crlfMatched = 0;
      }
    } else {
      // dataCrlf：chunk-data 后必随 CRLF（跨包续接 crlfMatched）
      while (pos < input.length && state.crlfMatched < 2) {
        const expect: number = state.crlfMatched === 0 ? CR : LF;
        if (input[pos] !== expect) {
          state.phase = 'error';
          break;
        }
        state.crlfMatched += 1;
        pos += 1;
      }
      if (state.phase === 'error') {
        break;
      }
      if (state.crlfMatched === 2) {
        state.phase = 'size';
        state.line = '';
      }
    }
  }
  const status: 'need-more' | 'complete' | 'malformed' =
    state.phase === 'done' ? 'complete' : (state.phase === 'error' ? 'malformed' : 'need-more');
  const result: ChunkedFeedResult = { status: status, produced: concatParts(parts), consumed: pos };
  return result;
}

/**
 * 请求头 Transfer-Encoding:chunked 判定（纯函数，大小写不敏感）：值含 chunked
 * 编码即真（RFC 7230 传输编码末位须 chunked；LocalSend 客户端单 chunked 形态）。
 * 与 Content-Length 共存时调用方据本判定优先 chunked（CL 忽略防 smuggling）。
 */
export function transferEncodingIsChunked(headerValue: string): boolean {
  return headerValue.toLowerCase().split(',').some((token: string): boolean => token.trim() === 'chunked');
}

/** body 框决策结果：useChunked 框选＋有效 Content-Length（chunked 时 -1＝CL 忽略）。 */
export interface BodyFraming {
  useChunked: boolean;
  contentLength: number;
}

/**
 * CL 共存优先序（纯函数，RFC 7230 §3.3.3）：Transfer-Encoding:chunked 与
 * Content-Length 共存时 chunked 优先、CL 忽略（防 request smuggling——双框歧义
 * 致前后端解析不一）；无 chunked 则 Content-Length 定长框原样透传。
 */
export function resolveBodyFraming(teChunked: boolean, contentLength: number): BodyFraming {
  if (teChunked) {
    const framing: BodyFraming = { useChunked: true, contentLength: -1 };
    return framing;
  }
  const framing: BodyFraming = { useChunked: false, contentLength: contentLength };
  return framing;
}