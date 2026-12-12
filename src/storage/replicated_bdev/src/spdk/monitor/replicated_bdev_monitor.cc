#include "monitor/replicated_bdev_monitor.h"

#include <algorithm>
#include <limits>

#include "channel/replicated_bdev_channel.h"
#include "io/replicated_bdev_io.h"

namespace replicated_bdev {

namespace {

constexpr std::size_t kOperationCount = kOperationKindCount;

std::size_t OperationIndex(OperationKind operation) {
  return static_cast<std::size_t>(operation);
}

OperationKind OperationFromIndex(std::size_t index) {
  switch (index) {
    case 0:
      return OperationKind::kRead;
    case 1:
      return OperationKind::kWrite;
    case 2:
      return OperationKind::kFlush;
    case 3:
      return OperationKind::kWriteZeroes;
    case 4:
      return OperationKind::kUnmap;
  }
  return OperationKind::kRead;
}

std::uint64_t ClampDelta(std::uint64_t start, std::uint64_t end) {
  return end >= start ? end - start : 0;
}

std::uint64_t NsToTicks(std::uint64_t ns, std::uint64_t ticks_hz) {
  if (ticks_hz == 0) {
    return ns;
  }
  const long double ticks =
      (static_cast<long double>(ns) * static_cast<long double>(ticks_hz)) /
      1000000000.0L;
  if (ticks >= static_cast<long double>(std::numeric_limits<std::uint64_t>::max())) {
    return std::numeric_limits<std::uint64_t>::max();
  }
  const auto converted = static_cast<std::uint64_t>(ticks);
  return converted == 0 && ns != 0 ? 1 : converted;
}

void MergeHistogram(const LatencyHistogramSnapshot& source,
                    LatencyHistogramSnapshot* target) {
  if (target == nullptr || source.counts.empty()) {
    return;
  }
  if (target->counts.empty()) {
    target->bucket_upper_bounds_ns = source.bucket_upper_bounds_ns;
    target->counts.assign(source.counts.size(), 0);
  }
  const auto old_total = target->total_count;
  const auto count = std::min(target->counts.size(), source.counts.size());
  for (std::size_t i = 0; i < count; ++i) {
    target->counts[i] += source.counts[i];
  }
  target->total_count += source.total_count;
  if (source.total_count != 0) {
    if (old_total == 0 || source.min_ns < target->min_ns) {
      target->min_ns = source.min_ns;
    }
    if (source.max_ns > target->max_ns) {
      target->max_ns = source.max_ns;
    }
  }
}

MonitorOperationSnapshot EmptyOperationSnapshot(OperationKind operation) {
  MonitorOperationSnapshot snapshot;
  snapshot.operation = operation;
  return snapshot;
}

MonitorReplicaOperationSnapshot EmptyReplicaSnapshot(OperationKind operation,
                                                     std::uint32_t replica) {
  MonitorReplicaOperationSnapshot snapshot;
  snapshot.operation = operation;
  snapshot.replica_index = replica;
  return snapshot;
}

}  // namespace

AtomicLatencyHistogram::AtomicLatencyHistogram() {
  Configure(1);
}

void AtomicLatencyHistogram::Configure(std::uint64_t ticks_hz) {
  ticks_hz_ = ticks_hz == 0 ? 1 : ticks_hz;
  const std::uint64_t default_bounds_ns[kBucketCount] = {
      1000ULL,       2000ULL,       5000ULL,       10000ULL,
      20000ULL,      50000ULL,      100000ULL,     200000ULL,
      500000ULL,     1000000ULL,    2000000ULL,    5000000ULL,
      10000000ULL,   20000000ULL,   50000000ULL,   100000000ULL,
      200000000ULL,  500000000ULL,  1000000000ULL,
      std::numeric_limits<std::uint64_t>::max()};
  for (std::size_t i = 0; i < kBucketCount; ++i) {
    bucket_upper_bounds_ticks_[i] =
        default_bounds_ns[i] == std::numeric_limits<std::uint64_t>::max()
            ? std::numeric_limits<std::uint64_t>::max()
            : NsToTicks(default_bounds_ns[i], ticks_hz_);
    counts_[i].store(0, std::memory_order_relaxed);
  }
  total_count_.store(0, std::memory_order_relaxed);
  min_ticks_.store(std::numeric_limits<std::uint64_t>::max(),
                   std::memory_order_relaxed);
  max_ticks_.store(0, std::memory_order_relaxed);
}

void AtomicLatencyHistogram::RecordTicks(std::uint64_t latency_ticks) {
  const auto index = BucketIndex(latency_ticks);
  counts_[index].fetch_add(1, std::memory_order_relaxed);
  total_count_.fetch_add(1, std::memory_order_relaxed);
  UpdateMin(&min_ticks_, latency_ticks);
  UpdateMax(&max_ticks_, latency_ticks);
}

LatencyHistogramSnapshot AtomicLatencyHistogram::Snapshot() const {
  LatencyHistogramSnapshot snapshot;
  snapshot.bucket_upper_bounds_ns.reserve(kBucketCount);
  snapshot.counts.reserve(kBucketCount);
  for (std::size_t i = 0; i < kBucketCount; ++i) {
    snapshot.bucket_upper_bounds_ns.push_back(
        bucket_upper_bounds_ticks_[i] ==
                std::numeric_limits<std::uint64_t>::max()
            ? std::numeric_limits<std::uint64_t>::max()
            : TicksToNs(bucket_upper_bounds_ticks_[i]));
    snapshot.counts.push_back(counts_[i].load(std::memory_order_relaxed));
  }
  snapshot.total_count = total_count_.load(std::memory_order_relaxed);
  snapshot.min_ns =
      snapshot.total_count == 0
          ? 0
          : TicksToNs(min_ticks_.load(std::memory_order_relaxed));
  snapshot.max_ns = TicksToNs(max_ticks_.load(std::memory_order_relaxed));
  return snapshot;
}

void AtomicLatencyHistogram::Reset() {
  for (auto& count : counts_) {
    count.store(0, std::memory_order_relaxed);
  }
  total_count_.store(0, std::memory_order_relaxed);
  min_ticks_.store(std::numeric_limits<std::uint64_t>::max(),
                   std::memory_order_relaxed);
  max_ticks_.store(0, std::memory_order_relaxed);
}

std::size_t AtomicLatencyHistogram::BucketIndex(
    std::uint64_t latency_ticks) const {
  for (std::size_t i = 0; i < kBucketCount; ++i) {
    if (latency_ticks <= bucket_upper_bounds_ticks_[i]) {
      return i;
    }
  }
  return kBucketCount - 1;
}

std::uint64_t AtomicLatencyHistogram::TicksToNs(std::uint64_t ticks) const {
  if (ticks_hz_ == 0) {
    return 0;
  }
  const long double ns =
      (static_cast<long double>(ticks) * 1000000000.0L) /
      static_cast<long double>(ticks_hz_);
  if (ns >= static_cast<long double>(std::numeric_limits<std::uint64_t>::max())) {
    return std::numeric_limits<std::uint64_t>::max();
  }
  return static_cast<std::uint64_t>(ns);
}

void AtomicLatencyHistogram::UpdateMin(std::atomic<std::uint64_t>* target,
                                       std::uint64_t value) {
  auto current = target->load(std::memory_order_relaxed);
  while (value < current &&
         !target->compare_exchange_weak(current, value,
                                        std::memory_order_relaxed)) {
  }
}

void AtomicLatencyHistogram::UpdateMax(std::atomic<std::uint64_t>* target,
                                       std::uint64_t value) {
  auto current = target->load(std::memory_order_relaxed);
  while (value > current &&
         !target->compare_exchange_weak(current, value,
                                        std::memory_order_relaxed)) {
  }
}

void OperationAttributionMetrics::Configure(std::uint64_t ticks_hz) {
  parent_latency.Configure(ticks_hz);
  critical_child_latency.Configure(ticks_hz);
  replicated_overhead_latency.Configure(ticks_hz);
  pre_child_latency.Configure(ticks_hz);
  post_child_latency.Configure(ticks_hz);
  fanout_spread_latency.Configure(ticks_hz);
  Reset();
}

void OperationAttributionMetrics::Reset() {
  parent_ops.store(0, std::memory_order_relaxed);
  parent_failed_ops.store(0, std::memory_order_relaxed);
  user_bytes.store(0, std::memory_order_relaxed);
  replicated_bytes.store(0, std::memory_order_relaxed);
  parent_latency.Reset();
  critical_child_latency.Reset();
  replicated_overhead_latency.Reset();
  pre_child_latency.Reset();
  post_child_latency.Reset();
  fanout_spread_latency.Reset();
}

void OperationAttributionMetrics::AddToSnapshot(
    OperationKind operation,
    MonitorOperationSnapshot* snapshot) const {
  if (snapshot == nullptr) {
    return;
  }
  snapshot->operation = operation;
  snapshot->parent_ops += parent_ops.load(std::memory_order_relaxed);
  snapshot->parent_failed_ops +=
      parent_failed_ops.load(std::memory_order_relaxed);
  snapshot->user_bytes += user_bytes.load(std::memory_order_relaxed);
  snapshot->replicated_bytes +=
      replicated_bytes.load(std::memory_order_relaxed);
  MergeHistogram(parent_latency.Snapshot(), &snapshot->parent_latency);
  MergeHistogram(critical_child_latency.Snapshot(),
                 &snapshot->critical_child_latency);
  MergeHistogram(replicated_overhead_latency.Snapshot(),
                 &snapshot->replicated_overhead_latency);
  MergeHistogram(pre_child_latency.Snapshot(), &snapshot->pre_child_latency);
  MergeHistogram(post_child_latency.Snapshot(), &snapshot->post_child_latency);
  MergeHistogram(fanout_spread_latency.Snapshot(),
                 &snapshot->fanout_spread_latency);
}

void ReplicaOperationAttributionMetrics::Configure(std::uint64_t ticks_hz) {
  child_latency.Configure(ticks_hz);
  Reset();
}

void ReplicaOperationAttributionMetrics::Reset() {
  child_ops.store(0, std::memory_order_relaxed);
  child_bytes.store(0, std::memory_order_relaxed);
  child_submit_failures.store(0, std::memory_order_relaxed);
  child_completion_failures.store(0, std::memory_order_relaxed);
  read_selected_count.store(0, std::memory_order_relaxed);
  read_retry_count.store(0, std::memory_order_relaxed);
  child_latency.Reset();
}

void ReplicaOperationAttributionMetrics::AddToSnapshot(
    OperationKind operation,
    std::uint32_t replica_index,
    MonitorReplicaOperationSnapshot* snapshot) const {
  if (snapshot == nullptr) {
    return;
  }
  snapshot->operation = operation;
  snapshot->replica_index = replica_index;
  snapshot->child_ops += child_ops.load(std::memory_order_relaxed);
  snapshot->child_bytes += child_bytes.load(std::memory_order_relaxed);
  snapshot->child_submit_failures +=
      child_submit_failures.load(std::memory_order_relaxed);
  snapshot->child_completion_failures +=
      child_completion_failures.load(std::memory_order_relaxed);
  snapshot->read_selected_count +=
      read_selected_count.load(std::memory_order_relaxed);
  snapshot->read_retry_count += read_retry_count.load(std::memory_order_relaxed);
  MergeHistogram(child_latency.Snapshot(), &snapshot->child_latency);
}

void AttributionChannelMetrics::Configure(std::uint32_t replica_count,
                                          std::uint64_t ticks_hz) {
  ticks_hz_ = ticks_hz == 0 ? 1 : ticks_hz;
  const auto effective_replica_count =
      std::min<std::uint32_t>(replica_count, kReplicatedBdevMonitorMaxReplicas);
  replica_count_.store(effective_replica_count, std::memory_order_relaxed);
  for (auto& operation : operations_) {
    operation.Configure(ticks_hz_);
  }
  for (auto& op_replicas : replicas_) {
    for (auto& replica : op_replicas) {
      replica.Configure(ticks_hz_);
    }
  }
}

void AttributionChannelMetrics::SetEnabled(bool enabled) {
  enabled_.store(enabled, std::memory_order_release);
}

void AttributionChannelMetrics::RecordParentComplete(
    ReplicatedBdevIo* ctx,
    bool success,
    std::uint64_t completion_tsc) {
  if (ctx == nullptr || !enabled()) {
    return;
  }
  const auto op_index = OperationIndex(ctx->kind);
  if (op_index >= operations_.size()) {
    return;
  }

  auto& operation = operations_[op_index];
  const auto parent_total = ClampDelta(ctx->start_tsc, completion_tsc);
  operation.parent_ops.fetch_add(1, std::memory_order_relaxed);
  if (!success) {
    operation.parent_failed_ops.fetch_add(1, std::memory_order_relaxed);
  }
  const auto accounted_user_bytes =
      ctx->kind == OperationKind::kFlush ? 0 : ctx->user_bytes;
  operation.user_bytes.fetch_add(accounted_user_bytes,
                                 std::memory_order_relaxed);
  operation.replicated_bytes.fetch_add(ctx->replicated_bytes,
                                       std::memory_order_relaxed);
  operation.parent_latency.RecordTicks(parent_total);

  std::uint64_t critical_submit = 0;
  std::uint64_t critical_complete = 0;
  std::uint64_t first_complete = 0;
  std::uint64_t last_complete = 0;
  std::uint32_t successful_children = 0;
  std::uint32_t selected_replica = kReplicatedBdevMonitorMaxReplicas;
  const auto count = std::min<std::uint32_t>(
      ctx->monitor_replica_count, kReplicatedBdevMonitorMaxReplicas);

  for (std::uint32_t i = 0; i < count; ++i) {
    if (!ctx->monitor_child_success[i]) {
      continue;
    }
    const auto submit = ctx->monitor_child_submit_tsc[i];
    const auto complete = ctx->monitor_child_complete_tsc[i];
    if (submit == 0 || complete == 0) {
      continue;
    }
    successful_children++;
    if (first_complete == 0 || complete < first_complete) {
      first_complete = complete;
    }
    if (complete > last_complete) {
      last_complete = complete;
    }

    if (ctx->kind == OperationKind::kRead) {
      if (critical_complete == 0 || complete < critical_complete) {
        critical_submit = submit;
        critical_complete = complete;
        selected_replica = i;
      }
    } else {
      if (complete > critical_complete) {
        critical_submit = submit;
        critical_complete = complete;
        selected_replica = i;
      }
    }
  }

  if (critical_submit == 0 || critical_complete == 0) {
    return;
  }

  const auto critical_child = ClampDelta(critical_submit, critical_complete);
  const auto replicated_overhead =
      parent_total > critical_child ? parent_total - critical_child : 0;
  const auto pre_child = ctx->monitor_first_child_submit_tsc == 0
                             ? 0
                             : ClampDelta(ctx->start_tsc,
                                          ctx->monitor_first_child_submit_tsc);
  const auto post_child = ClampDelta(critical_complete, completion_tsc);
  operation.critical_child_latency.RecordTicks(critical_child);
  operation.replicated_overhead_latency.RecordTicks(replicated_overhead);
  operation.pre_child_latency.RecordTicks(pre_child);
  operation.post_child_latency.RecordTicks(post_child);
  if (successful_children > 1 && last_complete >= first_complete) {
    operation.fanout_spread_latency.RecordTicks(last_complete - first_complete);
  }

  if (ctx->kind == OperationKind::kRead &&
      selected_replica < kReplicatedBdevMonitorMaxReplicas) {
    replicas_[op_index][selected_replica].read_selected_count.fetch_add(
        1, std::memory_order_relaxed);
  }
}

void AttributionChannelMetrics::RecordChildSubmit(
    ReplicatedBdevIo* ctx,
    std::uint32_t replica_index,
    std::uint64_t submit_tsc) {
  if (ctx == nullptr || !enabled() ||
      replica_index >= kReplicatedBdevMonitorMaxReplicas) {
    return;
  }
  ctx->monitor_child_submit_tsc[replica_index] = submit_tsc;
  if (ctx->monitor_first_child_submit_tsc == 0 ||
      submit_tsc < ctx->monitor_first_child_submit_tsc) {
    ctx->monitor_first_child_submit_tsc = submit_tsc;
  }
}

void AttributionChannelMetrics::RecordChildSubmitFailure(
    ReplicatedBdevIo* ctx,
    std::uint32_t replica_index) {
  if (ctx == nullptr || !enabled() ||
      replica_index >= kReplicatedBdevMonitorMaxReplicas) {
    return;
  }
  const auto op_index = OperationIndex(ctx->kind);
  if (op_index >= replicas_.size()) {
    return;
  }
  replicas_[op_index][replica_index].child_submit_failures.fetch_add(
      1, std::memory_order_relaxed);
}

void AttributionChannelMetrics::RecordChildComplete(
    ReplicatedBdevIo* ctx,
    std::uint32_t replica_index,
    bool success,
    std::uint64_t completion_tsc) {
  if (ctx == nullptr || !enabled() ||
      replica_index >= kReplicatedBdevMonitorMaxReplicas) {
    return;
  }
  const auto op_index = OperationIndex(ctx->kind);
  if (op_index >= replicas_.size()) {
    return;
  }
  auto& replica = replicas_[op_index][replica_index];
  if (!success) {
    replica.child_completion_failures.fetch_add(1, std::memory_order_relaxed);
    return;
  }

  const auto submit_tsc = ctx->monitor_child_submit_tsc[replica_index];
  ctx->monitor_child_complete_tsc[replica_index] = completion_tsc;
  ctx->monitor_child_success[replica_index] = true;
  replica.child_ops.fetch_add(1, std::memory_order_relaxed);
  if (ctx->kind != OperationKind::kFlush) {
    replica.child_bytes.fetch_add(ctx->user_bytes, std::memory_order_relaxed);
  }
  if (submit_tsc != 0) {
    replica.child_latency.RecordTicks(ClampDelta(submit_tsc, completion_tsc));
  }
}

void AttributionChannelMetrics::RecordReadRetry(std::uint32_t replica_index) {
  if (!enabled() || replica_index >= kReplicatedBdevMonitorMaxReplicas) {
    return;
  }
  replicas_[OperationIndex(OperationKind::kRead)][replica_index]
      .read_retry_count.fetch_add(1, std::memory_order_relaxed);
}

void AttributionChannelMetrics::AddToSnapshot(
    ReplicatedBdevMonitorSnapshot* snapshot) const {
  if (snapshot == nullptr) {
    return;
  }
  for (std::size_t op_index = 0; op_index < kOperationCount; ++op_index) {
    operations_[op_index].AddToSnapshot(OperationFromIndex(op_index),
                                        &snapshot->operations[op_index]);
  }
  const auto count = std::min<std::uint32_t>(
      replica_count(), kReplicatedBdevMonitorMaxReplicas);
  for (std::size_t op_index = 0; op_index < kOperationCount; ++op_index) {
    for (std::uint32_t replica_index = 0; replica_index < count;
         ++replica_index) {
      const auto snapshot_index = op_index * count + replica_index;
      replicas_[op_index][replica_index].AddToSnapshot(
          OperationFromIndex(op_index), replica_index,
          &snapshot->replica_operations[snapshot_index]);
    }
  }
}

void AttributionChannelMetrics::Reset() {
  for (auto& operation : operations_) {
    operation.Reset();
  }
  for (auto& op_replicas : replicas_) {
    for (auto& replica : op_replicas) {
      replica.Reset();
    }
  }
}

void ReplicatedBdevMonitor::Configure(
    const ReplicatedBdevMonitorConfig& config) {
  ticks_hz_ = config.ticks_hz == 0 ? 1 : config.ticks_hz;
  replica_count_.store(
      std::min<std::uint32_t>(config.replica_count,
                              kReplicatedBdevMonitorMaxReplicas),
      std::memory_order_relaxed);
  trace_enabled_.store(config.trace_enabled, std::memory_order_relaxed);
  trace_sample_rate_.store(config.trace_sample_rate,
                           std::memory_order_relaxed);
  trace_max_events_.store(config.trace_max_events, std::memory_order_relaxed);
  attribution_enabled_.store(config.attribution_enabled,
                             std::memory_order_release);
}

void ReplicatedBdevMonitor::RegisterChannel(
    AttributionChannelMetrics* metrics) {
  if (metrics == nullptr) {
    return;
  }
  metrics->Configure(replica_count_.load(std::memory_order_relaxed),
                     ticks_hz_);
  metrics->SetEnabled(attribution_enabled());
  std::lock_guard<std::mutex> lock(channels_mutex_);
  channels_.push_back(metrics);
}

void ReplicatedBdevMonitor::UnregisterChannel(
    AttributionChannelMetrics* metrics) {
  if (metrics == nullptr) {
    return;
  }
  metrics->SetEnabled(false);
  std::lock_guard<std::mutex> lock(channels_mutex_);
  channels_.erase(std::remove(channels_.begin(), channels_.end(), metrics),
                  channels_.end());
}

void ReplicatedBdevMonitor::Reset() {
  std::lock_guard<std::mutex> lock(channels_mutex_);
  for (auto* channel : channels_) {
    if (channel != nullptr) {
      channel->Reset();
    }
  }
}

ReplicatedBdevMonitorSnapshot ReplicatedBdevMonitor::Snapshot() const {
  ReplicatedBdevMonitorSnapshot snapshot;
  snapshot.attribution_enabled =
      attribution_enabled_.load(std::memory_order_acquire);
  snapshot.trace_enabled = trace_enabled_.load(std::memory_order_relaxed);
  snapshot.trace_sample_rate =
      trace_sample_rate_.load(std::memory_order_relaxed);
  snapshot.trace_max_events = trace_max_events_.load(std::memory_order_relaxed);
  snapshot.ticks_hz = ticks_hz_;
  snapshot.replica_count = replica_count_.load(std::memory_order_relaxed);
  for (std::size_t op_index = 0; op_index < kOperationCount; ++op_index) {
    snapshot.operations.push_back(
        EmptyOperationSnapshot(OperationFromIndex(op_index)));
  }
  for (std::size_t op_index = 0; op_index < kOperationCount; ++op_index) {
    for (std::uint32_t replica_index = 0; replica_index < snapshot.replica_count;
         ++replica_index) {
      snapshot.replica_operations.push_back(
          EmptyReplicaSnapshot(OperationFromIndex(op_index), replica_index));
    }
  }

  std::lock_guard<std::mutex> lock(channels_mutex_);
  for (const auto* channel : channels_) {
    if (channel != nullptr) {
      channel->AddToSnapshot(&snapshot);
    }
  }
  return snapshot;
}

void ResetReplicatedBdevMonitorIoState(ReplicatedBdevIo* ctx) {
  if (ctx == nullptr) {
    return;
  }
  ctx->monitor_replica_count = 0;
  ctx->monitor_first_child_submit_tsc = 0;
  ctx->monitor_child_submit_tsc.fill(0);
  ctx->monitor_child_complete_tsc.fill(0);
  ctx->monitor_child_success.fill(false);
}

void RecordMonitorChildSubmit(ReplicatedBdevIo* ctx,
                              std::uint32_t replica_index,
                              std::uint64_t submit_tsc) {
  if (ctx == nullptr || ctx->channel == nullptr) {
    return;
  }
  ctx->channel->monitor_metrics.RecordChildSubmit(ctx, replica_index,
                                                  submit_tsc);
}

void RecordMonitorChildSubmitFailure(ReplicatedBdevIo* ctx,
                                     std::uint32_t replica_index) {
  if (ctx == nullptr || ctx->channel == nullptr) {
    return;
  }
  ctx->channel->monitor_metrics.RecordChildSubmitFailure(ctx, replica_index);
}

void RecordMonitorChildComplete(ReplicatedBdevIo* ctx,
                                std::uint32_t replica_index,
                                bool success,
                                std::uint64_t completion_tsc) {
  if (ctx == nullptr || ctx->channel == nullptr) {
    return;
  }
  ctx->channel->monitor_metrics.RecordChildComplete(ctx, replica_index,
                                                    success, completion_tsc);
}

void RecordMonitorReadRetry(ReplicatedBdevIo* ctx,
                            std::uint32_t replica_index) {
  if (ctx == nullptr || ctx->channel == nullptr) {
    return;
  }
  ctx->channel->monitor_metrics.RecordReadRetry(replica_index);
}

void RecordMonitorParentComplete(ReplicatedBdevIo* ctx,
                                 bool success,
                                 std::uint64_t completion_tsc) {
  if (ctx == nullptr || ctx->channel == nullptr) {
    return;
  }
  ctx->channel->monitor_metrics.RecordParentComplete(ctx, success,
                                                     completion_tsc);
}

}  // namespace replicated_bdev
