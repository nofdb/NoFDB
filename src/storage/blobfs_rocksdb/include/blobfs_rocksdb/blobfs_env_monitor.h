#ifndef NOFDB_STORAGE_BLOBFS_ROCKSDB_BLOBFS_ENV_MONITOR_H
#define NOFDB_STORAGE_BLOBFS_ROCKSDB_BLOBFS_ENV_MONITOR_H

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace blobfs_rocksdb {

enum class BlobfsEnvOperation : std::size_t {
  kNewSequentialFile = 0,
  kNewRandomAccessFile,
  kNewWritableFile,
  kNewDirectory,
  kFileExists,
  kGetFileSize,
  kRenameFile,
  kDeleteFile,
  kLinkFile,
  kGetChildren,
  kCreateDir,
  kCreateDirIfMissing,
  kDeleteDir,
  kGetFileModificationTime,
  kLockFile,
  kUnlockFile,
  kNewLogger,
  kSequentialRead,
  kSequentialSkip,
  kRandomRead,
  kRandomMultiRead,
  kRandomPrefetch,
  kWritableAppend,
  kWritablePositionedAppend,
  kWritableTruncate,
  kWritableClose,
  kWritableFlush,
  kWritableSync,
  kWritableFsync,
  kWritableRangeSync,
  kWritableAllocate,
  kDirectoryFsync,
  kCount,
};

const char* BlobfsEnvOperationName(BlobfsEnvOperation operation);

enum class BlobfsEnvFileType : std::size_t {
  kWal = 0,
  kSst,
  kManifest,
  kCurrent,
  kOptions,
  kInfoLog,
  kLock,
  kIdentity,
  kDirectoryMeta,
  kUnknown,
  kCount,
};

const char* BlobfsEnvFileTypeName(BlobfsEnvFileType file_type);
BlobfsEnvFileType ClassifyBlobfsEnvFileType(
    const std::string& path, bool directory_operation = false);

struct BlobfsEnvOperationSnapshot {
  BlobfsEnvOperation operation = BlobfsEnvOperation::kCount;
  std::string name;
  std::uint64_t ops = 0;
  std::uint64_t failed_ops = 0;
  std::uint64_t bytes = 0;
  std::uint64_t total_latency_ns = 0;
  std::uint64_t min_ns = 0;
  std::uint64_t max_ns = 0;
  std::vector<std::uint64_t> bucket_upper_bounds_ns;
  std::vector<std::uint64_t> counts;
};

struct BlobfsEnvFileTypeOperationSnapshot {
  BlobfsEnvFileType file_type = BlobfsEnvFileType::kUnknown;
  std::string file_type_name;
  BlobfsEnvOperation operation = BlobfsEnvOperation::kCount;
  std::string operation_name;
  std::uint64_t ops = 0;
  std::uint64_t failed_ops = 0;
  std::uint64_t bytes = 0;
  std::uint64_t total_latency_ns = 0;
  std::uint64_t min_ns = 0;
  std::uint64_t max_ns = 0;
  std::vector<std::uint64_t> bucket_upper_bounds_ns;
  std::vector<std::uint64_t> counts;
};

struct BlobfsEnvMonitorSnapshot {
  bool enabled = false;
  std::uint64_t ticks_hz = 1000000000ULL;
  std::vector<BlobfsEnvOperationSnapshot> operations;
  std::vector<BlobfsEnvFileTypeOperationSnapshot> file_type_operations;
};

class BlobfsEnvLatencyMonitor {
 public:
  static constexpr std::size_t kBucketCount = 24;

  BlobfsEnvLatencyMonitor();

  void Reset();
  void Record(BlobfsEnvOperation operation, std::uint64_t latency_ns,
              std::uint64_t bytes, bool ok);
  void Record(BlobfsEnvOperation operation, BlobfsEnvFileType file_type,
              std::uint64_t latency_ns, std::uint64_t bytes, bool ok);
  BlobfsEnvMonitorSnapshot Snapshot() const;

 private:
  static constexpr std::size_t kOperationCount =
      static_cast<std::size_t>(BlobfsEnvOperation::kCount);
  static constexpr std::size_t kFileTypeCount =
      static_cast<std::size_t>(BlobfsEnvFileType::kCount);

  struct OperationCounters {
    std::atomic<std::uint64_t> ops{0};
    std::atomic<std::uint64_t> failed_ops{0};
    std::atomic<std::uint64_t> bytes{0};
    std::atomic<std::uint64_t> total_latency_ns{0};
    std::atomic<std::uint64_t> min_ns{0};
    std::atomic<std::uint64_t> max_ns{0};
    std::array<std::atomic<std::uint64_t>, kBucketCount> buckets;

    OperationCounters();
    void Reset();
  };

  static const std::array<std::uint64_t, kBucketCount>& BucketUpperBoundsNs();
  static std::size_t BucketIndex(std::uint64_t latency_ns);
  static void UpdateMax(std::atomic<std::uint64_t>* target,
                        std::uint64_t value);
  static void UpdateMin(std::atomic<std::uint64_t>* target,
                        std::uint64_t value);
  static BlobfsEnvOperationSnapshot SnapshotOperation(
      BlobfsEnvOperation operation, const OperationCounters& counters);
  static BlobfsEnvFileTypeOperationSnapshot SnapshotFileTypeOperation(
      BlobfsEnvFileType file_type, BlobfsEnvOperation operation,
      const OperationCounters& counters);

  std::array<OperationCounters, kOperationCount> operations_;
  std::array<std::array<OperationCounters, kOperationCount>, kFileTypeCount>
      file_type_operations_;
};

}  // namespace blobfs_rocksdb

#endif  // NOFDB_STORAGE_BLOBFS_ROCKSDB_BLOBFS_ENV_MONITOR_H
