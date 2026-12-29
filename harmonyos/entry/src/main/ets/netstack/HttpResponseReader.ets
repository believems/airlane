/**
 * 出站 HTTP 响应增量读取器（纯逻辑，host 可验）：字节累积＋每连接解析态——
 * 头区 \r\n\r\n 定位后判框（Content-Length 定长／Transfer-Encoding:chunked），
 * chunked 复用 ChunkedFraming 增量解码（每连接持 ChunkedState，逐包喂新增 body
 * 字节零重喂），complete 后整块一次 decodeUtf8（多字节 UTF-8 跨包分裂无损——
 * 消逐包 decodeUtf8 分裂隐患）。CL 框按定长判完取体；无框头齐即完（连接关闭定界）。
 * malformed chunked fail-closed（isMalformed 终态，调用方据 ok=false 处置）。
 */
import { decodeUtf8 } from '../core/Text';
import { ChunkedState, createChunkedState, feedChunked, transferEncodingIsChunked } from './ChunkedFraming';

const CR: number = 0x0d;
const LF: number = 0x0a;
const CONTENT_LENGTH_KEY: string = 'content-length:';
const TRANSFER_ENCODING_KEY: string = 'transfer-encoding:';
/** 响应 body 上限守卫（寄存器/prepare 响应 JSON 远小于此；malformed 防失控）。 */
const RESPONSE_BODY_LIMIT_BYTES: number = 64 * 1024 * 1024;

/** 头体分隔符 \r\n\r\n 字节序定位（返回 body 起点索引，未现 -1）。 */
function indexOfHeaderEnd(buf: Uint8Array): number {
  for (let i: number = 0; i + 3 < buf.length; i += 1) {
    if (buf[i] === CR && buf[i + 1] === LF && buf[i + 2] === CR && buf[i + 3] === LF) {
      return i + 4;
    }
  }
  return -1;
}

/** 字节片顺序拼接。 */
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

export class HttpResponseReader {
  private buf: Uint8Array = new Uint8Array(0);
  private headerEnd: number = -1;
  private statusLine: string = '';
  private headersParsed: boolean = false;
  private chunked: boolean = false;
  private contentLength: number = -1;
  private chunkedState: ChunkedState = createChunkedState();
  private chunkedConsumed: number = 0;
  private decodedParts: Uint8Array[] = [];
  private chunkedDone: boolean = false;
  private malformedFlag: boolean = false;

  /** 喂入一包原始响应字节（累积＋推进解析）。 */
  append(bytes: Uint8Array): void {
    const merged: Uint8Array = new Uint8Array(this.buf.length + bytes.length);
    merged.set(this.buf, 0);
    merged.set(bytes, this.buf.length);
    this.buf = merged;
    this.parseHeadersOnce();
    this.advanceBody();
  }

  private parseHeadersOnce(): void {
    if (this.headersParsed) {
      return;
    }
    const idx: number = indexOfHeaderEnd(this.buf);
    if (idx < 0) {
      return;
    }
    this.headerEnd = idx;
    const headerText: string = decodeUtf8(this.buf.subarray(0, idx));
    const lines: string[] = headerText.split('\r\n');
    this.statusLine = lines.length > 0 ? lines[0] : '';
    let transferEncoding: string = '';
    for (let i: number = 1; i < lines.length; i += 1) {
      const lower: string = lines[i].toLowerCase();
      if (lower.startsWith(CONTENT_LENGTH_KEY)) {
        this.contentLength = Number(lower.substring(CONTENT_LENGTH_KEY.length).trim());
      } else if (lower.startsWith(TRANSFER_ENCODING_KEY)) {
        transferEncoding = lower.substring(TRANSFER_ENCODING_KEY.length).trim();
      }
    }
    this.chunked = transferEncodingIsChunked(transferEncoding);
    this.headersParsed = true;
  }

  private advanceBody(): void {
    if (!this.headersParsed || this.malformedFlag || this.chunkedDone || !this.chunked) {
      return;
    }
    const body: Uint8Array = this.buf.subarray(this.headerEnd);
    if (this.chunkedConsumed >= body.length) {
      return;
    }
    const fresh: Uint8Array = body.subarray(this.chunkedConsumed);
    const result = feedChunked(this.chunkedState, fresh, RESPONSE_BODY_LIMIT_BYTES);
    this.chunkedConsumed += result.consumed;
    if (result.produced.length > 0) {
      this.decodedParts.push(result.produced);
    }
    if (result.status === 'complete') {
      this.chunkedDone = true;
    } else if (result.status === 'malformed') {
      this.malformedFlag = true;
    }
  }

  /** 响应是否收拢完整（chunked 终止符／CL 定长满足／无框头齐；malformed 归终态）。 */
  isComplete(): boolean {
    if (!this.headersParsed) {
      return false;
    }
    if (this.malformedFlag) {
      return true;
    }
    if (this.chunked) {
      return this.chunkedDone;
    }
    if (this.contentLength >= 0) {
      return this.buf.length - this.headerEnd >= this.contentLength;
    }
    return true;
  }

  /** chunked 编码非法终态（fail-closed，调用方 ok=false 处置）。 */
  isMalformed(): boolean {
    return this.malformedFlag;
  }

  /** 状态码（响应行第二段，非法 0）。 */
  statusCode(): number {
    const parts: string[] = this.statusLine.split(' ');
    if (parts.length >= 2) {
      const code: number = Number(parts[1]);
      if (Number.isFinite(code)) {
        return code;
      }
    }
    return 0;
  }

  /**
   * 解码后响应体（complete 后整块一次 decodeUtf8——chunked 取解码字节拼接，
   * CL 取定长体，无框取头后全量；多字节 UTF-8 跨包分裂无损）。
   */
  bodyText(): string {
    if (!this.headersParsed) {
      return '';
    }
    const body: Uint8Array = this.buf.subarray(this.headerEnd);
    if (this.chunked) {
      return decodeUtf8(concatParts(this.decodedParts));
    }
    if (this.contentLength >= 0) {
      return decodeUtf8(body.subarray(0, this.contentLength));
    }
    return decodeUtf8(body);
  }

  /** 原始响应全文（头＋体原文，诊断/错误呈现用；chunked 含框原文）。 */
  rawText(): string {
    return decodeUtf8(this.buf);
  }
}