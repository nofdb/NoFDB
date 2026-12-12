#include "blobfs_rocksdb/blobfs_env_monitor.h"

#include <algorithm>
#include <limits>
#include <string>
#include <utility>

namespace blobfs_rocksdb {
namespace {

constexpr std::array<const char*, static_cast<std::size_t>(
                                      BlobfsEnvOperation::kCount)>
    kOperationNames = {
        "env_new_sequential_file",
        "env_new_random_access_file",
        "env_new_writable_file",
        "env_new_directory",
        "env_file_exists",
        "env_get_file_size",
        "env_rename_file",
        "env_delete_file",
        "env_link_file",
        "env_get_children",
        "env_create_dir",
        "env_create_dir_if_missing",
        "env_delete_dir",
        "env_get_file_modification_time",
        "env_lock_file",
        "env_unlock_file",
        "env_new_logger",
        "sequential_read",
        "sequential_skip",
        "random_read",
        "random_multiread",
        "random_prefetch",
        "writable_append",
        "writable_positioned_append",
        "writable_truncate",
        "writable_close",
        "writable_flush",
        "writable_sync",
        "writable_fsync",
        "writable_range_sync",
        "writable_allocate",
        "directory_fsync",
};

constexpr std::array<std::uint64_t, BlobfsEnvLatencyMonitor::kBucketCount>
    kBucketUpperBoundsNs = {
        100ULL,
        250ULL,
        500ULL,
        1000ULL,
        2000ULL,
        4000ULL,
        8000ULL,
        16000ULL,
        32000ULL,
        64000ULL,
        128000ULL,
        256000ULL,
        512000ULL,
        1000000ULL,
        2000000ULL,
        4000000ULL,
        8000000ULL,
        16000000ULL,
        32000000ULL,
        64000000ULL,
        128000000ULL,
        256000000ULL,
        512000000ULL,
        std::numeric_limits<std::uint64_t>::max(),
};

constexpr std::array<const char*, static_cast<std::size_t>(
                                      BlobfsEnvFileType::kCount)>
    kFileTypeNames = {
        "wal",
        "sst",
        "manifest",
        "current",
        "options",
        "info_log",
        "lock",
        "identity",
        "directory_meta",
        "unknown",
};

bool EndsWith(const std::string& value, const std::string& suffix) {
  return value.size() >= suffix.size() &&
         value.compare(value.size() - suffix.size(), suffix.size(), suffix) == 0;
}

bool StartsWith(const std::string& value, const std::string& prefix) {
  return value.size() >= prefix.size() &&
         value.compare(0, prefix.size(), prefix) == 0;
}

std::string BaseName(const std::string& path) {
  const auto pos = path.find_last_of("/\\");
  if (pos == std::string::npos) {
    return path;
  }
  return path.substr(pos + 1);
}

}  // namespace

const char* BlobfsEnvOperationName(BlobfsEnvOperation operation) {
  const auto index = static_cast<std::size_t>(operation);
  if (index >= kOperationNames.size()) {
    return "unknown";
  }
  return kOperationNames[index];
}

const char* BlobfsEnvFileTypeName(BlobfsEnvFileType file_type) {
  const auto index = static_cast<std::size_t>(file_type);
  if (index >= kFileTypeNames.size()) {
    return "unknown";
  }
  return kFileTypeNames[index];
}

BlobfsEnvFileType ClassifyBlobfsEnvFileType(const std::string& path,
                                            bool directory_operation) {
  if (directory_operation) {
    return BlobfsEnvFileType::kDirectoryMeta;
  }
  const auto name = BaseName(path);
  if (name.empty()) {
    return BlobfsEnvFileType::kUnknown;
  }
  if (EndsWith(name, ".log")) {
    return BlobfsEnvFileType::kWal;
  }
  if (EndsWith(name, ".sst")) {
    return BlobfsEnvFileType::kSst;
  }
  if (StartsWith(name, "MANIFEST")) {
    return BlobfsEnvFileType::kManifest;
  }
  if (name == "CURRENT") {
    return BlobfsEnvFileType::kCurrent;
  }
  if (StartsWith(name, "OPTIONS")) {
    return BlobfsEnvFileType::kOptions;
  }
  if (name == "LOG" || StartsWith(name, "LOG.")) {
    return BlobfsEnvFileType::kInfoLog;
  }
  if (name == "LOCK") {
    return BlobfsEnvFileType::kLock;
  }
  if (name == "IDENTITY") {
    return BlobfsEnvFileType::kIdentity;
  }
  return BlobfsEnvFileType::kUnknown;
}

BlobfsEnvLatencyMonitor::OperationCounters::OperationCounters() {
  Reset();
}

void BlobfsEnvLatencyMonitor::OperationCounters::Reset() {
  ops.store(0, std::memory_order_relaxed);
  failed_ops.store(0, std::memory_order_relaxed);
  bytes.store(0, std::memory_order_relaxed);
  total_latency_ns.store(0, std::memory_order_relaxed);
  min_ns.store(std::numeric_limits<std::uint64_t>::max(),
               std::memory_order_relaxed);
  max_ns.store(0, std::memory_order_relaxed);
  for (auto& bucket : buckets) {
    bucket.store(0, std::memory_order_relaxed);
  }
}

BlobfsEnvLatencyMonitor::BlobfsEnvLatencyMonitor() = default;

void BlobfsEnvLatencyMonitor::Reset() {
  for (auto& operation : operations_) {
    operation.Reset();
  }
  for (auto& file_type_operations : file_type_operations_) {
    for (auto& operation : file_type_operations) {
      operation.Reset();
    }
  }
}

void BlobfsEnvLatencyMonitor::Record(BlobfsEnvOperation operation,
                                     std::uint64_t latency_ns,
                                     std::uint64_t bytes, bool ok) {
  Record(operation, BlobfsEnvFileType::kUnknown, latency_ns, bytes, ok);
}

void BlobfsEnvLatencyMonitor::Record(BlobfsEnvOperation operation,
                                     BlobfsEnvFileType file_type,
                                     std::uint64_t latency_ns,
                                     std::uint64_t bytes, bool ok) {
  const auto index = static_cast<std::size_t>(operation);
  if (index >= operations_.size()) {
    return;
  }
  auto& counters = operations_[index];
  counters.ops.fetch_add(1, std::memory_order_relaxed);
  if (!ok) {
    counters.failed_ops.fetch_add(1, std::memory_order_relaxed);
  }
  counters.bytes.fetch_add(bytes, std::memory_order_relaxed);
  counters.total_latency_ns.fetch_add(latency_ns, std::memory_order_relaxed);
  UpdateMin(&counters.min_ns, latency_ns);
  UpdateMax(&counters.max_ns, latency_ns);
  counters.buckets[BucketIndex(latency_ns)].fetch_add(1,
                                                      std::memory_order_relaxed);

  const auto file_type_index = static_cast<std::size_t>(file_type);
  if (file_type_index >= file_type_operations_.size()) {
    return;
  }
  auto& typed_counters = file_type_operations_[file_type_index][index];
  typed_counters.ops.fetch_add(1, std::memory_order_relaxed);
  if (!ok) {
    typed_counters.failed_ops.fetch_add(1, std::memory_order_relaxed);
  }
  typed_counters.bytes.fetch_add(bytes, std::memory_order_relaxed);
  typed_counters.total_latency_ns.fetch_add(latency_ns,
                                            std::memory_order_relaxed);
  UpdateMin(&typed_counters.min_ns, latency_ns);
  UpdateMax(&typed_counters.max_ns, latency_ns);
  typed_counters.buckets[BucketIndex(latency_ns)].fetch_add(
      1, std::memory_order_relaxed);
}

BlobfsEnvMonitorSnapshot BlobfsEnvLatencyMonitor::Snapshot() const {
  BlobfsEnvMonitorSnapshot snapshot;
  snapshot.enabled = true;
  snapshot.operations.reserve(operations_.size());

  for (std::size_t index = 0; index < operations_.size(); ++index) {
    snapshot.operations.push_back(SnapshotOperation(
        static_cast<BlobfsEnvOperation>(index), operations_[index]));
  }
  for (std::size_t file_type_index = 0;
       file_type_index < file_type_operations_.size(); ++file_type_index) {
    for (std::size_t operation_index = 0; operation_index < kOperationCount;
         ++operation_index) {
      auto op = SnapshotFileTypeOperation(
          static_cast<BlobfsEnvFileType>(file_type_index),
          static_cast<BlobfsEnvOperation>(operation_index),
          file_type_operations_[file_type_index][operation_index]);
      if (op.ops != 0 || op.failed_ops != 0 || op.bytes != 0) {
        snapshot.file_type_operations.push_back(std::move(op));
      }
    }
  }
  return snapshot;
}

BlobfsEnvOperationSnapshot BlobfsEnvLatencyMonitor::SnapshotOperation(
    BlobfsEnvOperation operation, const OperationCounters& counters) {
  BlobfsEnvOperationSnapshot op;
  op.operation = operation;
  op.name = BlobfsEnvOperationName(op.operation);
  op.ops = counters.ops.load(std::memory_order_relaxed);
  op.failed_ops = counters.failed_ops.load(std::memory_order_relaxed);
  op.bytes = counters.bytes.load(std::memory_order_relaxed);
  op.total_latency_ns =
      counters.total_latency_ns.load(std::memory_order_relaxed);
  const auto min_ns = counters.min_ns.load(std::memory_order_relaxed);
  op.min_ns =
      (op.ops == 0 || min_ns == std::numeric_limits<std::uint64_t>::max())
          ? 0
          : min_ns;
  op.max_ns = counters.max_ns.load(std::memory_order_relaxed);
  const auto& bounds = BucketUpperBoundsNs();
  op.bucket_upper_bounds_ns.assign(bounds.begin(), bounds.end());
  op.counts.reserve(counters.buckets.size());
  for (const auto& bucket : counters.buckets) {
    op.counts.push_back(bucket.load(std::memory_order_relaxed));
  }
  return op;
}

BlobfsEnvFileTypeOperationSnapshot
BlobfsEnvLatencyMonitor::SnapshotFileTypeOperation(
    BlobfsEnvFileType file_type, BlobfsEnvOperation operation,
    const OperationCounters& counters) {
  BlobfsEnvFileTypeOperationSnapshot op;
  op.file_type = file_type;
  op.file_type_name = BlobfsEnvFileTypeName(file_type);
  op.operation = operation;
  op.operation_name = BlobfsEnvOperationName(operation);
  op.ops = counters.ops.load(std::memory_order_relaxed);
  op.failed_ops = counters.failed_ops.load(std::memory_order_relaxed);
  op.bytes = counters.bytes.load(std::memory_order_relaxed);
  op.total_latency_ns =
      counters.total_latency_ns.load(std::memory_order_relaxed);
  const auto min_ns = counters.min_ns.load(std::memory_order_relaxed);
  op.min_ns =
      (op.ops == 0 || min_ns == std::numeric_limits<std::uint64_t>::max())
          ? 0
          : min_ns;
  op.max_ns = counters.max_ns.load(std::memory_order_relaxed);
  const auto& bounds = BucketUpperBoundsNs();
  op.bucket_upper_bounds_ns.assign(bounds.begin(), bounds.end());
  op.counts.reserve(counters.buckets.size());
  for (const auto& bucket : counters.buckets) {
    op.counts.push_back(bucket.load(std::memory_order_relaxed));
  }
  return op;
}

const std::array<std::uint64_t, BlobfsEnvLatencyMonitor::kBucketCount>&
BlobfsEnvLatencyMonitor::BucketUpperBoundsNs() {
  return kBucketUpperBoundsNs;
}

std::size_t BlobfsEnvLatencyMonitor::BucketIndex(std::uint64_t latency_ns) {
  const auto& bounds = BucketUpperBoundsNs();
  auto iter = std::lower_bound(bounds.begin(), bounds.end(), latency_ns);
  if (iter == bounds.end()) {
    return bounds.size() - 1;
  }
  return static_cast<std::size_t>(iter - bounds.begin());
}

void BlobfsEnvLatencyMonitor::UpdateMax(std::atomic<std::uint64_t>* target,
                                        std::uint64_t value) {
  auto current = target->load(std::memory_order_relaxed);
  while (current < value &&
         !target->compare_exchange_weak(current, value,
                                        std::memory_order_relaxed,
                                        std::memory_order_relaxed)) {
  }
}

void BlobfsEnvLatencyMonitor::UpdateMin(std::atomic<std::uint64_t>* target,
                                        std::uint64_t value) {
  auto current = target->load(std::memory_order_relaxed);
  while (current > value &&
         !target->compare_exchange_weak(current, value,
                                        std::memory_order_relaxed,
                                        std::memory_order_relaxed)) {
  }
}

}  // namespace blobfs_rocksdb
