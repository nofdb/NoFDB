#include "rocksdb_env_monitor/instrumented_env.h"

#include "kv_latency_trace/request_trace.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <fcntl.h>
#include <memory>
#include <string>
#include <unistd.h>
#include <utility>
#include <vector>

namespace rocksdb_env_monitor {
namespace {

std::uint64_t NowNs() {
  return static_cast<std::uint64_t>(
      std::chrono::duration_cast<std::chrono::nanoseconds>(
          std::chrono::steady_clock::now().time_since_epoch())
          .count());
}

class SyncTraceMarker {
 public:
  static SyncTraceMarker& Instance() {
    static SyncTraceMarker marker;
    return marker;
  }

  std::uint64_t Begin(EnvFileType file_type, EnvOperation operation) {
    if (fd_ < 0 || file_type != EnvFileType::kWal) {
      return 0;
    }
    const auto id = next_id_.fetch_add(1, std::memory_order_relaxed);
    Write("enter", id, file_type, operation, true);
    return id;
  }

  void End(std::uint64_t id, EnvFileType file_type, EnvOperation operation,
           bool ok) {
    if (id == 0 || fd_ < 0) {
      return;
    }
    Write("exit", id, file_type, operation, ok);
  }

 private:
  SyncTraceMarker() {
    const char* raw_path = std::getenv("NOFDB_ENV_TRACE_MARKER_PATH");
    if (raw_path == nullptr || raw_path[0] == '\0') {
      return;
    }
    fd_ = ::open(raw_path, O_WRONLY | O_CLOEXEC);
  }

  ~SyncTraceMarker() {
    if (fd_ >= 0) {
      ::close(fd_);
    }
  }

  void Write(const char* phase, std::uint64_t id, EnvFileType file_type,
             EnvOperation operation, bool ok) {
    char line[256];
    const int len = std::snprintf(
        line, sizeof(line),
        "nofdb_env_sync_%s id=%llu file_type=%s op=%s ok=%d\n",
        phase,
        static_cast<unsigned long long>(id),
        EnvFileTypeName(file_type),
        EnvOperationName(operation),
        ok ? 1 : 0);
    if (len <= 0) {
      return;
    }
    const auto write_len =
        static_cast<std::size_t>(len) < sizeof(line) ? len : sizeof(line) - 1;
    (void)::write(fd_, line, write_len);
  }

  int fd_ = -1;
  std::atomic<std::uint64_t> next_id_{1};
};

class TimedOperation {
 public:
  TimedOperation(std::shared_ptr<EnvLatencyMonitor> monitor,
                 EnvOperation operation, EnvFileType file_type,
                 std::uint64_t bytes)
      : monitor_(std::move(monitor)),
        operation_(operation),
        file_type_(file_type),
        bytes_(bytes),
        start_ns_(NowNs()) {}

  template <typename StatusT>
  StatusT Finish(StatusT status) {
    const std::uint64_t elapsed_ns = NowNs() - start_ns_;
    if (monitor_) {
      monitor_->Record(operation_, file_type_, elapsed_ns, bytes_, status.ok());
    }
    kv_latency_trace::RecordForegroundStorageEvent(
        "posix_env", EnvFileTypeName(file_type_), EnvOperationName(operation_),
        bytes_, elapsed_ns, status.ok());
    return status;
  }

 private:
  std::shared_ptr<EnvLatencyMonitor> monitor_;
  EnvOperation operation_;
  EnvFileType file_type_;
  std::uint64_t bytes_;
  std::uint64_t start_ns_;
};

class InstrumentedSequentialFile : public rocksdb::SequentialFileWrapper {
 public:
  InstrumentedSequentialFile(std::unique_ptr<rocksdb::SequentialFile> target,
                             std::shared_ptr<EnvLatencyMonitor> monitor,
                             EnvFileType file_type)
      : rocksdb::SequentialFileWrapper(target.get()),
        target_guard_(std::move(target)),
        monitor_(std::move(monitor)),
        file_type_(file_type) {}

  rocksdb::Status Read(size_t n, rocksdb::Slice* result,
                       char* scratch) override {
    TimedOperation timed(monitor_, EnvOperation::kSequentialRead, file_type_, n);
    return timed.Finish(
        rocksdb::SequentialFileWrapper::Read(n, result, scratch));
  }

  rocksdb::Status Skip(std::uint64_t n) override {
    TimedOperation timed(monitor_, EnvOperation::kSequentialSkip, file_type_, n);
    return timed.Finish(rocksdb::SequentialFileWrapper::Skip(n));
  }

 private:
  std::unique_ptr<rocksdb::SequentialFile> target_guard_;
  std::shared_ptr<EnvLatencyMonitor> monitor_;
  EnvFileType file_type_;
};

class InstrumentedRandomAccessFile : public rocksdb::RandomAccessFileWrapper {
 public:
  InstrumentedRandomAccessFile(
      std::unique_ptr<rocksdb::RandomAccessFile> target,
      std::shared_ptr<EnvLatencyMonitor> monitor,
      EnvFileType file_type)
      : rocksdb::RandomAccessFileWrapper(target.get()),
        target_guard_(std::move(target)),
        monitor_(std::move(monitor)),
        file_type_(file_type) {}

  rocksdb::Status Read(std::uint64_t offset, size_t n, rocksdb::Slice* result,
                       char* scratch) const override {
    TimedOperation timed(monitor_, EnvOperation::kRandomRead, file_type_, n);
    return timed.Finish(
        rocksdb::RandomAccessFileWrapper::Read(offset, n, result, scratch));
  }

  rocksdb::Status MultiRead(rocksdb::ReadRequest* reqs,
                            size_t num_reqs) override {
    std::uint64_t bytes = 0;
    for (size_t i = 0; i < num_reqs; ++i) {
      bytes += reqs[i].len;
    }
    TimedOperation timed(monitor_, EnvOperation::kRandomMultiRead, file_type_,
                         bytes);
    return timed.Finish(
        rocksdb::RandomAccessFileWrapper::MultiRead(reqs, num_reqs));
  }

  rocksdb::Status Prefetch(std::uint64_t offset, size_t n) override {
    TimedOperation timed(monitor_, EnvOperation::kRandomPrefetch, file_type_, n);
    return timed.Finish(
        rocksdb::RandomAccessFileWrapper::Prefetch(offset, n));
  }

 private:
  std::unique_ptr<rocksdb::RandomAccessFile> target_guard_;
  std::shared_ptr<EnvLatencyMonitor> monitor_;
  EnvFileType file_type_;
};

class InstrumentedWritableFile : public rocksdb::WritableFileWrapper {
 public:
  InstrumentedWritableFile(std::unique_ptr<rocksdb::WritableFile> target,
                           std::shared_ptr<EnvLatencyMonitor> monitor,
                           EnvFileType file_type)
      : rocksdb::WritableFileWrapper(target.get()),
        target_guard_(std::move(target)),
        monitor_(std::move(monitor)),
        file_type_(file_type) {}

  rocksdb::Status Append(const rocksdb::Slice& data) override {
    TimedOperation timed(monitor_, EnvOperation::kWritableAppend, file_type_,
                         data.size());
    return timed.Finish(rocksdb::WritableFileWrapper::Append(data));
  }

  rocksdb::Status Append(
      const rocksdb::Slice& data,
      const rocksdb::DataVerificationInfo& verification_info) override {
    TimedOperation timed(monitor_, EnvOperation::kWritableAppend, file_type_,
                         data.size());
    return timed.Finish(
        rocksdb::WritableFileWrapper::Append(data, verification_info));
  }

  rocksdb::Status PositionedAppend(const rocksdb::Slice& data,
                                   std::uint64_t offset) override {
    TimedOperation timed(monitor_, EnvOperation::kWritablePositionedAppend,
                         file_type_,
                         data.size());
    return timed.Finish(
        rocksdb::WritableFileWrapper::PositionedAppend(data, offset));
  }

  rocksdb::Status PositionedAppend(
      const rocksdb::Slice& data, std::uint64_t offset,
      const rocksdb::DataVerificationInfo& verification_info) override {
    TimedOperation timed(monitor_, EnvOperation::kWritablePositionedAppend,
                         file_type_,
                         data.size());
    return timed.Finish(rocksdb::WritableFileWrapper::PositionedAppend(
        data, offset, verification_info));
  }

  rocksdb::Status Truncate(std::uint64_t size) override {
    TimedOperation timed(monitor_, EnvOperation::kWritableTruncate, file_type_,
                         0);
    return timed.Finish(rocksdb::WritableFileWrapper::Truncate(size));
  }

  rocksdb::Status Close() override {
    TimedOperation timed(monitor_, EnvOperation::kWritableClose, file_type_, 0);
    return timed.Finish(rocksdb::WritableFileWrapper::Close());
  }

  rocksdb::Status Flush() override {
    TimedOperation timed(monitor_, EnvOperation::kWritableFlush, file_type_, 0);
    return timed.Finish(rocksdb::WritableFileWrapper::Flush());
  }

  rocksdb::Status Sync() override {
    auto& marker = SyncTraceMarker::Instance();
    const auto trace_id =
        marker.Begin(file_type_, EnvOperation::kWritableSync);
    TimedOperation timed(monitor_, EnvOperation::kWritableSync, file_type_, 0);
    auto status = rocksdb::WritableFileWrapper::Sync();
    marker.End(trace_id, file_type_, EnvOperation::kWritableSync, status.ok());
    return timed.Finish(status);
  }

  rocksdb::Status Fsync() override {
    auto& marker = SyncTraceMarker::Instance();
    const auto trace_id =
        marker.Begin(file_type_, EnvOperation::kWritableFsync);
    TimedOperation timed(monitor_, EnvOperation::kWritableFsync, file_type_, 0);
    auto status = rocksdb::WritableFileWrapper::Fsync();
    marker.End(trace_id, file_type_, EnvOperation::kWritableFsync, status.ok());
    return timed.Finish(status);
  }

  rocksdb::Status RangeSync(std::uint64_t offset,
                            std::uint64_t nbytes) override {
    TimedOperation timed(monitor_, EnvOperation::kWritableRangeSync, file_type_,
                         nbytes);
    return timed.Finish(
        rocksdb::WritableFileWrapper::RangeSync(offset, nbytes));
  }

  rocksdb::Status Allocate(std::uint64_t offset, std::uint64_t len) override {
    TimedOperation timed(monitor_, EnvOperation::kWritableAllocate, file_type_,
                         len);
    return timed.Finish(rocksdb::WritableFileWrapper::Allocate(offset, len));
  }

 private:
  std::unique_ptr<rocksdb::WritableFile> target_guard_;
  std::shared_ptr<EnvLatencyMonitor> monitor_;
  EnvFileType file_type_;
};

class InstrumentedDirectory : public rocksdb::DirectoryWrapper {
 public:
  InstrumentedDirectory(std::unique_ptr<rocksdb::Directory> target,
                        std::shared_ptr<EnvLatencyMonitor> monitor)
      : rocksdb::DirectoryWrapper(target.get()),
        target_guard_(std::move(target)),
        monitor_(std::move(monitor)) {}

  rocksdb::Status Fsync() override {
    TimedOperation timed(monitor_, EnvOperation::kDirectoryFsync,
                         EnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::DirectoryWrapper::Fsync());
  }

 private:
  std::unique_ptr<rocksdb::Directory> target_guard_;
  std::shared_ptr<EnvLatencyMonitor> monitor_;
};

class InstrumentedEnv : public rocksdb::EnvWrapper {
 public:
  InstrumentedEnv(rocksdb::Env* target,
                  std::shared_ptr<EnvLatencyMonitor> monitor)
      : rocksdb::EnvWrapper(target), monitor_(std::move(monitor)) {}

  InstrumentedEnv(std::unique_ptr<rocksdb::Env> target,
                  std::shared_ptr<EnvLatencyMonitor> monitor)
      : rocksdb::EnvWrapper(std::move(target)), monitor_(std::move(monitor)) {}

  rocksdb::Status NewSequentialFile(
      const std::string& fname, std::unique_ptr<rocksdb::SequentialFile>* result,
      const rocksdb::EnvOptions& options) override {
    const auto file_type = ClassifyEnvFileType(fname);
    TimedOperation timed(monitor_, EnvOperation::kNewSequentialFile, file_type,
                         0);
    auto status = rocksdb::EnvWrapper::NewSequentialFile(fname, result, options);
    if (status.ok() && *result) {
      result->reset(
          new InstrumentedSequentialFile(std::move(*result), monitor_,
                                         file_type));
    }
    return timed.Finish(status);
  }

  rocksdb::Status NewRandomAccessFile(
      const std::string& fname,
      std::unique_ptr<rocksdb::RandomAccessFile>* result,
      const rocksdb::EnvOptions& options) override {
    const auto file_type = ClassifyEnvFileType(fname);
    TimedOperation timed(monitor_, EnvOperation::kNewRandomAccessFile,
                         file_type, 0);
    auto status =
        rocksdb::EnvWrapper::NewRandomAccessFile(fname, result, options);
    if (status.ok() && *result) {
      result->reset(
          new InstrumentedRandomAccessFile(std::move(*result), monitor_,
                                           file_type));
    }
    return timed.Finish(status);
  }

  rocksdb::Status NewWritableFile(
      const std::string& fname, std::unique_ptr<rocksdb::WritableFile>* result,
      const rocksdb::EnvOptions& options) override {
    const auto file_type = ClassifyEnvFileType(fname);
    TimedOperation timed(monitor_, EnvOperation::kNewWritableFile, file_type,
                         0);
    auto status = rocksdb::EnvWrapper::NewWritableFile(fname, result, options);
    if (status.ok() && *result) {
      result->reset(
          new InstrumentedWritableFile(std::move(*result), monitor_,
                                       file_type));
    }
    return timed.Finish(status);
  }

  rocksdb::Status ReopenWritableFile(
      const std::string& fname, std::unique_ptr<rocksdb::WritableFile>* result,
      const rocksdb::EnvOptions& options) override {
    const auto file_type = ClassifyEnvFileType(fname);
    TimedOperation timed(monitor_, EnvOperation::kReopenWritableFile,
                         file_type, 0);
    auto status =
        rocksdb::EnvWrapper::ReopenWritableFile(fname, result, options);
    if (status.ok() && *result) {
      result->reset(
          new InstrumentedWritableFile(std::move(*result), monitor_,
                                       file_type));
    }
    return timed.Finish(status);
  }

  rocksdb::Status ReuseWritableFile(
      const std::string& fname, const std::string& old_fname,
      std::unique_ptr<rocksdb::WritableFile>* result,
      const rocksdb::EnvOptions& options) override {
    const auto file_type = ClassifyEnvFileType(fname);
    TimedOperation timed(monitor_, EnvOperation::kReuseWritableFile, file_type,
                         0);
    auto status =
        rocksdb::EnvWrapper::ReuseWritableFile(fname, old_fname, result,
                                              options);
    if (status.ok() && *result) {
      result->reset(
          new InstrumentedWritableFile(std::move(*result), monitor_,
                                       file_type));
    }
    return timed.Finish(status);
  }

  rocksdb::Status NewDirectory(
      const std::string& name,
      std::unique_ptr<rocksdb::Directory>* result) override {
    TimedOperation timed(monitor_, EnvOperation::kNewDirectory,
                         EnvFileType::kDirectoryMeta, 0);
    auto status = rocksdb::EnvWrapper::NewDirectory(name, result);
    if (status.ok() && *result) {
      result->reset(new InstrumentedDirectory(std::move(*result), monitor_));
    }
    return timed.Finish(status);
  }

  rocksdb::Status FileExists(const std::string& fname) override {
    TimedOperation timed(monitor_, EnvOperation::kFileExists,
                         ClassifyEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::FileExists(fname));
  }

  rocksdb::Status GetFileSize(const std::string& fname,
                              std::uint64_t* file_size) override {
    TimedOperation timed(monitor_, EnvOperation::kGetFileSize,
                         ClassifyEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::GetFileSize(fname, file_size));
  }

  rocksdb::Status RenameFile(const std::string& src,
                             const std::string& target) override {
    TimedOperation timed(monitor_, EnvOperation::kRenameFile,
                         ClassifyEnvFileType(target), 0);
    return timed.Finish(rocksdb::EnvWrapper::RenameFile(src, target));
  }

  rocksdb::Status DeleteFile(const std::string& fname) override {
    TimedOperation timed(monitor_, EnvOperation::kDeleteFile,
                         ClassifyEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::DeleteFile(fname));
  }

  rocksdb::Status LinkFile(const std::string& src,
                           const std::string& target) override {
    TimedOperation timed(monitor_, EnvOperation::kLinkFile,
                         ClassifyEnvFileType(target), 0);
    return timed.Finish(rocksdb::EnvWrapper::LinkFile(src, target));
  }

  rocksdb::Status GetChildren(const std::string& dir,
                              std::vector<std::string>* result) override {
    TimedOperation timed(monitor_, EnvOperation::kGetChildren,
                         EnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::EnvWrapper::GetChildren(dir, result));
  }

  rocksdb::Status CreateDir(const std::string& dirname) override {
    TimedOperation timed(monitor_, EnvOperation::kCreateDir,
                         EnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::EnvWrapper::CreateDir(dirname));
  }

  rocksdb::Status CreateDirIfMissing(const std::string& dirname) override {
    TimedOperation timed(monitor_, EnvOperation::kCreateDirIfMissing,
                         EnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::EnvWrapper::CreateDirIfMissing(dirname));
  }

  rocksdb::Status DeleteDir(const std::string& dirname) override {
    TimedOperation timed(monitor_, EnvOperation::kDeleteDir,
                         EnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::EnvWrapper::DeleteDir(dirname));
  }

  rocksdb::Status GetFileModificationTime(
      const std::string& fname, std::uint64_t* file_mtime) override {
    TimedOperation timed(monitor_, EnvOperation::kGetFileModificationTime,
                         ClassifyEnvFileType(fname), 0);
    return timed.Finish(
        rocksdb::EnvWrapper::GetFileModificationTime(fname, file_mtime));
  }

  rocksdb::Status LockFile(const std::string& fname,
                           rocksdb::FileLock** lock) override {
    TimedOperation timed(monitor_, EnvOperation::kLockFile,
                         ClassifyEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::LockFile(fname, lock));
  }

  rocksdb::Status UnlockFile(rocksdb::FileLock* lock) override {
    TimedOperation timed(monitor_, EnvOperation::kUnlockFile,
                         EnvFileType::kLock, 0);
    return timed.Finish(rocksdb::EnvWrapper::UnlockFile(lock));
  }

 private:
  std::shared_ptr<EnvLatencyMonitor> monitor_;
};

}  // namespace

std::unique_ptr<rocksdb::Env> NewInstrumentedEnv(
    rocksdb::Env* target, std::shared_ptr<EnvLatencyMonitor> monitor) {
  if (target == nullptr || !monitor) {
    return nullptr;
  }
  return std::unique_ptr<rocksdb::Env>(
      new InstrumentedEnv(target, std::move(monitor)));
}

std::unique_ptr<rocksdb::Env> NewInstrumentedEnv(
    std::unique_ptr<rocksdb::Env> target,
    std::shared_ptr<EnvLatencyMonitor> monitor) {
  if (!target || !monitor) {
    return target;
  }
  return std::unique_ptr<rocksdb::Env>(
      new InstrumentedEnv(std::move(target), std::move(monitor)));
}

}  // namespace rocksdb_env_monitor
