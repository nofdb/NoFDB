#ifndef REPLICATED_BDEV_SRC_SPDK_MONITOR_REPLICATED_BDEV_MONITOR_H
#define REPLICATED_BDEV_SRC_SPDK_MONITOR_REPLICATED_BDEV_MONITOR_H

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <vector>

#include "replicated_bdev/monitor/attribution_monitor.h"
#include "replicated_bdev/stats/latency_histogram.h"

namespace replicated_bdev {

struct ReplicatedBdevIo;

struct ReplicatedBdevMonitorConfig {
  bool attribution_enabled = true;
  bool trace_enabled = false;
  std::uint32_t trace_sample_rate = 1;
  std::uint64_t trace_max_events = 0;
  std::uint32_t replica_count = 0;
  std::uint64_t ticks_hz = 0;
};

class AtomicLatencyHistogram {
 public:
  AtomicLatencyHistogram();

  void Configure(std::uint64_t ticks_hz);
  void RecordTicks(std::uint64_t latency_ticks);
  LatencyHistogramSnapshot Snapshot() const;
  void Reset();

 private:
  static constexpr std::size_t kBucketCount = 20;

  std::size_t BucketIndex(std::uint64_t latency_ticks) const;
  std::uint64_t TicksToNs(std::uint64_t ticks) const;
  static void UpdateMin(std::atomic<std::uint64_t>* target,
                        std::uint64_t value);
  static void UpdateMax(std::atomic<std::uint64_t>* target,
                        std::uint64_t value);

  std::uint64_t ticks_hz_ = 1;
  std::array<std::uint64_t, kBucketCount> bucket_upper_bounds_ticks_{};
  std::array<std::atomic<std::uint64_t>, kBucketCount> counts_;
  std::atomic<std::uint64_t> total_count_{0};
  std::atomic<std::uint64_t> min_ticks_{0};
  std::atomic<std::uint64_t> max_ticks_{0};
};

struct OperationAttributionMetrics {
  std::atomic<std::uint64_t> parent_ops{0};
  std::atomic<std::uint64_t> parent_failed_ops{0};
  std::atomic<std::uint64_t> user_bytes{0};
  std::atomic<std::uint64_t> replicated_bytes{0};
  AtomicLatencyHistogram parent_latency;
  AtomicLatencyHistogram critical_child_latency;
  AtomicLatencyHistogram replicated_overhead_latency;
  AtomicLatencyHistogram pre_child_latency;
  AtomicLatencyHistogram post_child_latency;
  AtomicLatencyHistogram fanout_spread_latency;

  void Configure(std::uint64_t ticks_hz);
  void Reset();
  void AddToSnapshot(OperationKind operation,
                     MonitorOperationSnapshot* snapshot) const;
};

struct ReplicaOperationAttributionMetrics {
  std::atomic<std::uint64_t> child_ops{0};
  std::atomic<std::uint64_t> child_bytes{0};
  std::atomic<std::uint64_t> child_submit_failures{0};
  std::atomic<std::uint64_t> child_completion_failures{0};
  std::atomic<std::uint64_t> read_selected_count{0};
  std::atomic<std::uint64_t> read_retry_count{0};
  AtomicLatencyHistogram child_latency;

  void Configure(std::uint64_t ticks_hz);
  void Reset();
  void AddToSnapshot(OperationKind operation,
                     std::uint32_t replica_index,
                     MonitorReplicaOperationSnapshot* snapshot) const;
};

class AttributionChannelMetrics {
 public:
  void Configure(std::uint32_t replica_count, std::uint64_t ticks_hz);
  void SetEnabled(bool enabled);
  bool enabled() const { return enabled_.load(std::memory_order_relaxed); }
  std::uint32_t replica_count() const {
    return replica_count_.load(std::memory_order_relaxed);
  }

  void RecordParentComplete(ReplicatedBdevIo* ctx,
                            bool success,
                            std::uint64_t completion_tsc);
  void RecordChildSubmit(ReplicatedBdevIo* ctx,
                         std::uint32_t replica_index,
                         std::uint64_t submit_tsc);
  void RecordChildSubmitFailure(ReplicatedBdevIo* ctx,
                                std::uint32_t replica_index);
  void RecordChildComplete(ReplicatedBdevIo* ctx,
                           std::uint32_t replica_index,
                           bool success,
                           std::uint64_t completion_tsc);
  void RecordReadRetry(std::uint32_t replica_index);
  void AddToSnapshot(ReplicatedBdevMonitorSnapshot* snapshot) const;
  void Reset();

 private:
  static constexpr std::size_t kOperationCount = kOperationKindCount;
  using ReplicaMetricsArray =
      std::array<ReplicaOperationAttributionMetrics,
                 kReplicatedBdevMonitorMaxReplicas>;

  std::atomic<bool> enabled_{false};
  std::atomic<std::uint32_t> replica_count_{0};
  std::uint64_t ticks_hz_ = 1;
  std::array<OperationAttributionMetrics, kOperationCount> operations_;
  std::array<ReplicaMetricsArray, kOperationCount> replicas_;
};

class ReplicatedBdevMonitor {
 public:
  void Configure(const ReplicatedBdevMonitorConfig& config);
  void RegisterChannel(AttributionChannelMetrics* metrics);
  void UnregisterChannel(AttributionChannelMetrics* metrics);
  void Reset();
  ReplicatedBdevMonitorSnapshot Snapshot() const;

  bool attribution_enabled() const {
    return attribution_enabled_.load(std::memory_order_relaxed);
  }

 private:
  std::atomic<bool> attribution_enabled_{false};
  std::atomic<bool> trace_enabled_{false};
  std::atomic<std::uint32_t> trace_sample_rate_{1};
  std::atomic<std::uint64_t> trace_max_events_{0};
  std::atomic<std::uint32_t> replica_count_{0};
  std::uint64_t ticks_hz_ = 1;
  mutable std::mutex channels_mutex_;
  std::vector<AttributionChannelMetrics*> channels_;
};

void ResetReplicatedBdevMonitorIoState(ReplicatedBdevIo* ctx);
void RecordMonitorChildSubmit(ReplicatedBdevIo* ctx,
                              std::uint32_t replica_index,
                              std::uint64_t submit_tsc);
void RecordMonitorChildSubmitFailure(ReplicatedBdevIo* ctx,
                                     std::uint32_t replica_index);
void RecordMonitorChildComplete(ReplicatedBdevIo* ctx,
                                std::uint32_t replica_index,
                                bool success,
                                std::uint64_t completion_tsc);
void RecordMonitorReadRetry(ReplicatedBdevIo* ctx,
                            std::uint32_t replica_index);
void RecordMonitorParentComplete(ReplicatedBdevIo* ctx,
                                 bool success,
                                 std::uint64_t completion_tsc);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SRC_SPDK_MONITOR_REPLICATED_BDEV_MONITOR_H
