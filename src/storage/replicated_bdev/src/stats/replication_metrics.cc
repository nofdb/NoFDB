#include "replicated_bdev/stats/replication_metrics.h"

namespace replicated_bdev {

void ReplicationMetrics::Record(const IoResult& result, bool collect_latency) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!result.status.ok()) {
    failed_ops_++;
  }

  switch (result.kind) {
    case OperationKind::kRead:
      read_ops_++;
      user_read_bytes_ += result.user_bytes;
      if (collect_latency) {
        read_latency_.Record(result.latency_ns);
      }
      break;
    case OperationKind::kWrite:
      write_ops_++;
      user_write_bytes_ += result.user_bytes;
      replicated_write_bytes_ += result.replicated_bytes;
      if (collect_latency) {
        write_latency_.Record(result.latency_ns);
      }
      break;
    case OperationKind::kFlush:
      flush_ops_++;
      if (collect_latency) {
        flush_latency_.Record(result.latency_ns);
      }
      break;
    case OperationKind::kWriteZeroes:
      write_zeroes_ops_++;
      user_write_zeroes_bytes_ += result.user_bytes;
      replicated_write_zeroes_bytes_ += result.replicated_bytes;
      if (collect_latency) {
        write_zeroes_latency_.Record(result.latency_ns);
      }
      break;
    case OperationKind::kUnmap:
      unmap_ops_++;
      user_unmap_bytes_ += result.user_bytes;
      replicated_unmap_bytes_ += result.replicated_bytes;
      if (collect_latency) {
        unmap_latency_.Record(result.latency_ns);
      }
      break;
  }
}

ReplicationMetricsSnapshot ReplicationMetrics::Snapshot() const {
  std::lock_guard<std::mutex> lock(mutex_);
  ReplicationMetricsSnapshot snapshot;
  snapshot.read_ops = read_ops_;
  snapshot.write_ops = write_ops_;
  snapshot.flush_ops = flush_ops_;
  snapshot.write_zeroes_ops = write_zeroes_ops_;
  snapshot.unmap_ops = unmap_ops_;
  snapshot.user_read_bytes = user_read_bytes_;
  snapshot.user_write_bytes = user_write_bytes_;
  snapshot.replicated_write_bytes = replicated_write_bytes_;
  snapshot.user_write_zeroes_bytes = user_write_zeroes_bytes_;
  snapshot.replicated_write_zeroes_bytes = replicated_write_zeroes_bytes_;
  snapshot.user_unmap_bytes = user_unmap_bytes_;
  snapshot.replicated_unmap_bytes = replicated_unmap_bytes_;
  snapshot.failed_ops = failed_ops_;
  snapshot.read_latency = read_latency_.Snapshot();
  snapshot.write_latency = write_latency_.Snapshot();
  snapshot.flush_latency = flush_latency_.Snapshot();
  snapshot.write_zeroes_latency = write_zeroes_latency_.Snapshot();
  snapshot.unmap_latency = unmap_latency_.Snapshot();
  return snapshot;
}

void ReplicationMetrics::Reset() {
  std::lock_guard<std::mutex> lock(mutex_);
  read_ops_ = 0;
  write_ops_ = 0;
  flush_ops_ = 0;
  write_zeroes_ops_ = 0;
  unmap_ops_ = 0;
  user_read_bytes_ = 0;
  user_write_bytes_ = 0;
  replicated_write_bytes_ = 0;
  user_write_zeroes_bytes_ = 0;
  replicated_write_zeroes_bytes_ = 0;
  user_unmap_bytes_ = 0;
  replicated_unmap_bytes_ = 0;
  failed_ops_ = 0;
  read_latency_.Reset();
  write_latency_.Reset();
  flush_latency_.Reset();
  write_zeroes_latency_.Reset();
  unmap_latency_.Reset();
}

}  // namespace replicated_bdev
