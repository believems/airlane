#include "posix_file_io.h"

#include <cerrno>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace airlanetrans {

namespace {

[[noreturn]] void ThrowIoError(const char* op, const std::string& path, int err) {
  throw std::runtime_error(std::string("staging io ") + op + " 失败(" + std::to_string(err) +
                           "): " + path);
}

} // namespace

PosixStagingFileIO& PosixFileIo()
{
  static PosixStagingFileIO io;
  return io;
}

bool PosixStagingFileIO::PathExists(const std::string& path)
{
  struct stat st;
  return ::stat(path.c_str(), &st) == 0;
}

void PosixStagingFileIO::MakeDir(const std::string& path)
{
  if (::mkdir(path.c_str(), 0755) != 0 && errno != EEXIST) {
    ThrowIoError("mkdir", path, errno);
  }
}

std::vector<std::string> PosixStagingFileIO::ListNames(const std::string& dir)
{
  DIR* handle = ::opendir(dir.c_str());
  if (handle == nullptr) {
    ThrowIoError("opendir", dir, errno);
  }
  std::vector<std::string> names;
  while (true) {
    dirent* entry = ::readdir(handle);
    if (entry == nullptr) {
      break;
    }
    const std::string name = entry->d_name;
    if (name == "." || name == "..") {
      continue;
    }
    names.push_back(name);
  }
  ::closedir(handle);
  return names;
}

int PosixStagingFileIO::OpenWrite(const std::string& path)
{
  const int fd = ::open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (fd < 0) {
    ThrowIoError("openWrite", path, errno);
  }
  return fd;
}

size_t PosixStagingFileIO::WriteRaw(int handle, const uint8_t* data, size_t length)
{
  const ssize_t n = ::write(handle, data, length);
  if (n < 0) {
    ThrowIoError("write", std::to_string(handle), errno);
  }
  return static_cast<size_t>(n);
}

void PosixStagingFileIO::Sync(int handle)
{
  if (::fsync(handle) != 0) {
    ThrowIoError("fsync", std::to_string(handle), errno);
  }
}

void PosixStagingFileIO::CloseFd(int handle)
{
  if (::close(handle) != 0) {
    ThrowIoError("close", std::to_string(handle), errno);
  }
}

int PosixStagingFileIO::Rename(const std::string& from, const std::string& to)
{
  if (::rename(from.c_str(), to.c_str()) != 0) {
    return errno;
  }
  return 0;
}

void PosixStagingFileIO::CopyFile(const std::string& from, const std::string& to)
{
  const int inFd = ::open(from.c_str(), O_RDONLY);
  if (inFd < 0) {
    ThrowIoError("copyOpenRead", from, errno);
  }
  const int outFd = ::open(to.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (outFd < 0) {
    ::close(inFd);
    ThrowIoError("copyOpenWrite", to, errno);
  }
  std::vector<uint8_t> buf(256 * 1024);
  while (true) {
    const ssize_t n = ::read(inFd, buf.data(), buf.size());
    if (n < 0) {
      ::close(inFd);
      ::close(outFd);
      ThrowIoError("copyRead", from, errno);
    }
    if (n == 0) {
      break;
    }
    size_t offset = 0;
    while (offset < static_cast<size_t>(n)) {
      const ssize_t written = ::write(outFd, buf.data() + offset, static_cast<size_t>(n) - offset);
      if (written < 0) {
        ::close(inFd);
        ::close(outFd);
        ThrowIoError("copyWrite", to, errno);
      }
      offset += static_cast<size_t>(written);
    }
  }
  ::close(inFd);
  if (::fsync(outFd) != 0 || ::close(outFd) != 0) {
    ThrowIoError("copyClose", to, errno);
  }
}

void PosixStagingFileIO::Unlink(const std::string& path)
{
  if (::unlink(path.c_str()) != 0 && errno != ENOENT) {
    ThrowIoError("unlink", path, errno);
  }
}

} // namespace airlanetrans
