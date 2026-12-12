#include "rocksdb_env_monitor/env_latency_monitor.h"

#include <algorithm>
#include <fstream>
#include <limits>
#include <sstream>
#include <string>
#include <utility>

namespace rocksdb_env_monitor {
namespace {

constexpr std::array<const char*, static_cast<std::size_t>(EnvOperation::kCount)>
    kOperationNames = {
        "new_sequential_file",
        "new_random_access_file",
        "new_writable_file",
        "reopen_writable_file",
        "reuse_writable_file",
        "new_directory",
        "file_exists",
        "get_file_size",
        "rename_file",
        "delete_file",
        "link_file",
        "get_children",
        "create_dir",
        "create_dir_if_missing",
        "delete_dir",
        "get_file_modification_time",
        "lock_file",
        "unlock_file",
        "sequential_read",
        "sequential_skip",
        "random_read",
        "random_multi_read",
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

constexpr std::array<const char*, static_cast<std::size_t>(EnvFileType::kCount)>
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

std::string EscapeJson(const std::string& value) {
  std::ostringstream out;
  for (char ch : value) {
    switch (ch) {
      case '\\':
        out << "\\\\";
        break;
      case '"':
        out << "\\\"";
        break;
      case '\n':
        out << "\\n";
        break;
      case '\r':
        out << "\\r";
        break;
      case '\t':
        out << "\\t";
        break;
      default:
        out << ch;
        break;
    }
  }
  return out.str();
}

void WriteUint64Array(std::ostream& out,
                      const std::vector<std::uint64_t>& values) {
  out << "[";
  for (std::size_t i = 0; i < values.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    out << values[i];
  }
  out << "]";
}

void WriteOperation(std::ostream& out, const EnvOperationSnapshot& op) {
  out << "{";
  out << "\"op\":\"" << EscapeJson(op.name) << "\"";
  out << ",\"ops\":" << op.ops;
  out << ",\"failed_ops\":" << op.failed_ops;
  out << ",\"bytes\":" << op.bytes;
  out << ",\"total_latency_ns\":" << op.total_latency_ns;
  out << ",\"min_ns\":" << op.min_ns;
  out << ",\"max_ns\":" << op.max_ns;
  out << ",\"histogram\":{";
  out << "\"bucket_upper_bounds_ns\":";
  WriteUint64Array(out, op.bucket_upper_bounds_ns);
  out << ",\"counts\":";
  WriteUint64Array(out, op.counts);
  out << ",\"total_count\":" << op.ops;
  out << ",\"min_ns\":" << op.min_ns;
  out << ",\"max_ns\":" << op.max_ns;
  out << "}}";
}

void WriteFileTypeOperation(std::ostream& out,
                            const EnvFileTypeOperationSnapshot& op) {
  out << "{";
  out << "\"file_type\":\"" << EscapeJson(op.file_type_name) << "\"";
  out << ",\"op\":\"" << EscapeJson(op.operation_name) << "\"";
  out << ",\"ops\":" << op.ops;
  out << ",\"failed_ops\":" << op.failed_ops;
  out << ",\"bytes\":" << op.bytes;
  out << ",\"total_latency_ns\":" << op.total_latency_ns;
  out << ",\"min_ns\":" << op.min_ns;
  out << ",\"max_ns\":" << op.max_ns;
  out << ",\"histogram\":{";
  out << "\"bucket_upper_bounds_ns\":";
  WriteUint64Array(out, op.bucket_upper_bounds_ns);
  out << ",\"counts\":";
  WriteUint64Array(out, op.counts);
  out << ",\"total_count\":" << op.ops;
  out << ",\"min_ns\":" << op.min_ns;
  out << ",\"max_ns\":" << op.max_ns;
  out << "}}";
}

}  // namespace

const char* EnvOperationName(EnvOperation operation) {
  const auto index = static_cast<std::size_t>(operation);
  if (index >= kOperationNames.size()) {
    return "unknown";
  }
  return kOperationNames[index];
}

const char* EnvFileTypeName(EnvFileType file_type) {
  const auto index = static_cast<std::size_t>(file_type);
  if (index >= kFileTypeNames.size()) {
    return "unknown";
  }
  return kFileTypeNames[index];
}

EnvFileType ClassifyEnvFileType(const std::string& path,
                                bool directory_operation) {
  if (directory_operation) {
    return EnvFileType::kDirectoryMeta;
  }
  const auto name = BaseName(path);
  if (name.empty()) {
    return EnvFileType::kUnknown;
  }
  if (EndsWith(name, ".log")) {
    return EnvFileType::kWal;
  }
  if (EndsWith(name, ".sst")) {
    return EnvFileType::kSst;
  }
  if (StartsWith(name, "MANIFEST")) {
    return EnvFileType::kManifest;
  }
  if (name == "CURRENT") {
    return EnvFileType::kCurrent;
  }
  if (StartsWith(name, "OPTIONS")) {
    return EnvFileType::kOptions;
  }
  if (name == "LOG" || StartsWith(name, "LOG.")) {
    return EnvFileType::kInfoLog;
  }
  if (name == "LOCK") {
    return EnvFileType::kLock;
  }
  if (name == "IDENTITY") {
    return EnvFileType::kIdentity;
  }
  return EnvFileType::kUnknown;
}

EnvLatencyMonitor::OperationCounters::OperationCounters() {
  Reset();
}

void EnvLatencyMonitor::OperationCounters::Reset() {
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

EnvLatencyMonitor::EnvLatencyMonitor() = default;

void EnvLatencyMonitor::Reset() {
  for (auto& operation : operations_) {
    operation.Reset();
  }
  for (auto& file_type_operations : file_type_operations_) {
    for (auto& operation : file_type_operations) {
      operation.Reset();
    }
  }
}

void EnvLatencyMonitor::Record(EnvOperation operation,
                               std::uint64_t latency_ns,
                               std::uint64_t bytes, bool ok) {
  Record(operation, EnvFileType::kUnknown, latency_ns, bytes, ok);
}

void EnvLatencyMonitor::Record(EnvOperation operation, EnvFileType file_type,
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
  counters.buckets[BucketIndex(latency_ns)].fetch_add(
      1, std::memory_order_relaxed);
  UpdateMin(&counters.min_ns, latency_ns);
  UpdateMax(&counters.max_ns, latency_ns);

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
  typed_counters.buckets[BucketIndex(latency_ns)].fetch_add(
      1, std::memory_order_relaxed);
  UpdateMin(&typed_counters.min_ns, latency_ns);
  UpdateMax(&typed_counters.max_ns, latency_ns);
}

EnvMonitorSnapshot EnvLatencyMonitor::Snapshot() const {
  EnvMonitorSnapshot snapshot;
  snapshot.enabled = true;
  snapshot.operations.reserve(operations_.size());
  for (std::size_t i = 0; i < operations_.size(); ++i) {
    snapshot.operations.push_back(
        SnapshotOperation(static_cast<EnvOperation>(i), operations_[i]));
  }
  for (std::size_t file_type_index = 0;
       file_type_index < file_type_operations_.size(); ++file_type_index) {
    for (std::size_t operation_index = 0; operation_index < kOperationCount;
         ++operation_index) {
      auto op = SnapshotFileTypeOperation(
          static_cast<EnvFileType>(file_type_index),
          static_cast<EnvOperation>(operation_index),
          file_type_operations_[file_type_index][operation_index]);
      if (op.ops != 0 || op.failed_ops != 0 || op.bytes != 0) {
        snapshot.file_type_operations.push_back(std::move(op));
      }
    }
  }
  return snapshot;
}

EnvOperationSnapshot EnvLatencyMonitor::SnapshotOperation(
    EnvOperation operation, const OperationCounters& counters) {
  EnvOperationSnapshot op;
  op.operation = operation;
  op.name = EnvOperationName(op.operation);
  op.ops = counters.ops.load(std::memory_order_relaxed);
  op.failed_ops = counters.failed_ops.load(std::memory_order_relaxed);
  op.bytes = counters.bytes.load(std::memory_order_relaxed);
  op.total_latency_ns =
      counters.total_latency_ns.load(std::memory_order_relaxed);
  op.min_ns = op.ops == 0 ? 0 : counters.min_ns.load(std::memory_order_relaxed);
  op.max_ns = counters.max_ns.load(std::memory_order_relaxed);
  const auto& bounds = BucketUpperBoundsNs();
  op.bucket_upper_bounds_ns.assign(bounds.begin(), bounds.end());
  op.counts.reserve(kBucketCount);
  for (const auto& bucket : counters.buckets) {
    op.counts.push_back(bucket.load(std::memory_order_relaxed));
  }
  return op;
}

EnvFileTypeOperationSnapshot EnvLatencyMonitor::SnapshotFileTypeOperation(
    EnvFileType file_type, EnvOperation operation,
    const OperationCounters& counters) {
  EnvFileTypeOperationSnapshot op;
  op.file_type = file_type;
  op.file_type_name = EnvFileTypeName(file_type);
  op.operation = operation;
  op.operation_name = EnvOperationName(operation);
  op.ops = counters.ops.load(std::memory_order_relaxed);
  op.failed_ops = counters.failed_ops.load(std::memory_order_relaxed);
  op.bytes = counters.bytes.load(std::memory_order_relaxed);
  op.total_latency_ns =
      counters.total_latency_ns.load(std::memory_order_relaxed);
  op.min_ns = op.ops == 0 ? 0 : counters.min_ns.load(std::memory_order_relaxed);
  op.max_ns = counters.max_ns.load(std::memory_order_relaxed);
  const auto& bounds = BucketUpperBoundsNs();
  op.bucket_upper_bounds_ns.assign(bounds.begin(), bounds.end());
  op.counts.reserve(kBucketCount);
  for (const auto& bucket : counters.buckets) {
    op.counts.push_back(bucket.load(std::memory_order_relaxed));
  }
  return op;
}

const std::array<std::uint64_t, EnvLatencyMonitor::kBucketCount>&
EnvLatencyMonitor::BucketUpperBoundsNs() {
  static constexpr std::array<std::uint64_t, kBucketCount> kBounds = {
      1000ULL,       2000ULL,       5000ULL,       10000ULL,
      20000ULL,      50000ULL,      100000ULL,     200000ULL,
      500000ULL,     1000000ULL,    2000000ULL,    5000000ULL,
      10000000ULL,   20000000ULL,   50000000ULL,   100000000ULL,
      200000000ULL,  500000000ULL,  1000000000ULL, 2000000000ULL,
      5000000000ULL, 10000000000ULL, 30000000000ULL,
      std::numeric_limits<std::uint64_t>::max()};
  return kBounds;
}

std::size_t EnvLatencyMonitor::BucketIndex(std::uint64_t latency_ns) {
  const auto& bounds = BucketUpperBoundsNs();
  for (std::size_t i = 0; i < bounds.size(); ++i) {
    if (latency_ns <= bounds[i]) {
      return i;
    }
  }
  return bounds.size() - 1;
}

void EnvLatencyMonitor::UpdateMax(std::atomic<std::uint64_t>* target,
                                  std::uint64_t value) {
  auto current = target->load(std::memory_order_relaxed);
  while (value > current &&
         !target->compare_exchange_weak(current, value,
                                        std::memory_order_relaxed)) {
  }
}

void EnvLatencyMonitor::UpdateMin(std::atomic<std::uint64_t>* target,
                                  std::uint64_t value) {
  auto current = target->load(std::memory_order_relaxed);
  while (value < current &&
         !target->compare_exchange_weak(current, value,
                                        std::memory_order_relaxed)) {
  }
}

bool WriteEnvMonitorJson(const EnvMonitorSnapshot& snapshot,
                         const std::string& output_path,
                         std::string* error_message) {
  std::ofstream out(output_path);
  if (!out) {
    if (error_message != nullptr) {
      *error_message = "cannot open output path: " + output_path;
    }
    return false;
  }
  out << "{";
  out << "\"enabled\":" << (snapshot.enabled ? "true" : "false");
  out << ",\"ticks_hz\":" << snapshot.ticks_hz;
  out << ",\"operations\":[";
  for (std::size_t i = 0; i < snapshot.operations.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    WriteOperation(out, snapshot.operations[i]);
  }
  out << "],\"file_type_operations\":[";
  for (std::size_t i = 0; i < snapshot.file_type_operations.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    WriteFileTypeOperation(out, snapshot.file_type_operations[i]);
  }
  out << "]}";
  out << std::endl;
  return true;
}

}  // namespace rocksdb_env_monitor
