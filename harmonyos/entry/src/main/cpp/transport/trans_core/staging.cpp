#include "staging.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <stdexcept>
#include <unordered_set>

namespace airlanetrans {

namespace {

std::string JoinPath(const std::string& dir, const std::string& name) {
  const std::string separator = dir.empty() || dir.back() == '/' ? "" : "/";
  return dir + separator + name;
}

} // namespace

std::string BytesToHex(const uint8_t* data, size_t length) {
  static const char kHex[] = "0123456789abcdef";
  std::string out;
  out.reserve(length * 2);
  for (size_t i = 0; i < length; i += 1) {
    out.push_back(kHex[(data[i] >> 4) & 0x0f]);
    out.push_back(kHex[data[i] & 0x0f]);
  }
  return out;
}

std::string MakeConflictFreeName(const std::vector<std::string>& existingNames,
                                 const std::string& fileName) {
  std::unordered_set<std::string> existing(existingNames.begin(), existingNames.end());
  if (existing.find(fileName) == existing.end()) {
    return fileName;
  }
  const size_t dotIndex = fileName.rfind('.');
  const bool hasExt = dotIndex != std::string::npos && dotIndex > 0;
  const std::string stem = hasExt ? fileName.substr(0, dotIndex) : fileName;
  const std::string extWithDot = hasExt ? fileName.substr(dotIndex) : std::string();
  for (int n = 1; n <= kStagingMaxCollisionProbes; n += 1) {
    const std::string candidate = stem + " (" + std::to_string(n) + ")" + extWithDot;
    if (existing.find(candidate) == existing.end()) {
      return candidate;
    }
  }
  throw std::runtime_error("冲突重命名探测超限（>" +
                           std::to_string(kStagingMaxCollisionProbes) + "）: " + fileName);
}

bool Sha256ExpectationMatches(const std::string& actualHex, const std::string& expected) {
  if (expected.empty()) {
    return true;
  }
  std::string left = actualHex;
  std::string right = expected;
  auto trimLower = [](std::string& text) {
    size_t begin = text.find_first_not_of(" \t\r\n");
    if (begin == std::string::npos) {
      text.clear();
      return;
    }
    size_t end = text.find_last_not_of(" \t\r\n");
    text = text.substr(begin, end - begin + 1);
    std::transform(text.begin(), text.end(), text.begin(), [](unsigned char ch) {
      return static_cast<char>(ch >= 'A' && ch <= 'Z' ? ch - 'A' + 'a' : ch);
    });
  };
  trimLower(left);
  trimLower(right);
  return left == right;
}

int UploadProgressPercent(uint64_t written, uint64_t expectedSize) {
  if (expectedSize == 0) {
    return 0;
  }
  const uint64_t percent = written * 100 / expectedSize;
  return static_cast<int>(percent > 99 ? 99 : percent);
}

bool ProgressStepReached(int lastReportedPercent, int percent) {
  return percent - lastReportedPercent >= kUploadProgressStepPercent;
}

bool UploadFeedStalled(int64_t lastActivityAtMs, int64_t nowMs) {
  return nowMs - lastActivityAtMs >= kUploadStallFailFastMs;
}

// ── Staging ─────────────────────────────────────────────────────

Staging::Staging(StagingFileIO& io, DigestFactory digestFactory)
    : io_(io), digestFactory_(std::move(digestFactory)) {}

Staging::~Staging() {
  // 收尾态（finish/abort 已过）零操作；仍打开（含 open 中途抛出的半开态）即清理
  if (opened_ || handle_ >= 0) {
    CleanupPart();
  }
}

void Staging::SetAggregationBlocks(int blocks) {
  aggregationBlocks_ = blocks;
}

void Staging::Open(const std::string& dir, const std::string& fileName) {
  if (opened_) {
    throw std::runtime_error("staging 已打开，不可重复 open");
  }
  if (spent_) {
    throw std::runtime_error("staging 已收尾，实例不可重复 open");
  }
  if (!io_.PathExists(dir)) {
    io_.MakeDir(dir);
  }
  dir_ = dir;
  fileName_ = fileName;
  partPath_ = JoinPath(dir, fileName + ".part");
  handle_ = io_.OpenWrite(partPath_);
  digest_ = digestFactory_();
  buffer_.reserve(kStagingBlockBytes);
  opened_ = true;
}

void Staging::WriteChunk(const uint8_t* data, size_t length) {
  if (!opened_) {
    throw std::runtime_error("staging 未打开，writeChunk 被拒");
  }
  if (length == 0) {
    return;
  }
  // 增量摘要与聚合缓冲同喂（每字节恰一次——flush 重写缓冲不再补摘要）
  digest_->Update(data, length);
  buffer_.insert(buffer_.end(), data, data + length);
  if (buffer_.size() >= static_cast<size_t>(kStagingBlockBytes) * aggregationBlocks_) {
    // 聚合超限同步 flush（防缓冲无界）
    FlushBuffer();
  }
}

void Staging::FlushBuffer() {
  if (buffer_.empty()) {
    return;
  }
  WriteFull(buffer_.data(), buffer_.size());
  buffer_.clear();
}

void Staging::WriteFull(const uint8_t* data, size_t length) {
  // 全量写守卫：短写循环补写（writeRaw 允许部分写，设备/假件两态同契约）
  size_t written = 0;
  while (written < length) {
    written += io_.WriteRaw(handle_, data + written, length - written);
  }
}

StagingResult Staging::Finish(const std::string& expectedSha256) {
  if (!opened_) {
    throw std::runtime_error("staging 未打开，finish 被拒");
  }
  const std::string partPath = partPath_;
  try {
    FlushBuffer();
    io_.Sync(handle_);
    io_.CloseFd(handle_);
    handle_ = -1;
    const std::vector<uint8_t> digestBytes = digest_->Digest();
    const std::string sha256Hex = BytesToHex(digestBytes.data(), digestBytes.size());
    const bool sha256Matched = Sha256ExpectationMatches(sha256Hex, expectedSha256);
    const std::vector<std::string> listed = io_.ListNames(dir_);
    const std::string finalName = MakeConflictFreeName(listed, fileName_);
    const std::string finalPath = JoinPath(dir_, finalName);
    const int renameError = io_.Rename(partPath, finalPath);
    if (renameError != 0) {
      // rename 拒绝窗（EXDEV/EACCES）回退 copy+unlink（公共目录窗口期语义）；
      // 其余错误码直抛
      if (renameError == EXDEV || renameError == EACCES) {
        io_.CopyFile(partPath, finalPath);
        try {
          io_.Unlink(partPath);
        } catch (const std::exception&) {
          // 删源失败不阻断（.part 残件留置，终态已落目标位）
        }
      } else {
        throw std::runtime_error("staging rename 失败: errno " + std::to_string(renameError));
      }
    }
    opened_ = false;
    spent_ = true;
    digest_.reset();
    StagingResult result;
    result.finalPath = finalPath;
    result.renamed = finalName != fileName_;
    result.sha256Hex = sha256Hex;
    result.sha256Matched = sha256Matched;
    return result;
  } catch (const std::exception& err) {
    CleanupPart();
    throw std::runtime_error(std::string("staging finish 失败: ") + err.what());
  }
}

void Staging::Abort() {
  if (!opened_ && handle_ < 0) {
    return;
  }
  CleanupPart();
}

void Staging::CleanupPart() {
  if (handle_ >= 0) {
    try {
      io_.CloseFd(handle_);
    } catch (const std::exception&) {
      // 句柄关闭失败继续删残件（清理尽力而为）
    }
    handle_ = -1;
  }
  if (!partPath_.empty()) {
    try {
      if (io_.PathExists(partPath_)) {
        io_.Unlink(partPath_);
      }
    } catch (const std::exception&) {
      // 残件删除失败不再上抛（清理尽力而为）
    }
  }
  opened_ = false;
  spent_ = true;
  digest_.reset();
}

// ── InboundUploadStream ─────────────────────────────────────────

InboundUploadStream::InboundUploadStream(StagingFileIO& io, DigestFactory digestFactory,
                                         const std::string& dir, const std::string& fileName,
                                         const std::string& expectedSha256, uint64_t expectedSize,
                                         uint64_t maxBytes, SettledCallback onSettled,
                                         ProgressCallback onProgress,
                                         std::function<int64_t()> nowMs)
    : staging_(io, std::move(digestFactory)), expectedSize_(expectedSize), maxBytes_(maxBytes),
      expectedSha256_(expectedSha256), onSettled_(std::move(onSettled)),
      onProgress_(std::move(onProgress)), nowMs_(std::move(nowMs)) {
  if (!nowMs_) {
    nowMs_ = [] { return std::chrono::duration_cast<std::chrono::milliseconds>(
                       std::chrono::steady_clock::now().time_since_epoch()).count(); };
  }
  lastActivityAtMs_ = nowMs_();
  staging_.Open(dir, fileName);
}

InboundUploadStream::~InboundUploadStream() {
  Abort();
}

void InboundUploadStream::Feed(const uint8_t* data, size_t length) {
  if (settled_) {
    return;
  }
  try {
    // 空块跳写保完成判定（零长 body 经空喂即收尾；非零长 body 空块仅 no-op）
    if (length > 0) {
      if (written_ + length > expectedSize_ || written_ + length > maxBytes_) {
        UploadStreamResult oversize;
        oversize.outcome = UploadStreamResult::Outcome::kOversize;
        oversize.errorText = "upload body 超出定长或总量上限";
        Settle(oversize);
        return;
      }
      staging_.WriteChunk(data, length);
      written_ += length;
      // 链内推进即活动：写盘完成刷新停摆锚（空块跳写不刷新＝无进展不计活动）
      lastActivityAtMs_ = nowMs_();
      if (onProgress_ && expectedSize_ > 0) {
        const int percent = UploadProgressPercent(written_, expectedSize_);
        if (ProgressStepReached(lastReportedPercent_, percent)) {
          lastReportedPercent_ = percent;
          onProgress_(percent);
        }
      }
    }
    if (written_ >= expectedSize_) {
      const StagingResult staged = staging_.Finish(expectedSha256_);
      UploadStreamResult completed;
      completed.outcome = UploadStreamResult::Outcome::kCompleted;
      completed.hasStaging = true;
      completed.staging = staged;
      Settle(completed);
    }
  } catch (const std::exception& err) {
    UploadStreamResult failed;
    failed.outcome = UploadStreamResult::Outcome::kError;
    failed.errorText = err.what();
    Settle(failed);
  }
}

void InboundUploadStream::Abort() {
  if (settled_) {
    return;
  }
  settled_ = true;
  staging_.Abort();
}

void InboundUploadStream::Settle(const UploadStreamResult& result) {
  if (settled_) {
    return;
  }
  settled_ = true;
  if (result.outcome != UploadStreamResult::Outcome::kCompleted) {
    staging_.Abort();
  }
  if (onSettled_) {
    onSettled_(result);
  }
}

} // namespace airlanetrans
