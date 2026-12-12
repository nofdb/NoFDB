#include "replicated_bdev/stats/latency_histogram.h"

#include <algorithm>
#include <limits>
#include <utility>

namespace replicated_bdev {

namespace {

std::vector<std::uint64_t> DefaultBuckets() {
  return {
      1000ULL,       2000ULL,       5000ULL,       10000ULL,
      20000ULL,      50000ULL,      100000ULL,     200000ULL,
      500000ULL,     1000000ULL,    2000000ULL,    5000000ULL,
      10000000ULL,   20000000ULL,   50000000ULL,   100000000ULL,
      200000000ULL,  500000000ULL,  1000000000ULL,
      std::numeric_limits<std::uint64_t>::max()};
}

}  // namespace

LatencyHistogram::LatencyHistogram() : LatencyHistogram(DefaultBuckets()) {}

LatencyHistogram::LatencyHistogram(
    std::vector<std::uint64_t> bucket_upper_bounds_ns)
    : bucket_upper_bounds_ns_(std::move(bucket_upper_bounds_ns)),
      counts_(bucket_upper_bounds_ns_.size(), 0) {}

void LatencyHistogram::Record(std::uint64_t latency_ns) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (counts_.empty()) {
    return;
  }
  counts_[BucketIndex(latency_ns)]++;
  total_count_++;
  if (total_count_ == 1 || latency_ns < min_ns_) {
    min_ns_ = latency_ns;
  }
  if (latency_ns > max_ns_) {
    max_ns_ = latency_ns;
  }
}

LatencyHistogramSnapshot LatencyHistogram::Snapshot() const {
  std::lock_guard<std::mutex> lock(mutex_);
  LatencyHistogramSnapshot snapshot;
  snapshot.bucket_upper_bounds_ns = bucket_upper_bounds_ns_;
  snapshot.counts = counts_;
  snapshot.total_count = total_count_;
  snapshot.min_ns = min_ns_;
  snapshot.max_ns = max_ns_;
  return snapshot;
}

void LatencyHistogram::Reset() {
  std::lock_guard<std::mutex> lock(mutex_);
  std::fill(counts_.begin(), counts_.end(), 0);
  total_count_ = 0;
  min_ns_ = 0;
  max_ns_ = 0;
}

std::size_t LatencyHistogram::BucketIndex(std::uint64_t latency_ns) const {
  auto it = std::lower_bound(bucket_upper_bounds_ns_.begin(),
                             bucket_upper_bounds_ns_.end(), latency_ns);
  if (it == bucket_upper_bounds_ns_.end()) {
    return bucket_upper_bounds_ns_.size() - 1;
  }
  return static_cast<std::size_t>(it - bucket_upper_bounds_ns_.begin());
}

}  // namespace replicated_bdev
