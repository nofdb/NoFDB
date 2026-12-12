#ifndef NOFDB_STORAGE_ROCKSDB_ENV_MONITOR_ENV_LATENCY_MONITOR_H
#define NOFDB_STORAGE_ROCKSDB_ENV_MONITOR_ENV_LATENCY_MONITOR_H

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace rocksdb_env_monitor {

enum class EnvOperation : std::size_t {
  kNewSequentialFile = 0,
  kNewRandomAccessFile,
  kNewWritableFile,
  kReopenWritableFile,
  kReuseWritableFile,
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

const char* EnvOperationName(EnvOperation operation);

enum class EnvFileType : std::size_t {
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

const char* EnvFileTypeName(EnvFileType file_type);
EnvFileType ClassifyEnvFileType(const std::string& path,
                                bool directory_operation = false);

struct EnvOperationSnapshot {
  EnvOperation operation = EnvOperation::kCount;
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

struct EnvFileTypeOperationSnapshot {
  EnvFileType file_type = EnvFileType::kUnknown;
  std::string file_type_name;
  EnvOperation operation = EnvOperation::kCount;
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

struct EnvMonitorSnapshot {
  bool enabled = false;
  std::uint64_t ticks_hz = 1000000000ULL;
  std::vector<EnvOperationSnapshot> operations;
  std::vector<EnvFileTypeOperationSnapshot> file_type_operations;
};

class EnvLatencyMonitor {
 public:
  static constexpr std::size_t kBucketCount = 24;

  EnvLatencyMonitor();

  void Reset();
  void Record(EnvOperation operation, std::uint64_t latency_ns,
              std::uint64_t bytes, bool ok);
  void Record(EnvOperation operation, EnvFileType file_type,
              std::uint64_t latency_ns, std::uint64_t bytes, bool ok);
  EnvMonitorSnapshot Snapshot() const;

 private:
  static constexpr std::size_t kOperationCount =
      static_cast<std::size_t>(EnvOperation::kCount);
  static constexpr std::size_t kFileTypeCount =
      static_cast<std::size_t>(EnvFileType::kCount);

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

  static EnvOperationSnapshot SnapshotOperation(EnvOperation operation,
                                                const OperationCounters& counters);
  static EnvFileTypeOperationSnapshot SnapshotFileTypeOperation(
      EnvFileType file_type, EnvOperation operation,
      const OperationCounters& counters);

  std::array<OperationCounters, kOperationCount> operations_;
  std::array<std::array<OperationCounters, kOperationCount>, kFileTypeCount>
      file_type_operations_;
};

bool WriteEnvMonitorJson(const EnvMonitorSnapshot& snapshot,
                         const std::string& output_path,
                         std::string* error_message);

}  // namespace rocksdb_env_monitor

#endif  // NOFDB_STORAGE_ROCKSDB_ENV_MONITOR_ENV_LATENCY_MONITOR_H
