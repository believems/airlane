#ifndef AIRLANETRANS_TRANS_CORE_STAGING_H
#define AIRLANETRANS_TRANS_CORE_STAGING_H

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

#include "digest_if.h"
#include "file_io_if.h"
#include "limits.h"

namespace airlanetrans {

/** 落盘结果（finalPath/renamed/sha256Hex/sha256Matched——比对不符不删仅标记）。 */
struct StagingResult {
  std::string finalPath;
  bool renamed = false;
  std::string sha256Hex;
  bool sha256Matched = false;
};

/**
 * 同名冲突循环探测（纯函数）：「stem (N).ext」自 N=1 递增，取首个不存在于
 * existingNames 的名字；无扩展名（含点前缀隐藏文件）整名作 stem；超探测
 * 上限抛错（kStagingMaxCollisionProbes）。
 */
std::string MakeConflictFreeName(const std::vector<std::string>& existingNames,
                                 const std::string& fileName);

/**
 * sha256 期望比对容错单源：expected 为空串＝无期望无比对恒 true；非空→
 * 双侧 trim+lowercase 比对。
 */
bool Sha256ExpectationMatches(const std::string& actualHex, const std::string& expected);

/**
 * staging 落盘编排（磁盘面）：.part 流式写（BufWriter 512KiB 块×聚合上限，
 * 超限同步 flush 防缓冲无界）→ fsync → 摘要终值 → 期望比对（不符不删仅
 * 标记）→ 冲突探测 → 原子改名去 .part（rename 拒绝窗 EXDEV/EACCES 回退
 * copy+unlink）。abort 与 finish 异常均清理 .part 残件（尽力而为）；未
 * finish/abort 即析构时由析构收尾（句柄仍开则关闭并清 .part）。收尾后实例
 * 拒复用（一次 open 对应一次 finish/abort）。全量写守卫（短写循环补写）
 * 归本件承载。文件/摘要面经 StagingFileIO/DigestFactory 注入。
 */
class Staging {
public:
  Staging(StagingFileIO& io, DigestFactory digestFactory);
  /** RAII 收尾：未 finish/abort 即析构时关闭句柄并清 .part 残件（尽力而为）。 */
  ~Staging();

  /** 聚合块档设置（低内存档 8 块；须在 Open 前调）。 */
  void SetAggregationBlocks(int blocks);

  void Open(const std::string& dir, const std::string& fileName);

  /** 喂入一块（聚合缓冲；空块零长度为 no-op；写失败抛）。 */
  void WriteChunk(const uint8_t* data, size_t length);

  /** 收尾：flush＋fsync＋摘要＋比对＋冲突探测＋改名；异常清 .part 后上抛。 */
  StagingResult Finish(const std::string& expectedSha256);

  /** 失败路径清理：关句柄、删 .part 残件（尽力而为），实例归收尾态。 */
  void Abort();

  bool IsOpen() const { return opened_; }

private:
  void FlushBuffer();
  void WriteFull(const uint8_t* data, size_t length);
  void CleanupPart();

  StagingFileIO& io_;
  DigestFactory digestFactory_;
  std::unique_ptr<Sha256Digest> digest_;
  std::string dir_;
  std::string fileName_;
  std::string partPath_;
  int handle_ = -1;
  bool opened_ = false;
  bool spent_ = false;
  int aggregationBlocks_ = kStagingAggregationBlocks;
  std::vector<uint8_t> buffer_;
};

/** 流式收尾结果（completed/oversize/error 三态）。 */
struct UploadStreamResult {
  enum class Outcome { kCompleted, kOversize, kError };
  Outcome outcome = Outcome::kError;
  bool hasStaging = false;
  StagingResult staging;
  std::string errorText;
};

/** 增量进度百分比单源：99 钳（100 保留收尾）＋floor；零/负定长返回 0。 */
int UploadProgressPercent(uint64_t written, uint64_t expectedSize);

/** 链内增量进度呈报步进判定：percent 距上次呈报 ≥ 步进值即呈报。 */
bool ProgressStepReached(int lastReportedPercent, int percent);

/** 停摆判定单源：链内最后活动距今 ≥15s 即停摆。 */
bool UploadFeedStalled(int64_t lastActivityAtMs, int64_t nowMs);

/**
 * 入站 upload 流式落盘编排（Staging 磁盘面＋定长/上限/进度语义）：逐块
 * 喂入（空块跳写保完成判定——零长 body 经空喂即收尾）；超定长/超总量
 * 上限拒收清 .part；写盘/收尾异常 error 收尾清 .part；达定长即 finish
 * 收尾；settlement 经回调一次必达（收尾态幂等）；进度呈报链内 ≥5% 步进
 * 闸＋99 钳；停摆锚 lastActivityAtMs（写盘推进刷新，空块跳写不刷新）。
 * 时钟经注入（host 假件可验停摆边界）。
 */
class InboundUploadStream {
public:
  using ProgressCallback = std::function<void(int percent)>;
  using SettledCallback = std::function<void(const UploadStreamResult&)>;

  InboundUploadStream(StagingFileIO& io, DigestFactory digestFactory,
                      const std::string& dir, const std::string& fileName,
                      const std::string& expectedSha256, uint64_t expectedSize,
                      uint64_t maxBytes, SettledCallback onSettled,
                      ProgressCallback onProgress = nullptr,
                      std::function<int64_t()> nowMs = nullptr);
  /** RAII 收尾：未收尾即析构时清 .part 残件（终态回调不在析构面发出）。 */
  ~InboundUploadStream();

  /** 喂入一块 body（收尾态幂等 no-op）。 */
  void Feed(const uint8_t* data, size_t length);

  uint64_t BytesWritten() const { return written_; }
  uint64_t ExpectedBytes() const { return expectedSize_; }
  int64_t LastActivityAt() const { return lastActivityAtMs_; }
  bool Settled() const { return settled_; }

  /** 连接中途断开/错误：清 .part 残件，实例归收尾态（不再喂入）。 */
  void Abort();

private:
  void Settle(const UploadStreamResult& result);

  Staging staging_;
  uint64_t expectedSize_;
  uint64_t maxBytes_;
  std::string expectedSha256_;
  uint64_t written_ = 0;
  bool settled_ = false;
  int lastReportedPercent_ = 0;
  int64_t lastActivityAtMs_ = 0;
  SettledCallback onSettled_;
  ProgressCallback onProgress_;
  std::function<int64_t()> nowMs_;
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_CORE_STAGING_H
