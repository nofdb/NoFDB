#include "trace/replicated_bdev_trace.h"

#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <mutex>

#include "spdk/env.h"

namespace replicated_bdev {

namespace {

thread_local ExternalRequestTraceContext g_thread_external_request_trace_context;
std::mutex g_process_external_request_trace_mutex;
ExternalRequestTraceContext g_process_external_request_trace_context;
std::atomic<std::uint64_t> g_external_context_set_count{0};
std::atomic<std::uint64_t> g_external_context_thread_hit_count{0};
std::atomic<std::uint64_t> g_external_context_process_hit_count{0};
std::atomic<std::uint64_t> g_external_context_empty_count{0};

bool EnvEnabled(const char* name) {
  const char* value = std::getenv(name);
  if (value == nullptr || value[0] == '\0') {
    return false;
  }
  return std::strcmp(value, "1") == 0 || std::strcmp(value, "true") == 0 ||
         std::strcmp(value, "TRUE") == 0 || std::strcmp(value, "on") == 0 ||
         std::strcmp(value, "ON") == 0 || std::strcmp(value, "yes") == 0 ||
         std::strcmp(value, "YES") == 0;
}

bool ProcessFallbackEnabled() {
  static const bool enabled =
      EnvEnabled("NOFDB_REPLICATED_BDEV_TRACE_PROCESS_FALLBACK");
  return enabled;
}

}  // namespace

const char* TraceEventKindName(TraceEventKind event) {
  switch (event) {
    case TraceEventKind::kParentSubmit:
      return "parent_submit";
    case TraceEventKind::kReadGetBufDone:
      return "read_get_buf_done";
    case TraceEventKind::kChildSubmit:
      return "child_submit";
    case TraceEventKind::kChildSubmitFail:
      return "child_submit_fail";
    case TraceEventKind::kChildComplete:
      return "child_complete";
    case TraceEventKind::kReadRetry:
      return "read_retry";
    case TraceEventKind::kParentComplete:
      return "parent_complete";
  }
  return "unknown";
}

const char* OperationKindName(OperationKind operation) {
  switch (operation) {
    case OperationKind::kRead:
      return "read";
    case OperationKind::kWrite:
      return "write";
    case OperationKind::kFlush:
      return "flush";
    case OperationKind::kWriteZeroes:
      return "write_zeroes";
    case OperationKind::kUnmap:
      return "unmap";
  }
  return "unknown";
}

const char* ExternalRequestTraceSourceName(ExternalRequestTraceSource source) {
  switch (source) {
    case ExternalRequestTraceSource::kNone:
      return "none";
    case ExternalRequestTraceSource::kThreadLocal:
      return "thread_local";
    case ExternalRequestTraceSource::kProcessFallback:
      return "process_fallback";
  }
  return "unknown";
}

void SetCurrentExternalRequestTraceContext(std::uint64_t op_id,
                                           const std::string& trace_id) {
  ExternalRequestTraceContext context;
  context.op_id = op_id;
  context.trace_id = trace_id;
  context.source = ExternalRequestTraceSource::kThreadLocal;
  g_external_context_set_count.fetch_add(1, std::memory_order_relaxed);
  g_thread_external_request_trace_context = context;
  {
    std::lock_guard<std::mutex> lock(g_process_external_request_trace_mutex);
    g_process_external_request_trace_context = context;
    g_process_external_request_trace_context.source =
        ExternalRequestTraceSource::kProcessFallback;
  }
}

void ClearCurrentExternalRequestTraceContext() {
  g_thread_external_request_trace_context = ExternalRequestTraceContext{};
}

ExternalRequestTraceContext CurrentExternalRequestTraceContext() {
  if (g_thread_external_request_trace_context.op_id != 0 ||
      !g_thread_external_request_trace_context.trace_id.empty()) {
    g_external_context_thread_hit_count.fetch_add(1,
                                                  std::memory_order_relaxed);
    ExternalRequestTraceContext context = g_thread_external_request_trace_context;
    context.source = ExternalRequestTraceSource::kThreadLocal;
    return context;
  }
  if (!ProcessFallbackEnabled()) {
    g_external_context_empty_count.fetch_add(1, std::memory_order_relaxed);
    return ExternalRequestTraceContext{};
  }
  std::lock_guard<std::mutex> lock(g_process_external_request_trace_mutex);
  if (g_process_external_request_trace_context.op_id != 0 ||
      !g_process_external_request_trace_context.trace_id.empty()) {
    g_external_context_process_hit_count.fetch_add(1,
                                                   std::memory_order_relaxed);
  } else {
    g_external_context_empty_count.fetch_add(1, std::memory_order_relaxed);
  }
  g_process_external_request_trace_context.source =
      ExternalRequestTraceSource::kProcessFallback;
  return g_process_external_request_trace_context;
}

void ReplicatedBdevTraceRecorder::Configure(
    const ReplicatedBdevTraceConfig& config) {
  sample_rate_.store(std::max<std::uint32_t>(config.sample_rate, 1),
                     std::memory_order_relaxed);
  max_events_.store(config.max_events, std::memory_order_relaxed);
  enabled_.store(config.enabled && config.max_events > 0,
                 std::memory_order_release);
}

bool ReplicatedBdevTraceRecorder::ShouldTraceSequence(
    std::uint64_t sequence) const {
  const auto rate = sample_rate_.load(std::memory_order_relaxed);
  return rate <= 1 || ((sequence - 1) % rate) == 0;
}

std::uint64_t ReplicatedBdevTraceRecorder::AllocateTraceId() {
  if (!enabled_.load(std::memory_order_acquire)) {
    return 0;
  }
  const auto sequence = next_sequence_.fetch_add(1, std::memory_order_relaxed);
  if (!ShouldTraceSequence(sequence)) {
    return 0;
  }
  return next_trace_id_.fetch_add(1, std::memory_order_relaxed);
}

void ReplicatedBdevTraceRecorder::Record(const PerRequestTraceEvent& event) {
  if (event.trace_id == 0 || !enabled_.load(std::memory_order_acquire)) {
    return;
  }
  const auto max_events = max_events_.load(std::memory_order_relaxed);
  std::lock_guard<std::mutex> lock(mutex_);
  if (events_.size() >= max_events) {
    dropped_events_++;
    return;
  }
  events_.push_back(event);
}

PerRequestTraceSnapshot ReplicatedBdevTraceRecorder::Snapshot() const {
  PerRequestTraceSnapshot snapshot;
  snapshot.enabled = enabled_.load(std::memory_order_acquire);
  snapshot.sample_rate = sample_rate_.load(std::memory_order_relaxed);
  snapshot.max_events = max_events_.load(std::memory_order_relaxed);
  snapshot.next_trace_id = next_trace_id_.load(std::memory_order_relaxed);
  snapshot.ticks_hz = spdk_get_ticks_hz();
  snapshot.external_context_set_count =
      g_external_context_set_count.load(std::memory_order_relaxed);
  snapshot.external_context_thread_hit_count =
      g_external_context_thread_hit_count.load(std::memory_order_relaxed);
  snapshot.external_context_process_hit_count =
      g_external_context_process_hit_count.load(std::memory_order_relaxed);
  snapshot.external_context_empty_count =
      g_external_context_empty_count.load(std::memory_order_relaxed);
  snapshot.external_context_process_fallback_enabled = ProcessFallbackEnabled();
  {
    std::lock_guard<std::mutex> lock(mutex_);
    snapshot.dropped_events = dropped_events_;
    snapshot.events = events_;
  }
  return snapshot;
}

std::uint64_t ReplicatedBdevTraceRecorder::EventCount() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return events_.size();
}

std::uint64_t ReplicatedBdevTraceRecorder::DroppedEventCount() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return dropped_events_;
}

void ReplicatedBdevTraceRecorder::Reset() {
  std::lock_guard<std::mutex> lock(mutex_);
  events_.clear();
  dropped_events_ = 0;
  next_sequence_.store(1, std::memory_order_relaxed);
  next_trace_id_.store(1, std::memory_order_relaxed);
}

}  // namespace replicated_bdev
