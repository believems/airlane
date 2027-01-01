#include "http_framer.h"

#include <cstdlib>
#include <limits>

#include "limits.h"

namespace airlanetrans {

namespace {

const uint8_t kCr = 0x0d;
const uint8_t kLf = 0x0a;

/** 字节数值上限（对齐 JS Number.MAX_SAFE_INTEGER 语义：溢出归 malformed）。 */
constexpr uint64_t kMaxChunkSizeValue = (1ull << 53) - 1;

std::string ToLower(const std::string& text) {
  std::string out;
  out.reserve(text.size());
  for (char ch : text) {
    out.push_back(static_cast<char>(
      (ch >= 'A' && ch <= 'Z') ? (ch - 'A' + 'a') : ch));
  }
  return out;
}

std::string TrimSpaces(const std::string& text) {
  size_t begin = text.find_first_not_of(" \t\r\n");
  if (begin == std::string::npos) {
    return std::string();
  }
  size_t end = text.find_last_not_of(" \t\r\n");
  return text.substr(begin, end - begin + 1);
}

/** 头体分隔符 \r\n\r\n 定位（返回终结符起点，未现 npos）。 */
size_t FindHeaderEnd(const std::string& buf) {
  return buf.find("\r\n\r\n");
}

/**
 * Content-Length 值严格十进制解析（trim 后须非空全数字）：宽松形态
 * （空串/科学计数/杂字符）fail-closed 拒收——防 smuggling 与失控收拢。
 */
bool ParseContentLengthValue(const std::string& text, int64_t& out) {
  const std::string trimmed = TrimSpaces(text);
  if (trimmed.empty()) {
    return false;
  }
  uint64_t value = 0;
  for (char ch : trimmed) {
    if (ch < '0' || ch > '9') {
      return false;
    }
    if (value > (std::numeric_limits<uint64_t>::max() - static_cast<uint64_t>(ch - '0')) / 10) {
      return false;
    }
    value = value * 10 + static_cast<uint64_t>(ch - '0');
    if (value > kMaxChunkSizeValue) {
      return false;
    }
  }
  out = static_cast<int64_t>(value);
  return true;
}

std::vector<std::string> SplitLines(const std::string& text) {
  std::vector<std::string> lines;
  size_t pos = 0;
  while (true) {
    size_t next = text.find("\r\n", pos);
    if (next == std::string::npos) {
      lines.push_back(text.substr(pos));
      return lines;
    }
    lines.push_back(text.substr(pos, next - pos));
    pos = next + 2;
  }
}

} // namespace

// ── chunked 纯函数面 ─────────────────────────────────────────────

int64_t ParseChunkSize(const std::string& line) {
  size_t semi = line.find(';');
  const std::string token = TrimSpaces(
    semi == std::string::npos ? line : line.substr(0, semi));
  if (token.empty()) {
    return -1;
  }
  uint64_t value = 0;
  for (char ch : token) {
    uint64_t digit = 0;
    if (ch >= '0' && ch <= '9') {
      digit = static_cast<uint64_t>(ch - '0');
    } else if (ch >= 'a' && ch <= 'f') {
      digit = static_cast<uint64_t>(ch - 'a') + 10;
    } else if (ch >= 'A' && ch <= 'F') {
      digit = static_cast<uint64_t>(ch - 'A') + 10;
    } else {
      return -1;
    }
    if (value > (kMaxChunkSizeValue - digit) / 16) {
      return -1;
    }
    value = value * 16 + digit;
  }
  return static_cast<int64_t>(value);
}

bool TransferEncodingIsChunked(const std::string& headerValue) {
  const std::string lower = ToLower(headerValue);
  size_t pos = 0;
  while (true) {
    size_t next = lower.find(',', pos);
    const std::string token = TrimSpaces(
      next == std::string::npos ? lower.substr(pos) : lower.substr(pos, next - pos));
    if (token == "chunked") {
      return true;
    }
    if (next == std::string::npos) {
      return false;
    }
    pos = next + 1;
  }
}

BodyFraming ResolveBodyFraming(bool teChunked, int64_t contentLength) {
  if (teChunked) {
    return BodyFraming{true, -1};
  }
  return BodyFraming{false, contentLength};
}

// ── ChunkedDecoder ──────────────────────────────────────────────

ChunkedDecoder::Result ChunkedDecoder::Feed(
    const uint8_t* input, size_t length, uint64_t decodedLimit,
    const std::function<void(const uint8_t*, size_t)>& sink) {
  size_t pos = 0;
  while (pos < length && phase_ != Phase::kDone && phase_ != Phase::kError) {
    switch (phase_) {
      case Phase::kSize:
      case Phase::kTrailer:
        FeedLinePhase(input, length, pos, decodedLimit);
        break;
      case Phase::kData:
        FeedDataPhase(input, length, pos, sink);
        break;
      case Phase::kDataCrlf:
        FeedDataCrlfPhase(input, length, pos);
        break;
      case Phase::kDone:
      case Phase::kError:
        break;
    }
  }
  Result result;
  result.consumed = pos;
  if (phase_ == Phase::kDone) {
    result.status = Status::kComplete;
  } else if (phase_ == Phase::kError) {
    result.status = Status::kMalformed;
  } else {
    result.status = Status::kNeedMore;
  }
  return result;
}

void ChunkedDecoder::FeedLinePhase(const uint8_t* input, size_t length, size_t& pos,
                                    uint64_t decodedLimit) {
  while (pos < length) {
    const uint8_t byte = input[pos];
    if (linePendingCR_) {
      linePendingCR_ = false;
      if (byte == kLf) {
        pos += 1;
        std::string line;
        line.swap(line_);
        if (phase_ == Phase::kSize) {
          const int64_t size = ParseChunkSize(line);
          if (size < 0) {
            phase_ = Phase::kError;
            return;
          }
          if (size == 0) {
            phase_ = Phase::kTrailer;
            return;
          }
          if (decodedTotal_ + static_cast<uint64_t>(size) > decodedLimit) {
            phase_ = Phase::kError;
            return;
          }
          remaining_ = static_cast<uint64_t>(size);
          phase_ = Phase::kData;
          return;
        }
        // trailer 相：空行终结；非空 trailer 头忽略（LocalSend 无 trailer 语义）
        if (line.empty()) {
          phase_ = Phase::kDone;
          return;
        }
        return;
      }
      // 孤立 CR 非 CRLF：CR 归行内容（size 行含 CR 必 malformed）
      line_.push_back('\r');
    }
    if (byte == kCr) {
      linePendingCR_ = true;
    } else {
      line_.push_back(static_cast<char>(byte));
    }
    pos += 1;
  }
}

void ChunkedDecoder::FeedDataPhase(const uint8_t* input, size_t length, size_t& pos,
                                    const std::function<void(const uint8_t*, size_t)>& sink) {
  const size_t available = length - pos;
  const uint64_t take = remaining_ < available ? remaining_ : static_cast<uint64_t>(available);
  if (take > 0) {
    if (sink) {
      sink(input + pos, static_cast<size_t>(take));
    }
    decodedTotal_ += take;
    remaining_ -= take;
    pos += static_cast<size_t>(take);
  }
  if (remaining_ == 0) {
    phase_ = Phase::kDataCrlf;
    crlfMatched_ = 0;
  }
}

void ChunkedDecoder::FeedDataCrlfPhase(const uint8_t* input, size_t length, size_t& pos) {
  while (pos < length && crlfMatched_ < 2) {
    const uint8_t expect = crlfMatched_ == 0 ? kCr : kLf;
    if (input[pos] != expect) {
      phase_ = Phase::kError;
      return;
    }
    crlfMatched_ += 1;
    pos += 1;
  }
  if (crlfMatched_ == 2) {
    phase_ = Phase::kSize;
    line_.clear();
  }
}

// ── RequestFramer ───────────────────────────────────────────────

bool RequestFramer::Failed() const {
  return failState_ == Status::kHeadInvalid || failState_ == Status::kBodyOverLimit ||
         failState_ == Status::kMalformed;
}

RequestFramer::Status RequestFramer::Feed(
    const uint8_t* data, size_t length,
    const std::function<void(const uint8_t*, size_t)>& bodySink) {
  if (Failed()) {
    return failState_;
  }
  if (!headReady_) {
    buffer_.append(reinterpret_cast<const char*>(data), length);
    const size_t boundary = FindHeaderEnd(buffer_);
    if (boundary == std::string::npos) {
      // 头区上限守卫（头区为 KB 级；超限 fail-closed 400 断）
      if (buffer_.size() > kHeaderAreaLimitBytes) {
        failState_ = Status::kHeadInvalid;
        buffer_.clear();
        return failState_;
      }
      return Status::kNeedMore;
    }
    if (boundary > kHeaderAreaLimitBytes) {
      failState_ = Status::kHeadInvalid;
      buffer_.clear();
      return failState_;
    }
    // 头区解析（一次定 method/path/CL/TE；键小写）
    const std::string headerBlock = buffer_.substr(0, boundary);
    const std::vector<std::string> lines = SplitLines(headerBlock);
    // 请求行按空格切（首段 method、次段 path；不足两段路由层 404 承载）
    const size_t sp1 = lines[0].find(' ');
    const size_t sp2 = sp1 == std::string::npos ? std::string::npos : lines[0].find(' ', sp1 + 1);
    head_.method = sp1 == std::string::npos ? lines[0] : lines[0].substr(0, sp1);
    head_.path = sp1 == std::string::npos ? std::string()
      : lines[0].substr(sp1 + 1, (sp2 == std::string::npos ? lines[0].size() : sp2) - sp1 - 1);
    int64_t contentLength = -1;
    bool clInvalid = false;
    bool teChunked = false;
    for (size_t i = 1; i < lines.size(); i += 1) {
      const std::string lower = ToLower(lines[i]);
      if (lower.rfind("content-length:", 0) == 0) {
        int64_t parsed = -1;
        if (ParseContentLengthValue(lower.substr(15), parsed) && parsed >= 0 &&
            static_cast<uint64_t>(parsed) <= kHttpBodyLimitBytes) {
          contentLength = parsed;
        } else {
          clInvalid = true;
        }
      } else if (lower.rfind("transfer-encoding:", 0) == 0) {
        if (TransferEncodingIsChunked(lower.substr(18))) {
          teChunked = true;
        }
      }
    }
    const BodyFraming framing = ResolveBodyFraming(teChunked, contentLength);
    head_.chunked = framing.useChunked;
    head_.contentLength = framing.contentLength;
    if (framing.useChunked) {
      clInvalid = false;
    }
    if (clInvalid) {
      failState_ = Status::kHeadInvalid;
      buffer_.clear();
      return failState_;
    }
    headReady_ = true;
    headerEnd_ = boundary + 4;
    const size_t leftoverLength = buffer_.size() - headerEnd_;
    buffer_.clear();
    const uint8_t* leftover = data + (length - leftoverLength);
    return TryParseHead(bodySink, leftoverLength, leftover);
  }
  // 头区已解析：body 相增量推进
  rawBodyBytes_ += length;
  if (rawBodyBytes_ > kHttpBodyLimitBytes) {
    failState_ = Status::kBodyOverLimit;
    return failState_;
  }
  if (head_.chunked) {
    if (bodyComplete_) {
      // chunked 终结后幂等：零消费零投递
      return Status::kBodyComplete;
    }
    const ChunkedDecoder::Result result =
        chunked_.Feed(data, length, kHttpBodyLimitBytes, bodySink);
    if (result.status == ChunkedDecoder::Status::kMalformed) {
      failState_ = Status::kMalformed;
      return failState_;
    }
    if (result.status == ChunkedDecoder::Status::kComplete) {
      bodyComplete_ = true;
      return Status::kBodyComplete;
    }
    return Status::kNeedMore;
  }
  // CL 框：逐块投递（body 收满后继续投递，超定长拒收归上传流编排承载）
  if (length > 0 && bodySink) {
    bodySink(data, length);
  }
  if (!bodyComplete_) {
    if (head_.contentLength < 0) {
      // 无 CL 视 body 空：头区齐即完（无框）
      bodyComplete_ = true;
      return Status::kBodyComplete;
    }
    if (rawBodyBytes_ >= static_cast<uint64_t>(head_.contentLength)) {
      bodyComplete_ = true;
      return Status::kBodyComplete;
    }
  }
  return bodyComplete_ ? Status::kBodyComplete : Status::kNeedMore;
}

RequestFramer::Status RequestFramer::TryParseHead(
    const std::function<void(const uint8_t*, size_t)>& bodySink,
    size_t leftoverLength, const uint8_t* leftover) {
  rawBodyBytes_ += leftoverLength;
  if (rawBodyBytes_ > kHttpBodyLimitBytes) {
    failState_ = Status::kBodyOverLimit;
    return failState_;
  }
  if (head_.chunked) {
    const ChunkedDecoder::Result result =
        chunked_.Feed(leftover, leftoverLength, kHttpBodyLimitBytes, bodySink);
    if (result.status == ChunkedDecoder::Status::kMalformed) {
      failState_ = Status::kMalformed;
      return failState_;
    }
    if (result.status == ChunkedDecoder::Status::kComplete) {
      bodyComplete_ = true;
      return Status::kBodyComplete;
    }
    return Status::kHeadReady;
  }
  if (leftoverLength > 0 && bodySink) {
    bodySink(leftover, leftoverLength);
  }
  if (head_.contentLength < 0) {
    // 无 CL 视 body 空：头区齐即完（无框）
    bodyComplete_ = true;
    return Status::kBodyComplete;
  }
  if (rawBodyBytes_ >= static_cast<uint64_t>(head_.contentLength)) {
    bodyComplete_ = true;
    return Status::kBodyComplete;
  }
  return Status::kHeadReady;
}

// ── ResponseFramer ──────────────────────────────────────────────

void ResponseFramer::Append(const uint8_t* data, size_t length) {
  if (malformed_ || chunkedDone_) {
    // malformed 终态/chunked 收拢完成：零积累（收拢冻结）
    return;
  }
  buffer_.append(reinterpret_cast<const char*>(data), length);
  ParseHeadersOnce();
  if (!headersParsed_ || malformed_) {
    return;
  }
  AdvanceChunkedBody();
  if (!malformed_ &&
      buffer_.size() > kHeaderAreaLimitBytes + kResponseBodyLimitBytes) {
    // 收拢总量守卫（无框/CL 形态防失控；fail-closed）
    malformed_ = true;
  }
}

void ResponseFramer::ParseHeadersOnce() {
  if (headersParsed_) {
    return;
  }
  const size_t boundary = FindHeaderEnd(buffer_);
  if (boundary == std::string::npos) {
    if (buffer_.size() > kHeaderAreaLimitBytes) {
      malformed_ = true;
    }
    return;
  }
  if (boundary > kHeaderAreaLimitBytes) {
    malformed_ = true;
    headersParsed_ = true;
    return;
  }
  headerEnd_ = boundary + 4;
  const std::string headerText = buffer_.substr(0, boundary);
  const std::vector<std::string> lines = SplitLines(headerText);
  statusLine_ = lines.empty() ? std::string() : lines[0];
  int64_t contentLength = -1;
  bool hasContentLength = false;
  std::string transferEncoding;
  for (size_t i = 1; i < lines.size(); i += 1) {
    const std::string lower = ToLower(lines[i]);
    if (lower.rfind("content-length:", 0) == 0) {
      hasContentLength = true;
      contentLength = -1;
      if (!ParseContentLengthValue(lower.substr(15), contentLength) || contentLength < 0) {
        // CL 非法 fail-closed（不悬等：malformed 终态，调用方按失败处置）
        malformed_ = true;
      }
    } else if (lower.rfind("transfer-encoding:", 0) == 0) {
      transferEncoding = lower.substr(18);
    }
  }
  chunked_ = TransferEncodingIsChunked(transferEncoding);
  if (chunked_) {
    hasContentLength = false;
    contentLength = -1;
  }
  contentLength_ = contentLength;
  (void)hasContentLength;
  headersParsed_ = true;
}

void ResponseFramer::AdvanceChunkedBody() {
  if (!chunked_ || malformed_ || chunkedDone_) {
    return;
  }
  const size_t bodySize = buffer_.size() - headerEnd_;
  if (chunkedConsumed_ >= bodySize) {
    return;
  }
  const size_t fresh = bodySize - chunkedConsumed_;
  const ChunkedDecoder::Result result = chunkedState_.Feed(
      reinterpret_cast<const uint8_t*>(buffer_.data()) + headerEnd_ + chunkedConsumed_, fresh,
      kResponseBodyLimitBytes,
      [this](const uint8_t* data, size_t length) {
        decodedBody_.append(reinterpret_cast<const char*>(data), length);
      });
  chunkedConsumed_ += result.consumed;
  if (result.status == ChunkedDecoder::Status::kComplete) {
    chunkedDone_ = true;
  } else if (result.status == ChunkedDecoder::Status::kMalformed) {
    malformed_ = true;
  }
}

bool ResponseFramer::IsComplete() const {
  if (!headersParsed_) {
    return false;
  }
  if (malformed_) {
    return true;
  }
  if (chunked_) {
    return chunkedDone_;
  }
  if (contentLength_ >= 0) {
    return buffer_.size() - headerEnd_ >= static_cast<size_t>(contentLength_);
  }
  return true;
}

int ResponseFramer::StatusCode() const {
  const size_t sp1 = statusLine_.find(' ');
  if (sp1 == std::string::npos) {
    return 0;
  }
  const size_t sp2 = statusLine_.find(' ', sp1 + 1);
  const std::string token = TrimSpaces(
    sp2 == std::string::npos ? statusLine_.substr(sp1 + 1)
                             : statusLine_.substr(sp1 + 1, sp2 - sp1 - 1));
  int64_t value = -1;
  if (!ParseContentLengthValue(token, value) || value <= 0 || value > 999) {
    return 0;
  }
  return static_cast<int>(value);
}

std::string ResponseFramer::BodyText() const {
  if (!headersParsed_) {
    return std::string();
  }
  const std::string body = buffer_.substr(headerEnd_);
  if (chunked_) {
    return decodedBody_;
  }
  if (contentLength_ >= 0) {
    return body.substr(0, static_cast<size_t>(contentLength_));
  }
  return body;
}

} // namespace airlanetrans
