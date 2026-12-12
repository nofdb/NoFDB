#ifndef NOFDB_FULL_RPC_LATENCY_BREAKDOWN_H
#define NOFDB_FULL_RPC_LATENCY_BREAKDOWN_H

#include <cstdint>
#include <string>
#include <vector>

#include "db/nofdb/io/nof_common.h"
#include "db.pb.h"
#include "rocksdb/slice.h"
#include "rocksdb/status.h"

namespace nofdb_rpc {

struct NoFDBFullRpcLatencyBreakdownOptions {
  bool enabled = false;
  std::string export_dir;
  uint64_t sample_start_op = 5001;
  uint64_t sample_count = 2000;
  uint64_t sample_rate = 1;
};

enum class NoFDBRpcReadSource : uint8_t {
  kNone = 0,
  kReadKVCache = 1,
  kMemtable = 2,
  kDeletedIndexEntry = 3,
  kValueIO = 4,
};

struct NoFDBRpcReadLatencyTrace {
  bool enabled = false;
  NoFDBRpcReadSource source = NoFDBRpcReadSource::kNone;
  uint64_t read_kv_cache_lookup_us = 0;
  uint64_t capture_refs_us = 0;
  uint64_t memtable_lookup_us = 0;
  uint64_t read_plan_build_us = 0;
  uint64_t value_io_prepare_submit_us = 0;
  uint64_t value_io_wait_us = 0;
  uint64_t value_io_poll_count = 0;
  uint64_t value_io_submit_to_first_poll_us = 0;
  uint64_t value_io_last_poll_to_complete_us = 0;
  uint32_t value_io_subop_count = 0;
  uint32_t value_io_subop_completed_count = 0;
  uint64_t value_io_subop_io_us = 0;
  uint64_t value_io_subop_to_owner_poll_us = 0;
  uint64_t decode_copy_us = 0;
  uint64_t foreground_total_us = 0;
  uint64_t queued_complete_delay_us = 0;

  void Reset() { *this = NoFDBRpcReadLatencyTrace(); }
};

struct NoFDBRpcWriteLatencyTrace {
  bool enabled = false;
  uint32_t batch_records = 0;
  uint64_t aligned_wal_bytes = 0;
  uint64_t queue_wait_us = 0;
  uint64_t batch_wait_us = 0;
  uint64_t wal_size_us = 0;
  uint64_t prepare_target_us = 0;
  uint64_t sequence_assign_us = 0;
  uint64_t wal_submit_us = 0;
  uint64_t memtable_apply_us = 0;
  uint64_t wal_wait_us = 0;
  uint64_t foreground_total_us = 0;
  uint64_t queued_complete_delay_us = 0;

  void Reset() { *this = NoFDBRpcWriteLatencyTrace(); }
};

struct NoFDBFullRpcLatencyTrace {
  bool sampled = false;
  uint64_t sample_seq = 0;
  uint64_t trace_id = 0;
  uint64_t key_hash = 0;
  uint64_t ingress_ns = 0;
  uint64_t ingress_epoch_ns = 0;
  uint64_t request_done_ns = 0;
  uint64_t enqueue_ns = 0;
  uint64_t submit_begin_ns = 0;
  uint64_t submit_end_ns = 0;
  uint64_t complete_ns = 0;
  uint64_t response_begin_ns = 0;
  uint64_t response_epoch_ns = 0;
  uint64_t response_end_ns = 0;
  NoFReplicaLatencyBreakdown nof_replica_latency;
  NoFDBRpcReadLatencyTrace read_trace;
  NoFDBRpcWriteLatencyTrace write_trace;
};

class NoFDBFullRpcLatencyBreakdownCollector {
 public:
  NoFDBFullRpcLatencyBreakdownCollector() = default;
  NoFDBFullRpcLatencyBreakdownCollector(
      NoFDBFullRpcLatencyBreakdownOptions options, uint32_t local_owner_id,
      uint32_t route_owner_id, const std::string& transport);
  ~NoFDBFullRpcLatencyBreakdownCollector();

  NoFDBFullRpcLatencyBreakdownCollector(
      const NoFDBFullRpcLatencyBreakdownCollector&) = delete;
  NoFDBFullRpcLatencyBreakdownCollector& operator=(
      const NoFDBFullRpcLatencyBreakdownCollector&) = delete;

  bool enabled() const { return enabled_; }
  void MaybeStartTrace(NoFDBFullRpcLatencyTrace* trace,
                       const ROCKSDB_NAMESPACE::Slice& key,
                       uint64_t request_trace_id = 0);
  void RecordComplete(const NoFDBFullRpcLatencyTrace& trace,
                      int64_t correlation_id, nofdb::OpType op,
                      const ROCKSDB_NAMESPACE::Slice& key,
                      const ROCKSDB_NAMESPACE::Slice& value,
                      const ROCKSDB_NAMESPACE::Status& status);
  void Flush();

  static uint64_t NowNs();
  static uint64_t SystemNowNs();
  static uint64_t StableKeyHash(const ROCKSDB_NAMESPACE::Slice& key);

 private:
  static uint64_t DeltaUs(uint64_t end_ns, uint64_t begin_ns);
  std::string OutputPath() const;

  NoFDBFullRpcLatencyBreakdownOptions options_;
  uint32_t local_owner_id_ = 0;
  uint32_t route_owner_id_ = 0;
  std::string transport_;
  bool enabled_ = false;
  std::vector<std::string> rows_;
};

}  // namespace nofdb_rpc

#endif  // NOFDB_FULL_RPC_LATENCY_BREAKDOWN_H
