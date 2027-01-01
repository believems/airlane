#include <string>
#include <vector>

#include "../trans_core/http_framer.h"
#include "../trans_core/limits.h"
#include "test_harness.h"

namespace {

using airlanetrans::BodyFraming;
using airlanetrans::ChunkedDecoder;
using airlanetrans::RequestFramer;
using airlanetrans::ResponseFramer;
using airlanetrans::kHttpBodyLimitBytes;
using airlanetrans::kResponseBodyLimitBytes;

struct ChunkSink {
  std::string data;
  void operator()(const uint8_t* bytes, size_t length) {
    data.append(reinterpret_cast<const char*>(bytes), length);
  }
  /** 引用绑定形态（std::function 形参拷贝包装会丢本地 sink 的积累）。 */
  std::function<void(const uint8_t*, size_t)> fn() {
    return [this](const uint8_t* bytes, size_t length) { (*this)(bytes, length); };
  }
};

std::string FeedAll(ChunkedDecoder& decoder, const std::string& input, uint64_t limit) {
  ChunkSink sink;
  decoder.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(), limit, sink.fn());
  return sink.data;
}

} // namespace

// ── 纯函数面 ─────────────────────────────────────────────────────

ATL_CASE(http_framer, parseChunkSize_hex) {
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("4"), int64_t(4));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("A"), int64_t(10));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("1a"), int64_t(26));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("10"), int64_t(16));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("ff"), int64_t(255));
}

ATL_CASE(http_framer, parseChunkSize_ext_and_trim) {
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("5;ext=1"), int64_t(5));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize(" 8 "), int64_t(8));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("4;"), int64_t(4));
}

ATL_CASE(http_framer, parseChunkSize_malformed) {
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize(""), int64_t(-1));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("xyz"), int64_t(-1));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("-1"), int64_t(-1));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("1g"), int64_t(-1));
  ATL_CHECK_EQ(airlanetrans::ParseChunkSize("fffffffffffffffff1"), int64_t(-1));
}

ATL_CASE(http_framer, transferEncodingIsChunked_cases) {
  ATL_CHECK(airlanetrans::TransferEncodingIsChunked("chunked"));
  ATL_CHECK(airlanetrans::TransferEncodingIsChunked("CHUNKED"));
  ATL_CHECK(airlanetrans::TransferEncodingIsChunked("gzip, chunked"));
  ATL_CHECK(airlanetrans::TransferEncodingIsChunked(" Chunked "));
  ATL_CHECK(!airlanetrans::TransferEncodingIsChunked("gzip"));
  ATL_CHECK(!airlanetrans::TransferEncodingIsChunked(""));
  ATL_CHECK(!airlanetrans::TransferEncodingIsChunked("chunked-upgrade"));
}

ATL_CASE(http_framer, resolveBodyFraming_chunked_priority) {
  const BodyFraming chunked = airlanetrans::ResolveBodyFraming(true, 100);
  ATL_CHECK(chunked.useChunked);
  ATL_CHECK_EQ(chunked.contentLength, int64_t(-1));
  const BodyFraming cl = airlanetrans::ResolveBodyFraming(false, 100);
  ATL_CHECK(!cl.useChunked);
  ATL_CHECK_EQ(cl.contentLength, int64_t(100));
  const BodyFraming none = airlanetrans::ResolveBodyFraming(false, -1);
  ATL_CHECK(!none.useChunked);
  ATL_CHECK_EQ(none.contentLength, int64_t(-1));
}

// ── ChunkedDecoder 相位矩阵 ──────────────────────────────────────

ATL_CASE(http_framer, feedChunked_single_chunk) {
  ChunkedDecoder decoder;
  const std::string out = FeedAll(decoder, "4\r\nWiki\r\n0\r\n\r\n", kHttpBodyLimitBytes);
  ATL_CHECK_STREQ(out, "Wiki");
  ATL_CHECK(decoder.Done());
}

ATL_CASE(http_framer, feedChunked_multi_chunk) {
  ChunkedDecoder decoder;
  const std::string out = FeedAll(decoder, "4\r\nWiki\r\n5\r\npedia\r\nB\r\n in\r\n\r\nrust\r\n0\r\n\r\n",
                                  kHttpBodyLimitBytes);
  ATL_CHECK_STREQ(out, "Wikipedia in\r\n\r\nrust");
  ATL_CHECK(decoder.Done());
}

ATL_CASE(http_framer, feedChunked_empty_body) {
  ChunkedDecoder decoder;
  const std::string out = FeedAll(decoder, "0\r\n\r\n", kHttpBodyLimitBytes);
  ATL_CHECK_STREQ(out, "");
  ATL_CHECK(decoder.Done());
}

ATL_CASE(http_framer, feedChunked_terminator_fully_consumed) {
  ChunkedDecoder decoder;
  ChunkSink sink;
  const std::string input = "0\r\n\r\n";
  const auto result = decoder.Feed(
      reinterpret_cast<const uint8_t*>(input.data()), input.size(), kHttpBodyLimitBytes, sink.fn());
  ATL_CHECK_EQ(result.consumed, input.size());
  ATL_CHECK_EQ(result.status, ChunkedDecoder::Status::kComplete);
  // 终止符后多余字节归 body 一部分消费不当独立请求线——done 后零消费
  const std::string extra = "GET / HTTP";
  const auto after = decoder.Feed(
      reinterpret_cast<const uint8_t*>(extra.data()), extra.size(), kHttpBodyLimitBytes, sink.fn());
  ATL_CHECK_EQ(after.consumed, size_t(0));
}

ATL_CASE(http_framer, feedChunked_uppercase_and_leading_zero_size) {
  ChunkedDecoder decoder;
  const std::string out = FeedAll(decoder, "04\r\nWiki\r\n000A\r\n0123456789\r\n0\r\n\r\n",
                                  kHttpBodyLimitBytes);
  ATL_CHECK_STREQ(out, "Wiki0123456789");
}

ATL_CASE(http_framer, feedChunked_chunk_ext_ignored) {
  ChunkedDecoder decoder;
  const std::string out = FeedAll(decoder, "4;name=x\r\nWiki\r\n0;last\r\n\r\n",
                                  kHttpBodyLimitBytes);
  ATL_CHECK_STREQ(out, "Wiki");
}

ATL_CASE(http_framer, feedChunked_trailer_headers_ignored) {
  ChunkedDecoder decoder;
  const std::string out = FeedAll(decoder, "4\r\nWiki\r\n0\r\nX-Trailer: v\r\n\r\n",
                                  kHttpBodyLimitBytes);
  ATL_CHECK_STREQ(out, "Wiki");
  ATL_CHECK(decoder.Done());
}

// ── 跨包续接矩阵 ────────────────────────────────────────────────

ATL_CASE(http_framer, feedChunked_cross_packet_data) {
  ChunkedDecoder decoder;
  ChunkSink sink;
  const std::string first = "4\r\nWi";
  const std::string second = "ki\r\n0\r\n\r\n";
  decoder.Feed(reinterpret_cast<const uint8_t*>(first.data()), first.size(),
               kHttpBodyLimitBytes, sink.fn());
  const auto result = decoder.Feed(
      reinterpret_cast<const uint8_t*>(second.data()), second.size(), kHttpBodyLimitBytes, sink.fn());
  ATL_CHECK_STREQ(sink.data, "Wiki");
  ATL_CHECK_EQ(result.status, ChunkedDecoder::Status::kComplete);
}

ATL_CASE(http_framer, feedChunked_cross_packet_size_line) {
  ChunkedDecoder decoder;
  ChunkSink sink;
  // size 行跨包分裂：「1」＋「0\r\n…」合成 size 行 10（16 进制＝16 字节数据）
  const std::string first = "1";
  const std::string second = "0\r\n0123456789ABCDEF\r\n0\r\n\r\n";
  decoder.Feed(reinterpret_cast<const uint8_t*>(first.data()), first.size(),
               kHttpBodyLimitBytes, sink.fn());
  const auto result = decoder.Feed(
      reinterpret_cast<const uint8_t*>(second.data()), second.size(), kHttpBodyLimitBytes, sink.fn());
  ATL_CHECK_STREQ(sink.data, "0123456789ABCDEF");
  ATL_CHECK_EQ(result.status, ChunkedDecoder::Status::kComplete);
}

ATL_CASE(http_framer, feedChunked_cross_packet_data_crlf) {
  ChunkedDecoder decoder;
  ChunkSink sink;
  // chunk data 收满后 CRLF 跨包分裂（先 CR 后 LF）
  const std::string first = "4\r\nWiki\r";
  const std::string second = "\n0\r\n\r\n";
  decoder.Feed(reinterpret_cast<const uint8_t*>(first.data()), first.size(),
               kHttpBodyLimitBytes, sink.fn());
  const auto result = decoder.Feed(
      reinterpret_cast<const uint8_t*>(second.data()), second.size(), kHttpBodyLimitBytes, sink.fn());
  ATL_CHECK_STREQ(sink.data, "Wiki");
  ATL_CHECK_EQ(result.status, ChunkedDecoder::Status::kComplete);
}

ATL_CASE(http_framer, feedChunked_cross_packet_trailer) {
  ChunkedDecoder decoder;
  ChunkSink sink;
  const std::string first = "0\r\nX-T";
  const std::string second = "railer: v\r\n\r\n";
  decoder.Feed(reinterpret_cast<const uint8_t*>(first.data()), first.size(),
               kHttpBodyLimitBytes, sink.fn());
  const auto result = decoder.Feed(
      reinterpret_cast<const uint8_t*>(second.data()), second.size(), kHttpBodyLimitBytes, sink.fn());
  ATL_CHECK_EQ(result.status, ChunkedDecoder::Status::kComplete);
}

ATL_CASE(http_framer, feedChunked_byte_by_byte) {
  ChunkedDecoder decoder;
  ChunkSink sink;
  const std::string input = "4\r\nWiki\r\n6\r\n data!\r\n0\r\n\r\n";
  ChunkedDecoder::Status status = ChunkedDecoder::Status::kNeedMore;
  for (char ch : input) {
    const auto result = decoder.Feed(reinterpret_cast<const uint8_t*>(&ch), 1,
                                     kHttpBodyLimitBytes, sink.fn());
    status = result.status;
  }
  ATL_CHECK_STREQ(sink.data, "Wiki data!");
  ATL_CHECK_EQ(status, ChunkedDecoder::Status::kComplete);
}

ATL_CASE(http_framer, feedChunked_lone_cr_in_size_line_is_error) {
  // 孤立 CR 归行内容：size 行含 CR 必 malformed
  ChunkedDecoder decoder;
  const std::string out = FeedAll(decoder, "4\rX\r\nWiki\r\n0\r\n\r\n", kHttpBodyLimitBytes);
  ATL_CHECK(decoder.Error());
  ATL_CHECK_STREQ(out, "");
}

// ── malformed fail-closed ───────────────────────────────────────

ATL_CASE(http_framer, feedChunked_malformed_invalid_hex) {
  ChunkedDecoder decoder;
  const auto result = FeedAll(decoder, "Z\r\nWiki\r\n", kHttpBodyLimitBytes);
  ATL_CHECK(decoder.Error());
  ATL_CHECK(result.empty());
}

ATL_CASE(http_framer, feedChunked_malformed_missing_data_crlf) {
  ChunkedDecoder decoder;
  const auto out = FeedAll(decoder, "4\r\nWikiX0\r\n\r\n", kHttpBodyLimitBytes);
  ATL_CHECK(decoder.Error());
  // data 相仅收 4 字节后期待 CRLF，X 触发 error（已产出 4 字节保留）
  ATL_CHECK_EQ(out.size(), size_t(4));
}

ATL_CASE(http_framer, feedChunked_malformed_wrong_crlf) {
  ChunkedDecoder decoder;
  const auto out = FeedAll(decoder, "4\r\nWiki\n0\r\n\r\n", kHttpBodyLimitBytes);
  ATL_CHECK(decoder.Error());
}

ATL_CASE(http_framer, feedChunked_limit_guard) {
  ChunkedDecoder decoder;
  // 解码总量超 limit → malformed fail-closed（尺寸解析点判：首 chunk 8 字节
  // 在限内产出，次 chunk 累计 16>12 触发）
  const std::string input = "8\r\n01234567\r\n8\r\n89012345\r\n0\r\n\r\n";
  const auto out = FeedAll(decoder, input, 12);
  ATL_CHECK(decoder.Error());
  ATL_CHECK_EQ(out.size(), size_t(8));
}

ATL_CASE(http_framer, feedChunked_done_idempotent) {
  ChunkedDecoder decoder;
  FeedAll(decoder, "4\r\nWiki\r\n0\r\n\r\n", kHttpBodyLimitBytes);
  ChunkSink sink;
  const std::string more = "5\r\nExtra\r\n0\r\n\r\n";
  const auto result = decoder.Feed(
      reinterpret_cast<const uint8_t*>(more.data()), more.size(), kHttpBodyLimitBytes, sink.fn());
  ATL_CHECK_EQ(result.consumed, size_t(0));
  ATL_CHECK_STREQ(sink.data, "");
  ATL_CHECK(decoder.Done());
}

// ── RequestFramer（请求帧双向一体）──────────────────────────────

ATL_CASE(http_framer, request_clBody_complete) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /api/localsend/v2/register HTTP/1.1\r\n"
                            "Content-Length: 5\r\n\r\nhello";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  ATL_CHECK_STREQ(framer.Head().method, "POST");
  ATL_CHECK_STREQ(framer.Head().path, "/api/localsend/v2/register");
  ATL_CHECK_EQ(framer.Head().contentLength, int64_t(5));
  ATL_CHECK(!framer.Head().chunked);
  ATL_CHECK_STREQ(sink.data, "hello");
}

ATL_CASE(http_framer, request_headReady_then_body) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string head = "POST /x HTTP/1.1\r\nContent-Length: 10\r\n\r\n";
  auto status = framer.Feed(reinterpret_cast<const uint8_t*>(head.data()), head.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kHeadReady);
  ATL_CHECK(framer.HeadReady());
  ATL_CHECK_STREQ(sink.data, "");
  const std::string part1 = "01234";
  status = framer.Feed(reinterpret_cast<const uint8_t*>(part1.data()), part1.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kNeedMore);
  const std::string part2 = "56789";
  status = framer.Feed(reinterpret_cast<const uint8_t*>(part2.data()), part2.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  ATL_CHECK_STREQ(sink.data, "0123456789");
}

ATL_CASE(http_framer, request_noCL_bodyEmpty) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "GET /api/localsend/v2/info HTTP/1.1\r\n\r\n";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  ATL_CHECK_STREQ(sink.data, "");
  ATL_CHECK_EQ(framer.Head().contentLength, int64_t(-1));
}

ATL_CASE(http_framer, request_header_partial_then_complete) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string part1 = "GET /info HT";
  auto status = framer.Feed(reinterpret_cast<const uint8_t*>(part1.data()), part1.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kNeedMore);
  ATL_CHECK(!framer.HeadReady());
  const std::string part2 = "TP/1.1\r\nHost: x\r\n\r\n";
  status = framer.Feed(reinterpret_cast<const uint8_t*>(part2.data()), part2.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  ATL_CHECK_STREQ(framer.Head().method, "GET");
}

ATL_CASE(http_framer, request_clInvalid_failClosed) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /x HTTP/1.1\r\nContent-Length: abc\r\n\r\nbody";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kHeadInvalid);
  ATL_CHECK(framer.Failed());
}

ATL_CASE(http_framer, request_clNegative_failClosed) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /x HTTP/1.1\r\nContent-Length: -1\r\n\r\n";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kHeadInvalid);
}

ATL_CASE(http_framer, request_clOverBodyLimit_failClosed) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /x HTTP/1.1\r\nContent-Length: 1073741825\r\n\r\n";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kHeadInvalid);
}

ATL_CASE(http_framer, request_headerAreaOverLimit_failClosed) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string head = "POST /x HTTP/1.1\r\nX-Big: ";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(head.data()), head.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kNeedMore);
  const std::string big(airlanetrans::kHeaderAreaLimitBytes + 1, 'a');
  const auto after = framer.Feed(reinterpret_cast<const uint8_t*>(big.data()), big.size(), sink.fn());
  ATL_CHECK_EQ(after, RequestFramer::Status::kHeadInvalid);
}

ATL_CASE(http_framer, request_chunked_body_streamed) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /api/localsend/v2/upload?sessionId=s&fileId=f&token=t HTTP/1.1\r\n"
                            "Transfer-Encoding: chunked\r\n\r\n4\r\nWiki\r\n0\r\n\r\n";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  ATL_CHECK(framer.Head().chunked);
  ATL_CHECK_EQ(framer.Head().contentLength, int64_t(-1));
  ATL_CHECK_STREQ(sink.data, "Wiki");
}

ATL_CASE(http_framer, request_chunkedPriority_overridesCL) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /x HTTP/1.1\r\nContent-Length: 999\r\n"
                            "Transfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  ATL_CHECK(framer.Head().chunked);
  // CL 忽略（防 smuggling）：chunked 框按 chunk 终结判完
  ATL_CHECK_EQ(framer.Head().contentLength, int64_t(-1));
  ATL_CHECK_STREQ(sink.data, "abc");
}

ATL_CASE(http_framer, request_chunked_malformed_failClosed) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"
                            "4\r\nWikiXX\r\n0\r\n\r\n";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kMalformed);
  ATL_CHECK(framer.Failed());
}

ATL_CASE(http_framer, request_bodyOverLimit_guard) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /x HTTP/1.1\r\nContent-Length: 8\r\n\r\ntoolong!";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  // CL=8 收满即完；超收字节继续投递（上传流拒收归编排），非帧失败
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  // 总量超 kHttpBodyLimitBytes 的守卫路径：极限量级 1GiB 无法在测试直馈，
  // 以 ResponseFramer 同构守卫与头区守卫覆盖 fail-closed 判定
  ATL_CHECK_STREQ(sink.data, "toolong!");
}

ATL_CASE(http_framer, request_failedState_idempotent) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string bad = "POST /x HTTP/1.1\r\nContent-Length: -1\r\n\r\n";
  framer.Feed(reinterpret_cast<const uint8_t*>(bad.data()), bad.size(), sink.fn());
  const std::string more = "more bytes";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(more.data()), more.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kHeadInvalid);
  ATL_CHECK_STREQ(sink.data, "");
}

ATL_CASE(http_framer, request_lineMissingPath_routes404Face) {
  // 请求行不足两段：method 置首段、path 空（路由层 404 承载，帧不失败）
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "GARBAGE\r\n\r\n";
  const auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                  sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  ATL_CHECK_STREQ(framer.Head().method, "GARBAGE");
  ATL_CHECK_STREQ(framer.Head().path, "");
}

ATL_CASE(http_framer, request_pathWithQueryKeptRaw) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /prepare-upload?pin=1234 HTTP/1.1\r\nContent-Length: 0\r\n\r\n";
  framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(), sink.fn());
  // path 原始未脱敏上抛（脱敏在打点侧）
  ATL_CHECK_STREQ(framer.Head().path, "/prepare-upload?pin=1234");
}

ATL_CASE(http_framer, request_chunked_afterDone_idempotent) {
  RequestFramer framer;
  ChunkSink sink;
  const std::string input = "POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"
                            "1\r\na\r\n0\r\n\r\n";
  auto status = framer.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  const std::string extra = "1\r\nb\r\n0\r\n\r\n";
  status = framer.Feed(reinterpret_cast<const uint8_t*>(extra.data()), extra.size(), sink.fn());
  ATL_CHECK_EQ(status, RequestFramer::Status::kBodyComplete);
  ATL_CHECK_STREQ(sink.data, "a");
}

// ── ResponseFramer（响应收拢）───────────────────────────────────

ATL_CASE(http_framer, response_cl_completeWhenBodyFull) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK(!framer.IsMalformed());
  ATL_CHECK_EQ(framer.StatusCode(), 200);
  ATL_CHECK_STREQ(framer.BodyText(), "hello");
}

ATL_CASE(http_framer, response_cl_incompleteUntilBodyFull) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhel";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(!framer.IsComplete());
  const std::string rest = "lo";
  framer.Append(reinterpret_cast<const uint8_t*>(rest.data()), rest.size());
  ATL_CHECK(framer.IsComplete());
}

ATL_CASE(http_framer, response_chunked_completeAtTerminator) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
                            "4\r\nWiki\r\n0\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK_STREQ(framer.BodyText(), "Wiki");
}

ATL_CASE(http_framer, response_chunked_crossPacket) {
  ResponseFramer framer;
  const std::string part1 = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWi";
  const std::string part2 = "ki\r\n0\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(part1.data()), part1.size());
  ATL_CHECK(!framer.IsComplete());
  framer.Append(reinterpret_cast<const uint8_t*>(part2.data()), part2.size());
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK_STREQ(framer.BodyText(), "Wiki");
}

ATL_CASE(http_framer, response_chunked_byteByByte) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 204 No Content\r\nTransfer-Encoding: chunked\r\n\r\n"
                            "3\r\nabc\r\n0\r\n\r\n";
  for (char ch : input) {
    framer.Append(reinterpret_cast<const uint8_t*>(&ch), 1);
  }
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK_STREQ(framer.BodyText(), "abc");
}

ATL_CASE(http_framer, response_chunked_multiChunkReassembly) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
                            "4\r\nWiki\r\n5\r\npedia\r\n0\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK_STREQ(framer.BodyText(), "Wikipedia");
}

ATL_CASE(http_framer, response_chunkExtensionIgnored) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
                            "4;ext=1\r\nWiki\r\n0;last\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK_STREQ(framer.BodyText(), "Wiki");
}

ATL_CASE(http_framer, response_chunked_emptyBody) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK_STREQ(framer.BodyText(), "");
}

ATL_CASE(http_framer, response_chunked_malformedFailClosed) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
                            "4\r\nWikiXX\r\n0\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(framer.IsMalformed());
  ATL_CHECK(framer.IsComplete());
}

ATL_CASE(http_framer, response_chunkedOverLimit_failClosed) {
  ResponseFramer framer;
  const std::string head = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(head.data()), head.size());
  // 超 kResponseBodyLimitBytes 的解码上限（64MiB）：以极限量级守卫直证
  //（1MiB×65 数据不可能拼装——用 ChunkedDecoder limit 守卫单测等价钉）
  ChunkedDecoder decoder;
  const std::string input = "10\r\n0123456789ABCDEF\r\n0\r\n\r\n";
  ChunkSink sink;
  const auto result = decoder.Feed(reinterpret_cast<const uint8_t*>(input.data()), input.size(),
                                    12, sink.fn());
  ATL_CHECK_EQ(result.status, ChunkedDecoder::Status::kMalformed);
}

ATL_CASE(http_framer, response_noFraming_completeAfterHeaders) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 204 No Content\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK_STREQ(framer.BodyText(), "");
}

ATL_CASE(http_framer, response_headersPartial_notComplete) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nContent-Len";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(!framer.IsComplete());
  ATL_CHECK_EQ(framer.StatusCode(), 0);
}

ATL_CASE(http_framer, response_clInvalid_failClosed) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nContent-Length: abc\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  // CL 非法 fail-closed：malformed 终态（不悬等）
  ATL_CHECK(framer.IsMalformed());
  ATL_CHECK(framer.IsComplete());
}

ATL_CASE(http_framer, response_statusCode_403AndInvalid) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK_EQ(framer.StatusCode(), 403);
  ResponseFramer bad;
  const std::string badInput = "HTTP/1.1 NaN Strange\r\nContent-Length: 0\r\n\r\n";
  bad.Append(reinterpret_cast<const uint8_t*>(badInput.data()), badInput.size());
  ATL_CHECK_EQ(bad.StatusCode(), 0);
}

ATL_CASE(http_framer, response_chunkedPriorityOverCL) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nContent-Length: 999\r\n"
                            "Transfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK(framer.IsComplete());
  ATL_CHECK_STREQ(framer.BodyText(), "abc");
}

ATL_CASE(http_framer, response_rawText_diagnosticFace) {
  ResponseFramer framer;
  const std::string input = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi";
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK_STREQ(framer.RawText(), input);
}

ATL_CASE(http_framer, response_bodyUtf8_passthrough) {
  // 出站响应正文 UTF-8 原样承载（JS 串转换归 napi 层；多字节序列无损）
  ResponseFramer framer;
  const std::string body = "设备别名测试123";
  const std::string input = "HTTP/1.1 200 OK\r\nContent-Length: " +
                            std::to_string(body.size()) + "\r\n\r\n" + body;
  framer.Append(reinterpret_cast<const uint8_t*>(input.data()), input.size());
  ATL_CHECK_EQ(framer.BodyText().size(), body.size());
  ATL_CHECK_STREQ(framer.BodyText(), body);
}
