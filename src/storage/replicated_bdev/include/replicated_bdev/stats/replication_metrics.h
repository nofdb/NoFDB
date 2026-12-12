#ifndef REPLICATED_BDEV_STATS_REPLICATION_METRICS_H
#define REPLICATED_BDEV_STATS_REPLICATION_METRICS_H

#include <cstdint>
#include <mutex>

#include "replicated_bdev/common/types.h"
#include "replicated_bdev/operation/io_result.h"
#include "replicated_bdev/stats/latency_histogram.h"

namespace replicated_bdev {

struct ReplicationMetricsSnapshot {
  std::uint64_t read_ops = 0;
  std::uint64_t write_ops = 0;
  std::uint64_t flush_ops = 0;
  std::uint64_t write_zeroes_ops = 0;
  std::uint64_t unmap_ops = 0;
  ByteCount user_read_bytes = 0;
  ByteCount user_write_bytes = 0;
  ByteCount replicated_write_bytes = 0;
  ByteCount user_write_zeroes_bytes = 0;
  ByteCount replicated_write_zeroes_bytes = 0;
  ByteCount user_unmap_bytes = 0;
  ByteCount replicated_unmap_bytes = 0;
  std::uint64_t failed_ops = 0;
  LatencyHistogramSnapshot read_latency;
  LatencyHistogramSnapshot write_latency;
  LatencyHistogramSnapshot flush_latency;
  LatencyHistogramSnapshot write_zeroes_latency;
  LatencyHistogramSnapshot unmap_latency;
};

class ReplicationMetrics {
 public:
  void Record(const IoResult& result, bool collect_latency);
  ReplicationMetricsSnapshot Snapshot() const;
  void Reset();

 private:
  mutable std::mutex mutex_;
  std::uint64_t read_ops_ = 0;
  std::uint64_t write_ops_ = 0;
  std::uint64_t flush_ops_ = 0;
  std::uint64_t write_zeroes_ops_ = 0;
  std::uint64_t unmap_ops_ = 0;
  ByteCount user_read_bytes_ = 0;
  ByteCount user_write_bytes_ = 0;
  ByteCount replicated_write_bytes_ = 0;
  ByteCount user_write_zeroes_bytes_ = 0;
  ByteCount replicated_write_zeroes_bytes_ = 0;
  ByteCount user_unmap_bytes_ = 0;
  ByteCount replicated_unmap_bytes_ = 0;
  std::uint64_t failed_ops_ = 0;
  LatencyHistogram read_latency_;
  LatencyHistogram write_latency_;
  LatencyHistogram flush_latency_;
  LatencyHistogram write_zeroes_latency_;
  LatencyHistogram unmap_latency_;
};

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_STATS_REPLICATION_METRICS_H
