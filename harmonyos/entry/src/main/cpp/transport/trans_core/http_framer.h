#ifndef AIRLANETRANS_TRANS_CORE_HTTP_FRAMER_H
#define AIRLANETRANS_TRANS_CORE_HTTP_FRAMER_H

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>

namespace airlanetrans {

// ── chunked 增量解码（RFC 7230 §4.1）────────────────────────────

/** chunk-size 行解析：1*HEXDIG [;chunk-ext]，前导零合法；非法 hex/空/溢出归 -1。 */
int64_t ParseChunkSize(const std::string& line);

/** Transfer-Encoding 值含 chunked 判定（大小写不敏感，逗号分列表）。 */
bool TransferEncodingIsChunked(const std::string& headerValue);

/** body 框决策：useChunked 框选＋有效 Content-Length（chunked 时 -1＝CL 忽略）。 */
struct BodyFraming {
  bool useChunked = false;
  int64_t contentLength = -1;
};
/** CL 共存优先序：chunked 与 CL 共存时 chunked 优先、CL 忽略（防 smuggling）。 */
BodyFraming ResolveBodyFraming(bool teChunked, int64_t contentLength);

/**
 * chunked 增量解码状态机（相位：size→data→dataCrlf→size…→(size=0)trailer
 * →(空行)done；error 终态）。跨包续接（size 行/data/data-CRLF/trailer 各相
 * 跨包、孤立 CR 归行内容、CRLF 前缀跨包匹配）；终止符 0\r\n\r\n 归 body
 * 消费（不当独立请求线）；malformed（非法 hex/缺 CRLF/解码超上限）
 * fail-closed；done/error 后 Feed 零消费（幂等）。
 */
class ChunkedDecoder {
public:
  enum class Phase { kSize, kData, kDataCrlf, kTrailer, kDone, kError };
  enum class Status { kNeedMore, kComplete, kMalformed };

  struct Result {
    Status status = Status::kNeedMore;
    /** 本次消费输入字节数。 */
    size_t consumed = 0;
  };

  ChunkedDecoder() = default;

  /**
   * 喂入原始 body 字节（头区后），推进状态机；解码出的 body 字节经 sink
   * 逐段投递（跨段拼接归调用方）。decodedLimit 为解码 body 总量上限
   * （超限 malformed fail-closed）。
   */
  Result Feed(const uint8_t* input, size_t length, uint64_t decodedLimit,
              const std::function<void(const uint8_t*, size_t)>& sink);

  bool Done() const { return phase_ == Phase::kDone; }
  bool Error() const { return phase_ == Phase::kError; }
  /** 已解码 body 总字节（上限守卫单源）。 */
  uint64_t DecodedTotal() const { return decodedTotal_; }

private:
  void FeedLinePhase(const uint8_t* input, size_t length, size_t& pos, uint64_t decodedLimit);
  void FeedDataPhase(const uint8_t* input, size_t length, size_t& pos,
                     const std::function<void(const uint8_t*, size_t)>& sink);
  void FeedDataCrlfPhase(const uint8_t* input, size_t length, size_t& pos);

  Phase phase_ = Phase::kSize;
  uint64_t remaining_ = 0;
  std::string line_;
  bool linePendingCR_ = false;
  int crlfMatched_ = 0;
  uint64_t decodedTotal_ = 0;
};

// ── 入站请求帧（请求行＋headers＋CL 定长/chunked 双框）──────────

struct FramedRequestHead {
  std::string method;
  std::string path;
  /** 有效定长（无 CL 与 chunked 忽略均为 -1）。 */
  int64_t contentLength = -1;
  bool chunked = false;
};

/**
 * 入站请求增量帧解析：头区 \r\n\r\n 定位后一次解析（method/path/CL/TE，
 * 键小写），body 双框收拢——CL 定长（无 CL 视 body 空，头齐即完）与
 * chunked 增量（共享 ChunkedDecoder）；CL 非法（非十进制/负/超上限）与
 * 头区超限 fail-closed（HeadInvalid→400 断）；chunked malformed fail-closed
 * （Malformed→400 断）；body 字节经 sink 流式投递（upload 直落盘、控制面
 * 收拢由调用方选择）；CL 框 body 收满后继续投递（超定长拒收归上传流编
 * 排）；总量上限守卫（头区未终结按已收字节计，头区后按 body 字节计）。
 */
class RequestFramer {
public:
  enum class Status {
    kNeedMore,       // 头区未收齐/body 未收满，待更多分片
    kHeadReady,      // 头区收齐（本次 Feed 完成 head 解析，进入 body 相）
    kHeadInvalid,    // CL 非法/头区超限 → 400 断（fail-closed）
    kBodyOverLimit,  // body 总量超上限 → 400 断（守卫拒收）
    kBodyComplete,   // body 收拢完整（CL 定长满足/chunked 终结/无框头齐）
    kMalformed,      // chunked 解码失败 → 400 断（fail-closed）
  };

  RequestFramer() = default;

  /**
   * 喂入一包原始请求字节：未收满时返回 kNeedMore；head 解析完成的那次
   * 调用返回 kHeadReady（head 字段此后可读）；body 完成时返回
   * kBodyComplete（chunked 终结后 Feed 幂等——零消费零投递；CL 框完成后
   * 继续投递超收字节供上传流拒收判定）。
   */
  Status Feed(const uint8_t* data, size_t length,
              const std::function<void(const uint8_t*, size_t)>& bodySink);

  bool HeadReady() const { return headReady_; }
  /** HeadInvalid/kBodyOverLimit/kMalformed 任一即失败（调用方 400 断）。 */
  bool Failed() const;
  bool BodyComplete() const { return bodyComplete_; }
  const FramedRequestHead& Head() const { return head_; }
  /** 头区字节数（含终结空行；head 就绪后有效）。 */
  size_t HeaderEnd() const { return headerEnd_; }
  /** body 相已收原始字节（头区后；CL 框超收亦计入）。 */
  uint64_t RawBodyBytes() const { return rawBodyBytes_; }

private:
  Status TryParseHead(const std::function<void(const uint8_t*, size_t)>& bodySink,
                      size_t leftoverLength, const uint8_t* leftover);

  std::string buffer_;
  bool headReady_ = false;
  bool bodyComplete_ = false;
  Status failState_ = Status::kNeedMore;
  size_t headerEnd_ = 0;
  uint64_t rawBodyBytes_ = 0;
  FramedRequestHead head_;
  ChunkedDecoder chunked_;
};

// ── 出站响应帧（状态行＋headers＋CL/chunked 双框收拢）──────────

/**
 * 出站 HTTP 响应增量读取器：字节累积＋头区 \r\n\r\n 定位后判框（CL 定长
 * ／TE:chunked）；chunked 共享 ChunkedDecoder 增量解码；CL 非法 fail-closed
 * （Malformed 终态，调用方按失败处置——不悬等）；malformed 亦终态
 * （IsComplete 为 true）；无框头齐即完（连接关闭定界）。收拢上限
 * kResponseBodyLimitBytes（超限 malformed fail-closed 防失控）。
 */
class ResponseFramer {
public:
  ResponseFramer() = default;

  /** 喂入一包原始响应字节（累积＋推进解析；Complete 后零积累）。 */
  void Append(const uint8_t* data, size_t length);

  /** 收拢完整（chunked 终结/CL 满足/无框头齐；malformed 归终态）。 */
  bool IsComplete() const;
  bool IsMalformed() const { return malformed_; }
  /** 状态码（响应行第二段，非法 0）。 */
  int StatusCode() const;
  /** 解码后响应体（chunked 取解码字节拼接/CL 取定长体/无框取头后全量）。 */
  std::string BodyText() const;
  /** 原始响应全文（头＋体原文，诊断/错误呈现用；chunked 含框原文）。 */
  std::string RawText() const { return buffer_; }

private:
  void ParseHeadersOnce();
  void AdvanceChunkedBody();

  std::string buffer_;
  size_t headerEnd_ = 0;
  bool headersParsed_ = false;
  std::string statusLine_;
  bool chunked_ = false;
  int64_t contentLength_ = -1;
  ChunkedDecoder chunkedState_;
  size_t chunkedConsumed_ = 0;
  std::string decodedBody_;
  bool chunkedDone_ = false;
  bool malformed_ = false;
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_CORE_HTTP_FRAMER_H
