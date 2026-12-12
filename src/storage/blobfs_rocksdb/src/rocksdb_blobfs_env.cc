#include "blobfs_rocksdb/rocksdb_blobfs_env.h"

#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <utility>
#include <vector>

#include "blobfs_rocksdb/blobfs_instrumented_env.h"
#include "replicated_bdev/spdk/replicated_bdev.h"
#include "spdk/blobfs.h"

namespace rocksdb {

Env* NewSpdkEnv(Env* base_env, const std::string& dir,
                const std::string& conf, const std::string& bdev,
                std::uint64_t cache_size_in_mb,
                bool enable_read_storage_probe);

}  // namespace rocksdb

namespace blobfs_rocksdb {
namespace {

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

void WriteStringArray(std::ostream& out,
                      const std::vector<std::string>& values) {
  out << "[";
  for (std::size_t i = 0; i < values.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    out << "\"" << EscapeJson(values[i]) << "\"";
  }
  out << "]";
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

void WriteHistogram(std::ostream& out, const char* name,
                    const replicated_bdev::LatencyHistogramSnapshot& histogram) {
  out << "\"" << name << "\":{";
  out << "\"bucket_upper_bounds_ns\":";
  WriteUint64Array(out, histogram.bucket_upper_bounds_ns);
  out << ",\"counts\":";
  WriteUint64Array(out, histogram.counts);
  out << ",\"total_count\":" << histogram.total_count;
  out << ",\"min_ns\":" << histogram.min_ns;
  out << ",\"max_ns\":" << histogram.max_ns;
  out << "}";
}

void WriteOperation(std::ostream& out,
                    const replicated_bdev::MonitorOperationSnapshot& op) {
  out << "{";
  out << "\"op\":\"" << replicated_bdev::OperationKindName(op.operation) << "\"";
  out << ",\"parent_ops\":" << op.parent_ops;
  out << ",\"parent_failed_ops\":" << op.parent_failed_ops;
  out << ",\"user_bytes\":" << op.user_bytes;
  out << ",\"replicated_bytes\":" << op.replicated_bytes;
  out << ",";
  WriteHistogram(out, "parent_latency", op.parent_latency);
  out << ",";
  WriteHistogram(out, "critical_child_latency", op.critical_child_latency);
  out << ",";
  WriteHistogram(out, "replicated_overhead_latency",
                 op.replicated_overhead_latency);
  out << ",";
  WriteHistogram(out, "pre_child_latency", op.pre_child_latency);
  out << ",";
  WriteHistogram(out, "post_child_latency", op.post_child_latency);
  out << ",";
  WriteHistogram(out, "fanout_spread_latency", op.fanout_spread_latency);
  out << "}";
}

void WriteReplicaOperation(
    std::ostream& out,
    const replicated_bdev::MonitorReplicaOperationSnapshot& replica) {
  out << "{";
  out << "\"op\":\"" << replicated_bdev::OperationKindName(replica.operation)
      << "\"";
  out << ",\"replica_index\":" << replica.replica_index;
  out << ",\"child_ops\":" << replica.child_ops;
  out << ",\"child_bytes\":" << replica.child_bytes;
  out << ",\"child_submit_failures\":" << replica.child_submit_failures;
  out << ",\"child_completion_failures\":"
      << replica.child_completion_failures;
  out << ",\"read_selected_count\":" << replica.read_selected_count;
  out << ",\"read_retry_count\":" << replica.read_retry_count;
  out << ",";
  WriteHistogram(out, "child_latency", replica.child_latency);
  out << "}";
}

void WriteBlobfsEnvOperation(
    std::ostream& out,
    const BlobfsEnvOperationSnapshot& op) {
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

void WriteBlobfsEnvFileTypeOperation(
    std::ostream& out,
    const BlobfsEnvFileTypeOperationSnapshot& op) {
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

void WriteBlobfsEnvMonitor(
    std::ostream& out,
    const BlobfsEnvMonitorSnapshot& snapshot) {
  out << "{";
  out << "\"enabled\":" << (snapshot.enabled ? "true" : "false");
  out << ",\"ticks_hz\":" << snapshot.ticks_hz;
  out << ",\"operations\":[";
  for (std::size_t i = 0; i < snapshot.operations.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    WriteBlobfsEnvOperation(out, snapshot.operations[i]);
  }
  out << "],\"file_type_operations\":[";
  for (std::size_t i = 0; i < snapshot.file_type_operations.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    WriteBlobfsEnvFileTypeOperation(out, snapshot.file_type_operations[i]);
  }
  out << "]}";
}

void WriteBlobfsSyncMonitor(std::ostream& out) {
  const auto count = spdk_blobfs_sync_monitor_get_stat_count();
  std::vector<spdk_blobfs_sync_monitor_stat> stats(count);
  spdk_blobfs_sync_monitor_get_stats(stats.data(), stats.size());

  out << "{";
  out << "\"enabled\":true";
  out << ",\"ticks_hz\":" << spdk_blobfs_sync_monitor_get_ticks_hz();
  out << ",\"operations\":[";
  for (std::size_t i = 0; i < stats.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    const auto& stat = stats[i];
    out << "{";
    out << "\"op\":\"" << EscapeJson(stat.name == nullptr ? "" : stat.name)
        << "\"";
    out << ",\"ops\":" << stat.ops;
    out << ",\"failed_ops\":" << stat.failed_ops;
    out << ",\"bytes\":" << stat.bytes;
    out << ",\"total_ticks\":" << stat.total_ticks;
    out << ",\"min_ticks\":" << stat.min_ticks;
    out << ",\"max_ticks\":" << stat.max_ticks;
    out << "}";
  }
  out << "]}";
}

void WriteTraceSnapshot(
    std::ostream& out,
    const replicated_bdev::PerRequestTraceSnapshot& snapshot) {
  out << "{";
  out << "\"enabled\":" << (snapshot.enabled ? "true" : "false");
  out << ",\"sample_rate\":" << snapshot.sample_rate;
  out << ",\"max_events\":" << snapshot.max_events;
  out << ",\"dropped_events\":" << snapshot.dropped_events;
  out << ",\"next_trace_id\":" << snapshot.next_trace_id;
  out << ",\"ticks_hz\":" << snapshot.ticks_hz;
  out << ",\"external_context_set_count\":"
      << snapshot.external_context_set_count;
  out << ",\"external_context_thread_hit_count\":"
      << snapshot.external_context_thread_hit_count;
  out << ",\"external_context_process_hit_count\":"
      << snapshot.external_context_process_hit_count;
  out << ",\"external_context_empty_count\":"
      << snapshot.external_context_empty_count;
  out << ",\"external_context_process_fallback_enabled\":"
      << (snapshot.external_context_process_fallback_enabled ? "true"
                                                             : "false");
  out << ",\"events\":[";
  for (std::size_t i = 0; i < snapshot.events.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    const auto& event = snapshot.events[i];
    out << "{";
    out << "\"trace_id\":" << event.trace_id;
    out << ",\"request_op_id\":" << event.request_op_id;
    out << ",\"request_trace_id\":\"" << EscapeJson(event.request_trace_id)
        << "\"";
    out << ",\"attribution_source\":\""
        << replicated_bdev::ExternalRequestTraceSourceName(
               event.attribution_source)
        << "\"";
    out << ",\"event\":\""
        << replicated_bdev::TraceEventKindName(event.event) << "\"";
    out << ",\"op\":\""
        << replicated_bdev::OperationKindName(event.operation) << "\"";
    out << ",\"offset_blocks\":" << event.offset_blocks;
    out << ",\"num_blocks\":" << event.num_blocks;
    out << ",\"bytes\":" << event.bytes;
    out << ",\"replica_index\":" << event.replica_index;
    out << ",\"bdev\":\"" << EscapeJson(event.bdev_name) << "\"";
    out << ",\"success\":" << (event.success ? "true" : "false");
    out << ",\"rc\":" << event.rc;
    out << ",\"tsc\":" << event.tsc;
    out << "}";
  }
  out << "]}";
}

bool WriteMonitorSnapshot(
    const std::string& path,
    const replicated_bdev::ReplicatedBdevMonitorSnapshot& snapshot,
    const BlobfsEnvMonitorSnapshot* blobfs_env_snapshot,
    std::string* error_message) {
  std::ofstream out(path);
  if (!out) {
    if (error_message != nullptr) {
      *error_message = "cannot open monitor output path: " + path;
    }
    return false;
  }

  out << "{";
  out << "\"attribution_enabled\":"
      << (snapshot.attribution_enabled ? "true" : "false");
  out << ",\"trace_enabled\":" << (snapshot.trace_enabled ? "true" : "false");
  out << ",\"trace_sample_rate\":" << snapshot.trace_sample_rate;
  out << ",\"trace_max_events\":" << snapshot.trace_max_events;
  out << ",\"trace_dropped_events\":" << snapshot.trace_dropped_events;
  out << ",\"trace_event_count\":" << snapshot.trace_event_count;
  out << ",\"ticks_hz\":" << snapshot.ticks_hz;
  out << ",\"replica_count\":" << snapshot.replica_count;
  out << ",\"replica_bdev_names\":";
  WriteStringArray(out, snapshot.replica_bdev_names);
  out << ",\"operations\":[";
  for (std::size_t i = 0; i < snapshot.operations.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    WriteOperation(out, snapshot.operations[i]);
  }
  out << "],\"replica_operations\":[";
  for (std::size_t i = 0; i < snapshot.replica_operations.size(); ++i) {
    if (i != 0) {
      out << ",";
    }
    WriteReplicaOperation(out, snapshot.replica_operations[i]);
  }
  out << "]";
  if (blobfs_env_snapshot != nullptr) {
    out << ",\"blobfs_env_monitor\":";
    WriteBlobfsEnvMonitor(out, *blobfs_env_snapshot);
  }
  out << ",\"blobfs_sync_monitor\":";
  WriteBlobfsSyncMonitor(out);
  out << "}";
  out << std::endl;
  return true;
}

}  // namespace

BlobfsEnvHandle::BlobfsEnvHandle(BlobfsEnvConfig config)
    : config_(std::move(config)) {
  if (config_.db_directory.empty()) {
    throw std::invalid_argument("BlobFS RocksDB directory must not be empty");
  }
  if (config_.spdk_json_config.empty()) {
    throw std::invalid_argument("BlobFS SPDK JSON config must not be empty");
  }
  if (config_.blobfs_bdev_name.empty()) {
    throw std::invalid_argument("BlobFS bdev name must not be empty");
  }

  std::unique_ptr<rocksdb::Env> spdk_env(
      rocksdb::NewSpdkEnv(rocksdb::Env::Default(),
                          config_.db_directory,
                          config_.spdk_json_config,
                          config_.blobfs_bdev_name,
                          config_.cache_size_mb,
                          config_.enable_sst_read_storage_probe));
  if (spdk_env == nullptr) {
    throw std::runtime_error("failed to create SPDK BlobFS RocksDB Env");
  }
  if (config_.enable_env_latency_monitor) {
    env_latency_monitor_ = std::make_shared<BlobfsEnvLatencyMonitor>();
    env_ = NewInstrumentedBlobfsEnv(std::move(spdk_env), env_latency_monitor_);
  } else {
    env_ = std::move(spdk_env);
  }
}

BlobfsEnvHandle::~BlobfsEnvHandle() = default;

bool BlobfsEnvHandle::HasMonitor() const {
  return HasReplicatedBdevMonitor() || HasEnvLatencyMonitor();
}

bool BlobfsEnvHandle::HasReplicatedBdevMonitor() const {
  return !config_.monitor_bdev_name.empty();
}

bool BlobfsEnvHandle::HasEnvLatencyMonitor() const {
  return env_latency_monitor_ != nullptr;
}

bool BlobfsEnvHandle::ResetMonitor(std::string* error_message) const {
  if (HasEnvLatencyMonitor()) {
    env_latency_monitor_->Reset();
  }
  spdk_blobfs_sync_monitor_reset();
  if (!HasReplicatedBdevMonitor()) {
    return true;
  }
  const auto status =
      replicated_bdev::ResetSpdkReplicatedBdevMonitor(config_.monitor_bdev_name);
  if (status.ok()) {
    return true;
  }
  if (error_message != nullptr) {
    *error_message = status.message();
  }
  return false;
}

bool BlobfsEnvHandle::ResetTrace(std::string* error_message) const {
  if (!HasReplicatedBdevMonitor()) {
    return true;
  }
  const auto status =
      replicated_bdev::ResetSpdkReplicatedBdevTrace(config_.monitor_bdev_name);
  if (status.ok()) {
    return true;
  }
  if (error_message != nullptr) {
    *error_message = status.message();
  }
  return false;
}

bool BlobfsEnvHandle::ExportMonitorJson(const std::string& output_path,
                                        std::string* error_message) const {
  if (!HasMonitor() || output_path.empty()) {
    return true;
  }

  replicated_bdev::ReplicatedBdevMonitorSnapshot snapshot;
  if (HasReplicatedBdevMonitor()) {
    const auto status = replicated_bdev::GetSpdkReplicatedBdevMonitor(
        config_.monitor_bdev_name, &snapshot);
    if (!status.ok()) {
      if (error_message != nullptr) {
        *error_message = status.message();
      }
      return false;
    }
  }
  BlobfsEnvMonitorSnapshot env_snapshot;
  const BlobfsEnvMonitorSnapshot* env_snapshot_ptr = nullptr;
  if (HasEnvLatencyMonitor()) {
    env_snapshot = env_latency_monitor_->Snapshot();
    env_snapshot_ptr = &env_snapshot;
  }
  return WriteMonitorSnapshot(output_path, snapshot, env_snapshot_ptr,
                              error_message);
}

bool BlobfsEnvHandle::ExportTraceJson(const std::string& output_path,
                                      std::string* error_message) const {
  if (!HasReplicatedBdevMonitor() || output_path.empty()) {
    return true;
  }

  replicated_bdev::PerRequestTraceSnapshot snapshot;
  const auto status = replicated_bdev::GetSpdkReplicatedBdevTrace(
      config_.monitor_bdev_name, &snapshot);
  if (!status.ok()) {
    if (error_message != nullptr) {
      *error_message = status.message();
    }
    return false;
  }

  std::ofstream out(output_path);
  if (!out) {
    if (error_message != nullptr) {
      *error_message = "cannot open trace output path: " + output_path;
    }
    return false;
  }
  WriteTraceSnapshot(out, snapshot);
  out << std::endl;
  return true;
}

}  // namespace blobfs_rocksdb
