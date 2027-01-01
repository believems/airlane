#ifndef AIRLANETRANS_TRANS_NET_POSIX_FILE_IO_H
#define AIRLANETRANS_TRANS_NET_POSIX_FILE_IO_H

#include "trans_core/file_io_if.h"

namespace airlanetrans {

/** staging 文件面设备真实现（POSIX；不进 host 测试目标）。 */
class PosixStagingFileIO : public StagingFileIO {
public:
  bool PathExists(const std::string& path) override;
  void MakeDir(const std::string& path) override;
  std::vector<std::string> ListNames(const std::string& dir) override;
  int OpenWrite(const std::string& path) override;
  size_t WriteRaw(int handle, const uint8_t* data, size_t length) override;
  void Sync(int handle) override;
  void CloseFd(int handle) override;
  int Rename(const std::string& from, const std::string& to) override;
  void CopyFile(const std::string& from, const std::string& to) override;
  void Unlink(const std::string& path) override;
};

/** 进程级单例（会话线程共用；无状态件）。 */
PosixStagingFileIO& PosixFileIo();

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_NET_POSIX_FILE_IO_H
