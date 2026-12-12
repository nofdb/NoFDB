#include "nofdb_full_rpc_latency_breakdown.h"

#include <sys/stat.h>
#include <sys/types.h>

#include <cerrno>
#include <chrono>
#include <ctime>
#include <cstring>
#include <fstream>
#include <sstream>
#include <time.h>
#include <utility>

namespace nofdb_rpc {

namespace {

std::string OpName(nofdb::OpType op) {
  switch (op) {
    case nofdb::GET:
      return "get";
    case nofdb::PUT:
      return "put";
    case nofdb::DELETE:
      return "delete";
    default:
      return "unknown";
  }
}

std::string StatusName(const ROCKSDB_NAMESPACE::Status& status) {
  if (status.ok()) {
    return "ok";
  }
  if (status.IsNotFound()) {
    return "not_found";
  }
  if (status.IsBusy()) {
    return "busy";
  }
  if (status.IsInvalidArgument()) {
    return "invalid_argument";
  }
  if (status.IsNotSupported()) {
    return "not_supported";
  }
  return "error";
}

bool EnsureDir(const std::string& path) {
  if (path.empty()) {
    return false;
  }
  if (mkdir(path.c_str(), 0755) == 0 || errno == EEXIST) {
    return true;
  }
  return false;
}

int ReplicaNodeIdOrMinusOne(const NoFReplicaLatencyBreakdown& breakdown,
                            uint32_t index) {
  if (index >= breakdown.replica_count || index >= NOF_SUB_NUM) {
    return -1;
  }
  return static_cast<int>(breakdown.replicas[index].node_id);
}

uint64_t ReplicaDurationUsOrZero(const NoFReplicaLatencyBreakdown& breakdown,
                                 uint32_t index) {
  if (index >= breakdown.replica_count || index >= NOF_SUB_NUM) {
    return 0;
  }
  return breakdown.replicas[index].DurationUs();
}

const char* ReadSourceName(NoFDBRpcReadSource source) {
  switch (source) {
    case NoFDBRpcReadSource::kNone:
      return "none";
    case NoFDBRpcReadSource::kReadKVCache:
      return "read_kv_cache";
    case NoFDBRpcReadSource::kMemtable:
      return "memtable";
    case NoFDBRpcReadSource::kDeletedIndexEntry:
      return "deleted_index_entry";
    case NoFDBRpcReadSource::kValueIO:
      return "value_io";
  }
  return "unknown";
}

}  // namespace

NoFDBFullRpcLatencyBreakdownCollector::
    NoFDBFullRpcLatencyBreakdownCollector(
        NoFDBFullRpcLatencyBreakdownOptions options, uint32_t local_owner_id,
        uint32_t route_owner_id, const std::string& transport)
    : options_(std::move(options)),
      local_owner_id_(local_owner_id),
      route_owner_id_(route_owner_id),
      transport_(transport),
      enabled_(options_.enabled && !options_.export_dir.empty() &&
               options_.sample_count > 0 && options_.sample_rate > 0) {}

NoFDBFullRpcLatencyBreakdownCollector::
    ~NoFDBFullRpcLatencyBreakdownCollector() {
  Flush();
}

uint64_t NoFDBFullRpcLatencyBreakdownCollector::NowNs() {
  return static_cast<uint64_t>(
      std::chrono::duration_cast<std::chrono::nanoseconds>(
          std::chrono::steady_clock::now().time_since_epoch())
          .count());
}

uint64_t NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs() {
  struct timespec ts;
  if (clock_gettime(CLOCK_REALTIME, &ts) == 0) {
    return static_cast<uint64_t>(ts.tv_sec) * 1000000000ULL +
           static_cast<uint64_t>(ts.tv_nsec);
  }
  return 0;
}

uint64_t NoFDBFullRpcLatencyBreakdownCollector::StableKeyHash(
    const ROCKSDB_NAMESPACE::Slice& key) {
  uint64_t hash = 1469598103934665603ull;
  for (size_t i = 0; i < key.size(); ++i) {
    const unsigned char ch = static_cast<unsigned char>(key.data()[i]);
    hash ^= static_cast<uint64_t>(ch);
    hash *= 1099511628211ull;
  }
  return hash;
}

uint64_t NoFDBFullRpcLatencyBreakdownCollector::DeltaUs(uint64_t end_ns,
                                                        uint64_t begin_ns) {
  if (end_ns <= begin_ns || begin_ns == 0) {
    return 0;
  }
  return (end_ns - begin_ns) / 1000;
}

std::string NoFDBFullRpcLatencyBreakdownCollector::OutputPath() const {
  std::ostringstream path;
  path << options_.export_dir << "/server_owner_" << route_owner_id_ << "_"
       << transport_ << ".tsv";
  return path.str();
}

void NoFDBFullRpcLatencyBreakdownCollector::MaybeStartTrace(
    NoFDBFullRpcLatencyTrace* trace, const ROCKSDB_NAMESPACE::Slice& key,
    uint64_t request_trace_id) {
  if (trace == nullptr || !enabled_) {
    return;
  }
  if (request_trace_id == 0 || request_trace_id < options_.sample_start_op) {
    return;
  }
  const uint64_t sample_window_seq =
      request_trace_id - options_.sample_start_op;
  if ((sample_window_seq % options_.sample_rate) != 0 ||
      sample_window_seq / options_.sample_rate >= options_.sample_count) {
    return;
  }
  trace->sampled = true;
  trace->sample_seq = request_trace_id;
  trace->trace_id = request_trace_id;
  trace->key_hash = StableKeyHash(key);
  trace->nof_replica_latency.Reset();
  trace->read_trace.Reset();
  trace->write_trace.Reset();
  trace->ingress_ns = NowNs();
}

void NoFDBFullRpcLatencyBreakdownCollector::RecordComplete(
    const NoFDBFullRpcLatencyTrace& trace, int64_t correlation_id,
    nofdb::OpType op, const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value,
    const ROCKSDB_NAMESPACE::Status& status) {
  if (!trace.sampled || !enabled_) {
    return;
  }
  const uint64_t request_done_ns =
      trace.request_done_ns == 0 ? trace.enqueue_ns : trace.request_done_ns;
  const uint64_t server_request_decode_us =
      DeltaUs(request_done_ns, trace.ingress_ns);
  const uint64_t server_response_submit_us =
      DeltaUs(trace.response_end_ns, trace.response_begin_ns);
  const uint64_t nof_critical_us = trace.nof_replica_latency.CriticalUs();
  const uint64_t server_total_us =
      DeltaUs(trace.response_end_ns, trace.ingress_ns);
  uint64_t owner_kv_us = 0;
  if (server_total_us >
      server_request_decode_us + server_response_submit_us + nof_critical_us) {
    owner_kv_us =
        server_total_us - server_request_decode_us -
        server_response_submit_us - nof_critical_us;
  }
  std::ostringstream row;
  row << trace.sample_seq << '\t' << trace.trace_id << '\t' << transport_
      << '\t' << local_owner_id_ << '\t' << route_owner_id_ << '\t'
      << correlation_id << '\t' << OpName(op) << '\t' << trace.key_hash
      << '\t' << key.size() << '\t' << value.size() << '\t'
      << StatusName(status) << '\t'
      << trace.ingress_epoch_ns << '\t'
      << trace.response_epoch_ns << '\t'
      << "ptp_realtime:nofdb_server" << '\t'
      << server_request_decode_us << '\t'
      << owner_kv_us << '\t'
      << server_response_submit_us << '\t'
      << DeltaUs(trace.enqueue_ns, trace.ingress_ns) << '\t'
      << DeltaUs(trace.submit_begin_ns, trace.enqueue_ns) << '\t'
      << DeltaUs(trace.submit_end_ns, trace.submit_begin_ns) << '\t'
      << DeltaUs(trace.complete_ns, trace.submit_end_ns) << '\t'
      << server_response_submit_us << '\t'
      << server_total_us << '\t'
      << trace.nof_replica_latency.replica_count << '\t'
      << ReplicaNodeIdOrMinusOne(trace.nof_replica_latency, 0) << '\t'
      << ReplicaDurationUsOrZero(trace.nof_replica_latency, 0) << '\t'
      << ReplicaNodeIdOrMinusOne(trace.nof_replica_latency, 1) << '\t'
      << ReplicaDurationUsOrZero(trace.nof_replica_latency, 1) << '\t'
      << ReplicaNodeIdOrMinusOne(trace.nof_replica_latency, 2) << '\t'
      << ReplicaDurationUsOrZero(trace.nof_replica_latency, 2) << '\t'
      << nof_critical_us << '\t'
      << trace.nof_replica_latency.SpreadUs() << '\t'
      << ReadSourceName(trace.read_trace.source) << '\t'
      << trace.read_trace.capture_refs_us << '\t'
      << trace.read_trace.memtable_lookup_us << '\t'
      << trace.read_trace.read_plan_build_us << '\t'
      << trace.read_trace.value_io_prepare_submit_us << '\t'
      << trace.read_trace.value_io_wait_us << '\t'
      << trace.read_trace.value_io_poll_count << '\t'
      << trace.read_trace.value_io_submit_to_first_poll_us << '\t'
      << trace.read_trace.value_io_last_poll_to_complete_us << '\t'
      << trace.read_trace.value_io_subop_count << '\t'
      << trace.read_trace.value_io_subop_completed_count << '\t'
      << trace.read_trace.value_io_subop_io_us << '\t'
      << trace.read_trace.value_io_subop_to_owner_poll_us << '\t'
      << trace.read_trace.decode_copy_us << '\t'
      << trace.read_trace.foreground_total_us << '\t'
      << trace.read_trace.queued_complete_delay_us << '\t'
      << (trace.write_trace.enabled ? 1 : 0) << '\t'
      << trace.write_trace.batch_records << '\t'
      << trace.write_trace.aligned_wal_bytes << '\t'
      << trace.write_trace.queue_wait_us << '\t'
      << trace.write_trace.batch_wait_us << '\t'
      << trace.write_trace.wal_size_us << '\t'
      << trace.write_trace.prepare_target_us << '\t'
      << trace.write_trace.sequence_assign_us << '\t'
      << trace.write_trace.wal_submit_us << '\t'
      << trace.write_trace.memtable_apply_us << '\t'
      << trace.write_trace.wal_wait_us << '\t'
      << trace.write_trace.foreground_total_us << '\t'
      << trace.write_trace.queued_complete_delay_us;
  rows_.push_back(row.str());
}

void NoFDBFullRpcLatencyBreakdownCollector::Flush() {
  if (!enabled_ || rows_.empty()) {
    return;
  }
  if (!EnsureDir(options_.export_dir)) {
    return;
  }
  std::ofstream out(OutputPath(), std::ios::out | std::ios::trunc);
  if (!out.is_open()) {
    return;
  }
  out << "sample_seq\ttrace_id\ttransport\tlocal_owner_id\troute_owner_id"
      << "\tcorrelation_id\top\tkey_hash\tkey_bytes\tvalue_bytes\tstatus"
      << "\tingress_epoch_ns\tresponse_epoch_ns\tclock_domain"
      << "\tserver_request_decode_us\towner_kv_us\tserver_response_submit_us"
      << "\tingress_to_enqueue_us\tqueue_wait_us\tsubmit_us"
      << "\tstorage_wait_us\tresponse_enqueue_us\tserver_total_us"
      << "\tnof_replica_count"
      << "\tnof_replica0_node\tnof_replica0_io_us"
      << "\tnof_replica1_node\tnof_replica1_io_us"
      << "\tnof_replica2_node\tnof_replica2_io_us"
      << "\tnof_replica_critical_us\tnof_replica_spread_us"
      << "\tread_source\tread_capture_refs_us\tread_memtable_lookup_us"
      << "\tread_plan_build_us\tread_value_io_prepare_submit_us"
      << "\tread_value_io_wait_us\tread_value_io_poll_count"
      << "\tread_value_io_submit_to_first_poll_us"
      << "\tread_value_io_last_poll_to_complete_us"
      << "\tread_value_io_subop_count"
      << "\tread_value_io_subop_completed_count"
      << "\tread_value_io_subop_io_us"
      << "\tread_value_io_subop_to_owner_poll_us"
      << "\tread_decode_copy_us"
      << "\tread_foreground_total_us\tread_queued_complete_delay_us"
      << "\twrite_trace_enabled\twrite_batch_records"
      << "\twrite_aligned_wal_bytes\twrite_queue_wait_us"
      << "\twrite_batch_wait_us\twrite_wal_size_us"
      << "\twrite_prepare_target_us\twrite_sequence_assign_us"
      << "\twrite_wal_submit_us\twrite_memtable_apply_us"
      << "\twrite_wal_wait_us\twrite_foreground_total_us"
      << "\twrite_queued_complete_delay_us\n";
  for (const std::string& row : rows_) {
    out << row << '\n';
  }
  out.flush();
  rows_.clear();
}

}  // namespace nofdb_rpc
