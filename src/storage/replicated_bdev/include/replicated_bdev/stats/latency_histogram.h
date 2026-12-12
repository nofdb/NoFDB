#ifndef REPLICATED_BDEV_STATS_LATENCY_HISTOGRAM_H
#define REPLICATED_BDEV_STATS_LATENCY_HISTOGRAM_H

#include <cstddef>
#include <cstdint>
#include <mutex>
#include <vector>

namespace replicated_bdev {

struct LatencyHistogramSnapshot {
  std::vector<std::uint64_t> bucket_upper_bounds_ns;
  std::vector<std::uint64_t> counts;
  std::uint64_t total_count = 0;
  std::uint64_t min_ns = 0;
  std::uint64_t max_ns = 0;
};

class LatencyHistogram {
 public:
  LatencyHistogram();
  explicit LatencyHistogram(std::vector<std::uint64_t> bucket_upper_bounds_ns);

  void Record(std::uint64_t latency_ns);
  LatencyHistogramSnapshot Snapshot() const;
  void Reset();

 private:
  std::size_t BucketIndex(std::uint64_t latency_ns) const;

  mutable std::mutex mutex_;
  std::vector<std::uint64_t> bucket_upper_bounds_ns_;
  std::vector<std::uint64_t> counts_;
  std::uint64_t total_count_ = 0;
  std::uint64_t min_ns_ = 0;
  std::uint64_t max_ns_ = 0;
};

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_STATS_LATENCY_HISTOGRAM_H
