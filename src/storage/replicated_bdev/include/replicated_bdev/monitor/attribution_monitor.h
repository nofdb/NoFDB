#ifndef REPLICATED_BDEV_MONITOR_ATTRIBUTION_MONITOR_H
#define REPLICATED_BDEV_MONITOR_ATTRIBUTION_MONITOR_H

#include <cstdint>
#include <string>
#include <vector>

#include "replicated_bdev/operation/io_result.h"
#include "replicated_bdev/stats/latency_histogram.h"

namespace replicated_bdev {

constexpr std::uint32_t kReplicatedBdevMonitorMaxReplicas = 16;

struct MonitorOperationSnapshot {
  OperationKind operation = OperationKind::kRead;
  std::uint64_t parent_ops = 0;
  std::uint64_t parent_failed_ops = 0;
  std::uint64_t user_bytes = 0;
  std::uint64_t replicated_bytes = 0;
  LatencyHistogramSnapshot parent_latency;
  LatencyHistogramSnapshot critical_child_latency;
  LatencyHistogramSnapshot replicated_overhead_latency;
  LatencyHistogramSnapshot pre_child_latency;
  LatencyHistogramSnapshot post_child_latency;
  LatencyHistogramSnapshot fanout_spread_latency;
};

struct MonitorReplicaOperationSnapshot {
  OperationKind operation = OperationKind::kRead;
  std::uint32_t replica_index = 0;
  std::uint64_t child_ops = 0;
  std::uint64_t child_bytes = 0;
  std::uint64_t child_submit_failures = 0;
  std::uint64_t child_completion_failures = 0;
  std::uint64_t read_selected_count = 0;
  std::uint64_t read_retry_count = 0;
  LatencyHistogramSnapshot child_latency;
};

struct ReplicatedBdevMonitorSnapshot {
  bool attribution_enabled = false;
  bool trace_enabled = false;
  std::uint32_t trace_sample_rate = 1;
  std::uint64_t trace_max_events = 0;
  std::uint64_t trace_dropped_events = 0;
  std::uint64_t trace_event_count = 0;
  std::uint64_t ticks_hz = 0;
  std::uint32_t replica_count = 0;
  std::vector<std::string> replica_bdev_names;
  std::vector<MonitorOperationSnapshot> operations;
  std::vector<MonitorReplicaOperationSnapshot> replica_operations;
};

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_MONITOR_ATTRIBUTION_MONITOR_H
