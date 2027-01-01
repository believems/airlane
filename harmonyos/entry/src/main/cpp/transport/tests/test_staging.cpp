#include <algorithm>
#include <cctype>
#include <cerrno>
#include <cstring>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

#include "../trans_core/digest_if.h"
#include "../trans_core/file_io_if.h"
#include "../trans_core/staging.h"
#include "test_harness.h"

namespace {

using airlanetrans::DigestFactory;
using airlanetrans::Sha256Digest;
using airlanetrans::Staging;
using airlanetrans::StagingFileIO;
using airlanetrans::StagingResult;
using airlanetrans::UploadStreamResult;

// ── host 假件 ───────────────────────────────────────────────────

/** 内存文件系统假件（行为注入：短写模拟/拒绝窗错误码/拷贝计数）。 */
class FakeFileIO : public StagingFileIO {
public:
  bool PathExists(const std::string& path) override {
    return files.count(path) > 0 || dirs.count(path) > 0;
  }

  void MakeDir(const std::string& path) override {
    dirs.insert(path);
  }

  std::vector<std::string> ListNames(const std::string& dir) override {
    std::vector<std::string> names;
    const std::string prefix = dir + "/";
    for (const auto& entry : files) {
      if (entry.first.rfind(prefix, 0) == 0) {
        names.push_back(entry.first.substr(prefix.size()));
      }
    }
    return names;
  }

  int OpenWrite(const std::string& path) override {
    files[path] = std::string();
    const int handle = nextHandle++;
    openHandles[handle] = path;
    return handle;
  }

  size_t WriteRaw(int handle, const uint8_t* data, size_t length) override {
    const std::string path = openHandles.at(handle);
    size_t take = length;
    if (shortWriteLimit != static_cast<size_t>(-1) && take > shortWriteLimit) {
      take = shortWriteLimit;
    }
    files[path].append(reinterpret_cast<const char*>(data), take);
    writeCalls += 1;
    lastWriteSizes.push_back(take);
    return take;
  }

  void Sync(int) override {
    if (failOnSync) {
      throw std::runtime_error("sync refused");
    }
    syncCalls += 1;
  }

  void CloseFd(int handle) override {
    openHandles.erase(handle);
    closeCalls += 1;
  }

  int Rename(const std::string& from, const std::string& to) override {
    if (renameError != 0) {
      return renameError;
    }
    if (files.count(from) == 0) {
      return ENOENT;
    }
    files[to] = files[from];
    files.erase(from);
    return 0;
  }

  void CopyFile(const std::string& from, const std::string& to) override {
    copyCalls += 1;
    files[to] = files.at(from);
  }

  void Unlink(const std::string& path) override {
    if (files.count(path) == 0) {
      throw std::runtime_error("unlink: no such file " + path);
    }
    files.erase(path);
    unlinkCalls += 1;
  }

  void FailOnSync() {
    failOnSync = true;
  }

  // 行为注入面
  std::map<std::string, std::string> files;
  std::set<std::string> dirs;
  size_t shortWriteLimit = static_cast<size_t>(-1);
  int renameError = 0;
  bool failOnSync = false;
  int nextHandle = 1;
  std::map<int, std::string> openHandles;
  int writeCalls = 0;
  int syncCalls = 0;
  int closeCalls = 0;
  int copyCalls = 0;
  int unlinkCalls = 0;
  std::vector<size_t> lastWriteSizes;
};

/** 确定性假摘要（FNV-1a 64 位扩展 32 字节；host 可验）。 */
class FakeDigest : public Sha256Digest {
public:
  void Update(const uint8_t* data, size_t length) override {
    accumulated.append(reinterpret_cast<const char*>(data), length);
  }

  std::vector<uint8_t> Digest() override {
    return FakeSha256Of(accumulated);
  }

  static std::vector<uint8_t> FakeSha256Of(const std::string& data) {
    uint64_t h = 1469598103934665603ull;
    for (unsigned char ch : data) {
      h ^= ch;
      h *= 1099511628211ull;
    }
    std::vector<uint8_t> out(32);
    for (int i = 0; i < 4; i += 1) {
      uint64_t v = h + static_cast<uint64_t>(i) * 0x9E3779B97F4A7C15ull;
      std::memcpy(out.data() + i * 8, &v, 8);
    }
    return out;
  }

  std::string accumulated;
};

DigestFactory FakeDigestFactory() {
  return [] { return std::unique_ptr<Sha256Digest>(new FakeDigest()); };
}

std::string FakeSha256Hex(const std::string& data) {
  const std::vector<uint8_t> digest = FakeDigest::FakeSha256Of(data);
  return airlanetrans::BytesToHex(digest.data(), digest.size());
}

} // namespace

// ── 纯函数面 ─────────────────────────────────────────────────────

ATL_CASE(staging, noConflict_returnsOriginalName) {
  ATL_CHECK_STREQ(airlanetrans::MakeConflictFreeName({"b.txt"}, "a.txt"), "a.txt");
}

ATL_CASE(staging, singleConflict_appendsOne) {
  ATL_CHECK_STREQ(airlanetrans::MakeConflictFreeName({"a.txt"}, "a.txt"), "a (1).txt");
}

ATL_CASE(staging, chainedConflict_findsFirstFreeSlot) {
  ATL_CHECK_STREQ(airlanetrans::MakeConflictFreeName({"a.txt", "a (1).txt"}, "a.txt"),
                  "a (2).txt");
}

ATL_CASE(staging, noExtension_wholeNameAsStem) {
  ATL_CHECK_STREQ(airlanetrans::MakeConflictFreeName({"README"}, "README"), "README (1)");
}

ATL_CASE(staging, multiDot_lastDotSplitsStemAndExt) {
  ATL_CHECK_STREQ(airlanetrans::MakeConflictFreeName({"a.b.c"}, "a.b.c"), "a.b (1).c");
}

ATL_CASE(staging, emptySet_returnsOriginalName) {
  ATL_CHECK_STREQ(airlanetrans::MakeConflictFreeName({}, "x.bin"), "x.bin");
}

ATL_CASE(staging, conflictCandidates_doNotCollideWithEachOther) {
  std::vector<std::string> existing = {"a.txt"};
  for (int n = 1; n <= 5; n += 1) {
    const std::string candidate = airlanetrans::MakeConflictFreeName(existing, "a.txt");
    ATL_CHECK(std::find(existing.begin(), existing.end(), candidate) == existing.end());
    existing.push_back(candidate);
  }
}

ATL_CASE(staging, sha256ExpectationMatches_cases) {
  using airlanetrans::Sha256ExpectationMatches;
  ATL_CHECK(Sha256ExpectationMatches("abc", ""));
  ATL_CHECK(Sha256ExpectationMatches("ABC", "abc"));
  ATL_CHECK(Sha256ExpectationMatches("abc", " ABC "));
  ATL_CHECK(!Sha256ExpectationMatches("abc", "abd"));
}

ATL_CASE(staging, bytesToHex_lowercase) {
  const uint8_t bytes[] = {0x00, 0x0f, 0xa5, 0xff};
  ATL_CHECK_STREQ(airlanetrans::BytesToHex(bytes, 4), "000fa5ff");
}

ATL_CASE(staging, uploadProgressPercent_clamp99AndFloor) {
  using airlanetrans::UploadProgressPercent;
  ATL_CHECK_EQ(UploadProgressPercent(0, 100), 0);
  ATL_CHECK_EQ(UploadProgressPercent(4, 100), 4);
  ATL_CHECK_EQ(UploadProgressPercent(99, 100), 99);
  ATL_CHECK_EQ(UploadProgressPercent(100, 100), 99);
  ATL_CHECK_EQ(UploadProgressPercent(999, 1000), 99);
  // floor 语义
  ATL_CHECK_EQ(UploadProgressPercent(1, 3), 33);
}

ATL_CASE(staging, uploadProgressPercent_zeroExpectedReturnsZero) {
  ATL_CHECK_EQ(airlanetrans::UploadProgressPercent(10, 0), 0);
}

ATL_CASE(staging, uploadFeedStalled_fifteenSecondBoundary) {
  using airlanetrans::UploadFeedStalled;
  ATL_CHECK(!UploadFeedStalled(1000, 15999));
  ATL_CHECK(UploadFeedStalled(1000, 16000));
}

// ── Staging 磁盘编排 ────────────────────────────────────────────

ATL_CASE(staging, happyPath_partToFinal) {
  FakeFileIO io;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  const std::string body = "hello world";
  staging.WriteChunk(reinterpret_cast<const uint8_t*>(body.data()), body.size());
  const StagingResult result = staging.Finish("");
  ATL_CHECK_STREQ(result.finalPath, "/staging/a.txt");
  ATL_CHECK(!result.renamed);
  ATL_CHECK_STREQ(result.sha256Hex, FakeSha256Hex(body));
  ATL_CHECK(result.sha256Matched);
  ATL_CHECK_STREQ(io.files["/staging/a.txt"], body);
  ATL_CHECK(io.files.count("/staging/a.txt.part") == 0);
  ATL_CHECK_EQ(io.syncCalls, 1);
}

ATL_CASE(staging, sha256Mismatch_keepsFile) {
  FakeFileIO io;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  const std::string body = "hello";
  staging.WriteChunk(reinterpret_cast<const uint8_t*>(body.data()), body.size());
  // 比对不符不删仅标记（422 语义归路由层）
  const StagingResult result = staging.Finish(FakeSha256Hex("other"));
  ATL_CHECK(!result.sha256Matched);
  ATL_CHECK(io.files.count("/staging/a.txt") == 1);
}

ATL_CASE(staging, expectedCaseInsensitive) {
  FakeFileIO io;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  const std::string body = "hello";
  staging.WriteChunk(reinterpret_cast<const uint8_t*>(body.data()), body.size());
  std::string upper = FakeSha256Hex(body);
  std::transform(upper.begin(), upper.end(), upper.begin(), ::toupper);
  const StagingResult result = staging.Finish(upper);
  ATL_CHECK(result.sha256Matched);
}

ATL_CASE(staging, abort_cleansPart) {
  FakeFileIO io;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  staging.WriteChunk(reinterpret_cast<const uint8_t*>("data"), 4);
  staging.Abort();
  ATL_CHECK(io.files.count("/staging/a.txt.part") == 0);
  ATL_CHECK(!staging.IsOpen());
}

ATL_CASE(staging, finishFailure_cleansPart) {
  FakeFileIO io;
  io.failOnSync = true;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  staging.WriteChunk(reinterpret_cast<const uint8_t*>("data"), 4);
  bool threw = false;
  try {
    staging.Finish("");
  } catch (const std::runtime_error&) {
    threw = true;
  }
  ATL_CHECK(threw);
  ATL_CHECK(io.files.count("/staging/a.txt.part") == 0);
}

ATL_CASE(staging, reopenAfterFinish_rejected) {
  FakeFileIO io;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  staging.Finish("");
  bool threw = false;
  try {
    staging.Open("/staging", "b.txt");
  } catch (const std::runtime_error&) {
    threw = true;
  }
  ATL_CHECK(threw);
}

ATL_CASE(staging, conflictRename_orchestration) {
  FakeFileIO io;
  io.files["/staging/a.txt"] = "旧内容";
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  staging.WriteChunk(reinterpret_cast<const uint8_t*>("new"), 3);
  const StagingResult result = staging.Finish("");
  ATL_CHECK(result.renamed);
  ATL_CHECK_STREQ(result.finalPath, "/staging/a (1).txt");
  ATL_CHECK_STREQ(io.files["/staging/a (1).txt"], "new");
}

ATL_CASE(staging, bufWriter_aggregationFlush) {
  FakeFileIO io;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "big.bin");
  // 512KiB×16＝8MiB 聚合上限：超限即同步 flush
  const std::string block(256 * 1024, 'x');
  for (int i = 0; i < 40; i += 1) {
    staging.WriteChunk(reinterpret_cast<const uint8_t*>(block.data()), block.size());
  }
  const StagingResult result = staging.Finish("");
  ATL_CHECK(result.sha256Matched);
  ATL_CHECK_EQ(io.files["/staging/big.bin"].size(),
               size_t(40) * 256 * 1024);
  // 10MiB 数据经聚合落为 2 次 WriteRaw（8MiB 超限 flush＋2MiB 尾 flush 于 finish）
  ATL_CHECK_EQ(io.writeCalls, 2);
  ATL_CHECK_EQ(io.lastWriteSizes.size(), size_t(2));
  ATL_CHECK_EQ(io.lastWriteSizes[0], size_t(8) * 1024 * 1024);
  ATL_CHECK_EQ(io.lastWriteSizes[1], size_t(2) * 1024 * 1024);
}

ATL_CASE(staging, bufWriter_lowMemoryTier) {
  FakeFileIO io;
  Staging staging(io, FakeDigestFactory());
  staging.SetAggregationBlocks(airlanetrans::kStagingAggregationBlocksLowMemory);
  staging.Open("/staging", "big.bin");
  const std::string block(256 * 1024, 'y');
  for (int i = 0; i < 20; i += 1) {
    staging.WriteChunk(reinterpret_cast<const uint8_t*>(block.data()), block.size());
  }
  staging.Finish("");
  // 5MiB 数据，低内存档 4MiB flush → 2 次 WriteRaw（4MiB＋1MiB 尾）
  ATL_CHECK_EQ(io.writeCalls, 2);
}

ATL_CASE(staging, shortWrite_guardLoop) {
  FakeFileIO io;
  io.shortWriteLimit = 1;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  const std::string body = "0123456789";
  staging.WriteChunk(reinterpret_cast<const uint8_t*>(body.data()), body.size());
  // 聚合窗内短写不触发（flush 归 finish），此处直接验证 flush 链路的循环补写
  const StagingResult result = staging.Finish("");
  ATL_CHECK_STREQ(io.files["/staging/a.txt"], body);
  ATL_CHECK(result.sha256Matched);
}

ATL_CASE(staging, renameExdev_fallbackCopyUnlink) {
  FakeFileIO io;
  io.renameError = EXDEV;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  staging.WriteChunk(reinterpret_cast<const uint8_t*>("data"), 4);
  const StagingResult result = staging.Finish("");
  ATL_CHECK_STREQ(result.finalPath, "/staging/a.txt");
  ATL_CHECK_STREQ(io.files["/staging/a.txt"], "data");
  ATL_CHECK_EQ(io.copyCalls, 1);
  ATL_CHECK_EQ(io.unlinkCalls, 1);
}

ATL_CASE(staging, renameEacces_fallbackCopyUnlink) {
  FakeFileIO io;
  io.renameError = EACCES;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  staging.WriteChunk(reinterpret_cast<const uint8_t*>("data"), 4);
  staging.Finish("");
  ATL_CHECK_EQ(io.copyCalls, 1);
  ATL_CHECK_EQ(io.unlinkCalls, 1);
}

ATL_CASE(staging, renameOtherError_finishThrows) {
  FakeFileIO io;
  io.renameError = EINVAL;
  Staging staging(io, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  staging.WriteChunk(reinterpret_cast<const uint8_t*>("data"), 4);
  bool threw = false;
  try {
    staging.Finish("");
  } catch (const std::runtime_error&) {
    threw = true;
  }
  ATL_CHECK(threw);
  // 非拒绝窗错误不回退拷贝
  ATL_CHECK_EQ(io.copyCalls, 0);
}

ATL_CASE(staging, renameFallbackUnlinkFailure_tolerated) {
  // 回退路径删源失败不阻断：.part 残件留置，终态已落目标位
  class UnlinkFailsOnPartIO : public FakeFileIO {
  public:
    void Unlink(const std::string& path) override {
      if (path.size() > 5 && path.compare(path.size() - 5, 5, ".part") == 0) {
        throw std::runtime_error("unlink refused");
      }
      FakeFileIO::Unlink(path);
    }
  };
  UnlinkFailsOnPartIO uio;
  uio.renameError = EXDEV;
  Staging staging(uio, FakeDigestFactory());
  staging.Open("/staging", "a.txt");
  staging.WriteChunk(reinterpret_cast<const uint8_t*>("data"), 4);
  const StagingResult result = staging.Finish("");
  ATL_CHECK_STREQ(uio.files["/staging/a.txt"], "data");
  ATL_CHECK(result.sha256Matched);
}

// ── InboundUploadStream 流编排 ──────────────────────────────────

ATL_CASE(staging, streamsChunksIncrementally_completesAtDeclaredSize) {
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 10,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(reinterpret_cast<const uint8_t*>("01234"), 5);
  ATL_CHECK(stream.BytesWritten() == 5);
  ATL_CHECK(!stream.Settled());
  stream.Feed(reinterpret_cast<const uint8_t*>("56789"), 5);
  ATL_CHECK(stream.Settled());
  ATL_CHECK_EQ(settles.size(), size_t(1));
  ATL_CHECK(settles[0].outcome == UploadStreamResult::Outcome::kCompleted);
  ATL_CHECK(settles[0].hasStaging);
  ATL_CHECK_STREQ(io.files["/staging/a.txt"], "0123456789");
}

ATL_CASE(staging, oversizeBeyondDeclaredLength_rejectedAndCleansPart) {
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 4,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(reinterpret_cast<const uint8_t*>("toolong"), 7);
  ATL_CHECK(stream.Settled());
  ATL_CHECK_EQ(settles.size(), size_t(1));
  ATL_CHECK(settles[0].outcome == UploadStreamResult::Outcome::kOversize);
  ATL_CHECK(io.files.count("/staging/a.txt.part") == 0);
}

ATL_CASE(staging, maxBytesCap_rejected) {
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 100, 10,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(reinterpret_cast<const uint8_t*>("0123456789A"), 11);
  ATL_CHECK(stream.Settled());
  ATL_CHECK_EQ(settles.size(), size_t(1));
  ATL_CHECK(settles[0].outcome == UploadStreamResult::Outcome::kOversize);
  ATL_CHECK(io.files.count("/staging/a.txt.part") == 0);
}

ATL_CASE(staging, sha256Mismatch_marksNotMatched) {
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", FakeSha256Hex("other"), 5,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(reinterpret_cast<const uint8_t*>("hello"), 5);
  ATL_CHECK(settles[0].outcome == UploadStreamResult::Outcome::kCompleted);
  ATL_CHECK(!settles[0].staging.sha256Matched);
  ATL_CHECK(io.files.count("/staging/a.txt") == 1);
}

ATL_CASE(staging, zeroSize_completesOnEmptyFeed) {
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 0,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(reinterpret_cast<const uint8_t*>(""), 0);
  ATL_CHECK(stream.Settled());
  ATL_CHECK(settles[0].outcome == UploadStreamResult::Outcome::kCompleted);
  // 空文件终件在位（空块跳写保完成判定）
  ATL_CHECK(io.files.count("/staging/a.txt") == 1);
  ATL_CHECK_EQ(io.files["/staging/a.txt"].size(), size_t(0));
}

ATL_CASE(staging, progressCallback_stepGateFivePercent) {
  FakeFileIO io;
  std::vector<int> percents;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 100,
      airlanetrans::kHttpBodyLimitBytes, [](const UploadStreamResult&) {},
      [&](int percent) { percents.push_back(percent); });
  for (int i = 0; i < 100; i += 1) {
    stream.Feed(reinterpret_cast<const uint8_t*>("x"), 1);
  }
  // 5/10/…/95 各一次（≥5% 步进闸；99 钳吞 96-99 的 4 点差→无步进呈报；
  // 100 收尾呈报归 settle 路径不经此闸）
  std::vector<int> expected = {5, 10, 15, 20, 25, 30, 35, 40, 45, 50,
                               55, 60, 65, 70, 75, 80, 85, 90, 95};
  ATL_CHECK_EQ(percents.size(), expected.size());
  for (size_t i = 0; i < expected.size() && i < percents.size(); i += 1) {
    ATL_CHECK_EQ(percents[i], expected[i]);
  }
}

ATL_CASE(staging, progressCallback_zeroSizeNoIncrementalReport) {
  FakeFileIO io;
  std::vector<int> percents;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 0,
      airlanetrans::kHttpBodyLimitBytes, [](const UploadStreamResult&) {},
      [&](int percent) { percents.push_back(percent); });
  stream.Feed(nullptr, 0);
  ATL_CHECK(percents.empty());
}

ATL_CASE(staging, progressCallback_emptyLeadingChunkNoReport) {
  FakeFileIO io;
  std::vector<int> percents;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 10,
      airlanetrans::kHttpBodyLimitBytes, [](const UploadStreamResult&) {},
      [&](int percent) { percents.push_back(percent); });
  // 非零定长 body 的空块仅 no-op：无进度呈报、不收尾，候后续实块
  stream.Feed(nullptr, 0);
  ATL_CHECK(percents.empty());
  ATL_CHECK(!stream.Settled());
}

ATL_CASE(staging, emptyLeadingChunk_noOpThenRealChunksComplete) {
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 3,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(nullptr, 0);
  stream.Feed(reinterpret_cast<const uint8_t*>("ab"), 2);
  stream.Feed(nullptr, 0);
  stream.Feed(reinterpret_cast<const uint8_t*>("c"), 1);
  ATL_CHECK(stream.Settled());
  ATL_CHECK_EQ(settles.size(), size_t(1));
  ATL_CHECK(settles[0].outcome == UploadStreamResult::Outcome::kCompleted);
  ATL_CHECK_STREQ(io.files["/staging/a.txt"], "abc");
}

ATL_CASE(staging, settle_firesExactlyOnce) {
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 2,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(reinterpret_cast<const uint8_t*>("hi"), 2);
  stream.Feed(reinterpret_cast<const uint8_t*>("late"), 4);
  stream.Abort();
  ATL_CHECK_EQ(settles.size(), size_t(1));
}

ATL_CASE(staging, errorFeed_failedSettle) {
  // 写盘异常（假件短写极限＋大块触发 flush 失败路径以 Sync 抛错承载）
  class FailSyncIO : public FakeFileIO {
  public:
    void Sync(int) override {
      throw std::runtime_error("sync io error");
    }
  };
  FailSyncIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 4,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(reinterpret_cast<const uint8_t*>("data"), 4);
  ATL_CHECK(stream.Settled());
  ATL_CHECK_EQ(settles.size(), size_t(1));
  ATL_CHECK(settles[0].outcome == UploadStreamResult::Outcome::kError);
  ATL_CHECK(!settles[0].errorText.empty());
}

ATL_CASE(staging, abort_midStream_cleansPart) {
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 100,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); });
  stream.Feed(reinterpret_cast<const uint8_t*>("data"), 4);
  stream.Abort();
  ATL_CHECK(stream.Settled());
  ATL_CHECK(settles.empty());
  ATL_CHECK(io.files.count("/staging/a.txt.part") == 0);
  // 收尾态后续喂入 no-op
  stream.Feed(reinterpret_cast<const uint8_t*>("more"), 4);
  ATL_CHECK(stream.BytesWritten() == 4);
}

ATL_CASE(staging, destructor_whileOpen_closesHandleAndRemovesPart) {
  // RAII 收尾：未 finish/abort 即析构——句柄关闭、.part 残件清理
  FakeFileIO io;
  {
    Staging staging(io, FakeDigestFactory());
    staging.Open("/staging", "a.txt");
    staging.WriteChunk(reinterpret_cast<const uint8_t*>("data"), 4);
    ATL_CHECK_EQ(io.openHandles.size(), size_t(1));
  }
  ATL_CHECK(io.openHandles.empty());
  ATL_CHECK(io.files.count("/staging/a.txt.part") == 0);
}

ATL_CASE(staging, uploadStream_destructorMidFlight_cleansPartWithoutSettle) {
  // 流未收尾即析构：.part 与句柄清理；终态回调不在析构面发出
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  {
    airlanetrans::InboundUploadStream stream(
        io, FakeDigestFactory(), "/staging", "a.txt", "", 100,
        airlanetrans::kHttpBodyLimitBytes,
        [&](const UploadStreamResult& result) { settles.push_back(result); });
    stream.Feed(reinterpret_cast<const uint8_t*>("data"), 4);
    ATL_CHECK(!stream.Settled());
    ATL_CHECK_EQ(io.openHandles.size(), size_t(1));
  }
  ATL_CHECK(settles.empty());
  ATL_CHECK(io.openHandles.empty());
  ATL_CHECK(io.files.count("/staging/a.txt.part") == 0);
}

ATL_CASE(staging, stallAnchor_refreshesOnChainProgressOnly) {
  FakeFileIO io;
  int64_t now = 1000;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 100,
      airlanetrans::kHttpBodyLimitBytes, [](const UploadStreamResult&) {}, nullptr,
      [&now] { return now; });
  stream.Feed(reinterpret_cast<const uint8_t*>("x"), 1);
  ATL_CHECK_EQ(stream.LastActivityAt(), int64_t(1000));
  now = 5000;
  // 空块跳写不刷新停摆锚
  stream.Feed(nullptr, 0);
  ATL_CHECK_EQ(stream.LastActivityAt(), int64_t(1000));
  // 写盘推进刷新
  stream.Feed(reinterpret_cast<const uint8_t*>("x"), 1);
  ATL_CHECK_EQ(stream.LastActivityAt(), int64_t(5000));
}

ATL_CASE(staging, stallAnchor_slowStreamNeverStalledWhileProgressing) {
  // 慢传链内持续推进即刷新锚不触发停摆（不误杀慢传）
  int64_t now = 0;
  FakeFileIO io;
  std::vector<UploadStreamResult> settles;
  airlanetrans::InboundUploadStream stream(
      io, FakeDigestFactory(), "/staging", "a.txt", "", 5,
      airlanetrans::kHttpBodyLimitBytes,
      [&](const UploadStreamResult& result) { settles.push_back(result); }, nullptr,
      [&now] { return now; });
  for (int i = 0; i < 5; i += 1) {
    now += 14000;
    stream.Feed(reinterpret_cast<const uint8_t*>("x"), 1);
    ATL_CHECK(!airlanetrans::UploadFeedStalled(stream.LastActivityAt(), now));
  }
  // 全程 70s 慢速推进收尾完成（无停摆误判）
  ATL_CHECK_EQ(settles.size(), size_t(1));
  ATL_CHECK(settles[0].outcome == UploadStreamResult::Outcome::kCompleted);
}
