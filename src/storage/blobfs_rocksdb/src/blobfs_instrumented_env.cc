#include "blobfs_rocksdb/blobfs_instrumented_env.h"

#include "kv_latency_trace/request_trace.h"

#include <chrono>
#include <cstdint>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace blobfs_rocksdb {
namespace {

std::uint64_t NowNs() {
  return static_cast<std::uint64_t>(
      std::chrono::duration_cast<std::chrono::nanoseconds>(
          std::chrono::steady_clock::now().time_since_epoch())
          .count());
}

class TimedOperation {
 public:
  TimedOperation(std::shared_ptr<BlobfsEnvLatencyMonitor> monitor,
                 BlobfsEnvOperation operation, BlobfsEnvFileType file_type,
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
        "blobfs_env", BlobfsEnvFileTypeName(file_type_),
        BlobfsEnvOperationName(operation_), bytes_, elapsed_ns, status.ok());
    return status;
  }

  void FinishOk() {
    const std::uint64_t elapsed_ns = NowNs() - start_ns_;
    if (monitor_) {
      monitor_->Record(operation_, file_type_, elapsed_ns, bytes_, true);
    }
    kv_latency_trace::RecordForegroundStorageEvent(
        "blobfs_env", BlobfsEnvFileTypeName(file_type_),
        BlobfsEnvOperationName(operation_), bytes_, elapsed_ns, true);
  }

 private:
  std::shared_ptr<BlobfsEnvLatencyMonitor> monitor_;
  BlobfsEnvOperation operation_;
  BlobfsEnvFileType file_type_;
  std::uint64_t bytes_;
  std::uint64_t start_ns_;
};

class InstrumentedSequentialFile : public rocksdb::SequentialFileWrapper {
 public:
  InstrumentedSequentialFile(std::unique_ptr<rocksdb::SequentialFile> target,
                             std::shared_ptr<BlobfsEnvLatencyMonitor> monitor,
                             BlobfsEnvFileType file_type)
      : rocksdb::SequentialFileWrapper(target.get()),
        target_guard_(std::move(target)),
        monitor_(std::move(monitor)),
        file_type_(file_type) {}

  rocksdb::Status Read(size_t n, rocksdb::Slice* result,
                       char* scratch) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kSequentialRead,
                         file_type_, n);
    return timed.Finish(
        rocksdb::SequentialFileWrapper::Read(n, result, scratch));
  }

  rocksdb::Status Skip(std::uint64_t n) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kSequentialSkip,
                         file_type_, n);
    return timed.Finish(rocksdb::SequentialFileWrapper::Skip(n));
  }

 private:
  std::unique_ptr<rocksdb::SequentialFile> target_guard_;
  std::shared_ptr<BlobfsEnvLatencyMonitor> monitor_;
  BlobfsEnvFileType file_type_;
};

class InstrumentedRandomAccessFile : public rocksdb::RandomAccessFileWrapper {
 public:
  InstrumentedRandomAccessFile(
      std::unique_ptr<rocksdb::RandomAccessFile> target,
      std::shared_ptr<BlobfsEnvLatencyMonitor> monitor,
      BlobfsEnvFileType file_type)
      : rocksdb::RandomAccessFileWrapper(target.get()),
        target_guard_(std::move(target)),
        monitor_(std::move(monitor)),
        file_type_(file_type) {}

  rocksdb::Status Read(std::uint64_t offset, size_t n, rocksdb::Slice* result,
                       char* scratch) const override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kRandomRead, file_type_,
                         n);
    return timed.Finish(
        rocksdb::RandomAccessFileWrapper::Read(offset, n, result, scratch));
  }

  rocksdb::Status MultiRead(rocksdb::ReadRequest* reqs,
                            size_t num_reqs) override {
    std::uint64_t bytes = 0;
    for (size_t i = 0; i < num_reqs; ++i) {
      bytes += reqs[i].len;
    }
    TimedOperation timed(monitor_, BlobfsEnvOperation::kRandomMultiRead,
                         file_type_, bytes);
    return timed.Finish(
        rocksdb::RandomAccessFileWrapper::MultiRead(reqs, num_reqs));
  }

  rocksdb::Status Prefetch(std::uint64_t offset, size_t n) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kRandomPrefetch,
                         file_type_, n);
    return timed.Finish(
        rocksdb::RandomAccessFileWrapper::Prefetch(offset, n));
  }

 private:
  std::unique_ptr<rocksdb::RandomAccessFile> target_guard_;
  std::shared_ptr<BlobfsEnvLatencyMonitor> monitor_;
  BlobfsEnvFileType file_type_;
};

class InstrumentedWritableFile : public rocksdb::WritableFileWrapper {
 public:
  InstrumentedWritableFile(std::unique_ptr<rocksdb::WritableFile> target,
                           std::shared_ptr<BlobfsEnvLatencyMonitor> monitor,
                           BlobfsEnvFileType file_type)
      : rocksdb::WritableFileWrapper(target.get()),
        target_guard_(std::move(target)),
        monitor_(std::move(monitor)),
        file_type_(file_type) {}

  rocksdb::Status Append(const rocksdb::Slice& data) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableAppend,
                         file_type_, data.size());
    return timed.Finish(rocksdb::WritableFileWrapper::Append(data));
  }

  rocksdb::Status Append(
      const rocksdb::Slice& data,
      const rocksdb::DataVerificationInfo& verification_info) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableAppend,
                         file_type_, data.size());
    return timed.Finish(
        rocksdb::WritableFileWrapper::Append(data, verification_info));
  }

  rocksdb::Status PositionedAppend(const rocksdb::Slice& data,
                                   std::uint64_t offset) override {
    TimedOperation timed(monitor_,
                         BlobfsEnvOperation::kWritablePositionedAppend,
                         file_type_,
                         data.size());
    return timed.Finish(
        rocksdb::WritableFileWrapper::PositionedAppend(data, offset));
  }

  rocksdb::Status PositionedAppend(
      const rocksdb::Slice& data, std::uint64_t offset,
      const rocksdb::DataVerificationInfo& verification_info) override {
    TimedOperation timed(monitor_,
                         BlobfsEnvOperation::kWritablePositionedAppend,
                         file_type_,
                         data.size());
    return timed.Finish(rocksdb::WritableFileWrapper::PositionedAppend(
        data, offset, verification_info));
  }

  rocksdb::Status Truncate(std::uint64_t size) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableTruncate,
                         file_type_, 0);
    return timed.Finish(rocksdb::WritableFileWrapper::Truncate(size));
  }

  rocksdb::Status Close() override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableClose,
                         file_type_, 0);
    return timed.Finish(rocksdb::WritableFileWrapper::Close());
  }

  rocksdb::Status Flush() override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableFlush,
                         file_type_, 0);
    return timed.Finish(rocksdb::WritableFileWrapper::Flush());
  }

  rocksdb::Status Sync() override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableSync,
                         file_type_, 0);
    return timed.Finish(rocksdb::WritableFileWrapper::Sync());
  }

  rocksdb::Status Fsync() override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableFsync,
                         file_type_, 0);
    return timed.Finish(rocksdb::WritableFileWrapper::Fsync());
  }

  rocksdb::Status RangeSync(std::uint64_t offset,
                            std::uint64_t nbytes) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableRangeSync,
                         file_type_, nbytes);
    return timed.Finish(
        rocksdb::WritableFileWrapper::RangeSync(offset, nbytes));
  }

  rocksdb::Status Allocate(std::uint64_t offset, std::uint64_t len) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kWritableAllocate,
                         file_type_, len);
    return timed.Finish(rocksdb::WritableFileWrapper::Allocate(offset, len));
  }

 private:
  std::unique_ptr<rocksdb::WritableFile> target_guard_;
  std::shared_ptr<BlobfsEnvLatencyMonitor> monitor_;
  BlobfsEnvFileType file_type_;
};

class InstrumentedDirectory : public rocksdb::DirectoryWrapper {
 public:
  InstrumentedDirectory(std::unique_ptr<rocksdb::Directory> target,
                        std::shared_ptr<BlobfsEnvLatencyMonitor> monitor)
      : rocksdb::DirectoryWrapper(target.get()),
        target_guard_(std::move(target)),
        monitor_(std::move(monitor)) {}

  rocksdb::Status Fsync() override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kDirectoryFsync,
                         BlobfsEnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::DirectoryWrapper::Fsync());
  }

 private:
  std::unique_ptr<rocksdb::Directory> target_guard_;
  std::shared_ptr<BlobfsEnvLatencyMonitor> monitor_;
};

class InstrumentedBlobfsEnv : public rocksdb::EnvWrapper {
 public:
  InstrumentedBlobfsEnv(std::unique_ptr<rocksdb::Env> target,
                        std::shared_ptr<BlobfsEnvLatencyMonitor> monitor)
      : rocksdb::EnvWrapper(std::move(target)), monitor_(std::move(monitor)) {}

  rocksdb::Status NewSequentialFile(
      const std::string& fname, std::unique_ptr<rocksdb::SequentialFile>* result,
      const rocksdb::EnvOptions& options) override {
    const auto file_type = ClassifyBlobfsEnvFileType(fname);
    TimedOperation timed(monitor_, BlobfsEnvOperation::kNewSequentialFile,
                         file_type, 0);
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
    const auto file_type = ClassifyBlobfsEnvFileType(fname);
    TimedOperation timed(monitor_, BlobfsEnvOperation::kNewRandomAccessFile,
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
    const auto file_type = ClassifyBlobfsEnvFileType(fname);
    TimedOperation timed(monitor_, BlobfsEnvOperation::kNewWritableFile,
                         file_type, 0);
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
    const auto file_type = ClassifyBlobfsEnvFileType(fname);
    TimedOperation timed(monitor_, BlobfsEnvOperation::kNewWritableFile,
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
    const auto file_type = ClassifyBlobfsEnvFileType(fname);
    TimedOperation timed(monitor_, BlobfsEnvOperation::kNewWritableFile,
                         file_type, 0);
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
    TimedOperation timed(monitor_, BlobfsEnvOperation::kNewDirectory,
                         BlobfsEnvFileType::kDirectoryMeta, 0);
    auto status = rocksdb::EnvWrapper::NewDirectory(name, result);
    if (status.ok() && *result) {
      result->reset(new InstrumentedDirectory(std::move(*result), monitor_));
    }
    return timed.Finish(status);
  }

  rocksdb::Status FileExists(const std::string& fname) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kFileExists,
                         ClassifyBlobfsEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::FileExists(fname));
  }

  rocksdb::Status GetFileSize(const std::string& fname,
                              std::uint64_t* file_size) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kGetFileSize,
                         ClassifyBlobfsEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::GetFileSize(fname, file_size));
  }

  rocksdb::Status RenameFile(const std::string& src,
                             const std::string& target) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kRenameFile,
                         ClassifyBlobfsEnvFileType(target), 0);
    return timed.Finish(rocksdb::EnvWrapper::RenameFile(src, target));
  }

  rocksdb::Status DeleteFile(const std::string& fname) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kDeleteFile,
                         ClassifyBlobfsEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::DeleteFile(fname));
  }

  rocksdb::Status LinkFile(const std::string& src,
                           const std::string& target) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kLinkFile,
                         ClassifyBlobfsEnvFileType(target), 0);
    return timed.Finish(rocksdb::EnvWrapper::LinkFile(src, target));
  }

  rocksdb::Status GetChildren(const std::string& dir,
                              std::vector<std::string>* result) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kGetChildren,
                         BlobfsEnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::EnvWrapper::GetChildren(dir, result));
  }

  rocksdb::Status CreateDir(const std::string& dirname) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kCreateDir,
                         BlobfsEnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::EnvWrapper::CreateDir(dirname));
  }

  rocksdb::Status CreateDirIfMissing(const std::string& dirname) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kCreateDirIfMissing,
                         BlobfsEnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::EnvWrapper::CreateDirIfMissing(dirname));
  }

  rocksdb::Status DeleteDir(const std::string& dirname) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kDeleteDir,
                         BlobfsEnvFileType::kDirectoryMeta, 0);
    return timed.Finish(rocksdb::EnvWrapper::DeleteDir(dirname));
  }

  rocksdb::Status GetFileModificationTime(
      const std::string& fname, std::uint64_t* file_mtime) override {
    TimedOperation timed(monitor_,
                         BlobfsEnvOperation::kGetFileModificationTime,
                         ClassifyBlobfsEnvFileType(fname), 0);
    return timed.Finish(
        rocksdb::EnvWrapper::GetFileModificationTime(fname, file_mtime));
  }

  rocksdb::Status LockFile(const std::string& fname,
                           rocksdb::FileLock** lock) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kLockFile,
                         ClassifyBlobfsEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::LockFile(fname, lock));
  }

  rocksdb::Status UnlockFile(rocksdb::FileLock* lock) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kUnlockFile,
                         BlobfsEnvFileType::kLock, 0);
    return timed.Finish(rocksdb::EnvWrapper::UnlockFile(lock));
  }

  rocksdb::Status NewLogger(const std::string& fname,
                            std::shared_ptr<rocksdb::Logger>* result) override {
    TimedOperation timed(monitor_, BlobfsEnvOperation::kNewLogger,
                         ClassifyBlobfsEnvFileType(fname), 0);
    return timed.Finish(rocksdb::EnvWrapper::NewLogger(fname, result));
  }

 private:
  std::shared_ptr<BlobfsEnvLatencyMonitor> monitor_;
};

}  // namespace

std::unique_ptr<rocksdb::Env> NewInstrumentedBlobfsEnv(
    std::unique_ptr<rocksdb::Env> target,
    std::shared_ptr<BlobfsEnvLatencyMonitor> monitor) {
  if (!target || !monitor) {
    return target;
  }
  return std::unique_ptr<rocksdb::Env>(
      new InstrumentedBlobfsEnv(std::move(target), std::move(monitor)));
}

}  // namespace blobfs_rocksdb
