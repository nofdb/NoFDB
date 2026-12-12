#ifndef REPLICATED_BDEV_SRC_SPDK_TRACE_REPLICATED_BDEV_TRACE_H
#define REPLICATED_BDEV_SRC_SPDK_TRACE_REPLICATED_BDEV_TRACE_H

#include <atomic>
#include <cstdint>
#include <mutex>
#include <vector>

#include "replicated_bdev/trace/per_request_trace.h"

namespace replicated_bdev {

struct ReplicatedBdevTraceConfig {
  bool enabled = false;
  std::uint32_t sample_rate = 1;
  std::uint64_t max_events = 0;
};

class ReplicatedBdevTraceRecorder {
 public:
  void Configure(const ReplicatedBdevTraceConfig& config);
  std::uint64_t AllocateTraceId();
  void Record(const PerRequestTraceEvent& event);
  PerRequestTraceSnapshot Snapshot() const;
  std::uint64_t EventCount() const;
  std::uint64_t DroppedEventCount() const;
  void Reset();
  bool enabled() const { return enabled_.load(std::memory_order_relaxed); }

 private:
  bool ShouldTraceSequence(std::uint64_t sequence) const;

  std::atomic<bool> enabled_{false};
  std::atomic<std::uint32_t> sample_rate_{1};
  std::atomic<std::uint64_t> max_events_{0};
  std::atomic<std::uint64_t> next_sequence_{1};
  std::atomic<std::uint64_t> next_trace_id_{1};
  mutable std::mutex mutex_;
  std::vector<PerRequestTraceEvent> events_;
  std::uint64_t dropped_events_ = 0;
};

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SRC_SPDK_TRACE_REPLICATED_BDEV_TRACE_H
