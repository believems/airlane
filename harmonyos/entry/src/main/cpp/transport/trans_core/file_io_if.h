#ifndef AIRLANETRANS_TRANS_CORE_FILE_IO_IF_H
#define AIRLANETRANS_TRANS_CORE_FILE_IO_IF_H

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace airlanetrans {

/**
 * staging 落盘文件面注入契约：host 单测内存假件与设备 POSIX 真实现两态
 * 同构。失败面统一异常承载（std::runtime_error，errno 串化文本）；唯
 * Rename 以返回码承载（EXDEV/EACCES 拒绝窗判定归 staging 编排消费）。
 */
class StagingFileIO {
public:
  virtual ~StagingFileIO() = default;

  /** 路径存在性（任何错误归 false）。 */
  virtual bool PathExists(const std::string& path) = 0;

  /** 目录创建（已存在为 no-op；失败抛）。 */
  virtual void MakeDir(const std::string& path) = 0;

  /** 目录内名字全集（失败抛）。 */
  virtual std::vector<std::string> ListNames(const std::string& dir) = 0;

  /** 独占写打开（CREATE|TRUNC 语义），返回句柄（失败抛）。 */
  virtual int OpenWrite(const std::string& path) = 0;

  /**
   * 原始写入：允许短写（返回本次实写字节数；硬错误抛）。全量写守卫
   * （短写循环补写）由 staging 编排承载——host 假件模拟短写形态即可
   * 驱动该守卫。
   */
  virtual size_t WriteRaw(int handle, const uint8_t* data, size_t length) = 0;

  /** fsync（失败抛）。 */
  virtual void Sync(int handle) = 0;

  /** 关句柄（失败抛；残件清理路径的关闭失败尽力而为不阻断）。 */
  virtual void CloseFd(int handle) = 0;

  /**
   * 改名：成功返回 0，失败返回 errno 形态错误码（不抛）。staging 编排
   * 据 EXDEV/EACCES 走 copy+unlink 回退（公共目录 rename 拒绝窗）。
   */
  virtual int Rename(const std::string& from, const std::string& to) = 0;

  /** 整文件拷贝（拒绝窗回退承载；失败抛）。 */
  virtual void CopyFile(const std::string& from, const std::string& to) = 0;

  /** 删除文件（失败抛；残件清理路径尽力而为）。 */
  virtual void Unlink(const std::string& path) = 0;
};

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_CORE_FILE_IO_IF_H
