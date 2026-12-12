#ifndef REPLICATED_BDEV_TRACE_PER_REQUEST_TRACE_H
#define REPLICATED_BDEV_TRACE_PER_REQUEST_TRACE_H

#include <cstdint>
#include <string>
#include <vector>

#include "replicated_bdev/common/types.h"
#include "replicated_bdev/operation/io_result.h"

namespace replicated_bdev {

enum class TraceEventKind {
  kParentSubmit = 0,
  kReadGetBufDone,
  kChildSubmit,
  kChildSubmitFail,
  kChildComplete,
  kReadRetry,
  kParentComplete,
};

enum class ExternalRequestTraceSource {
  kNone = 0,
  kThreadLocal,
  kProcessFallback,
};

struct PerRequestTraceEvent {
  std::uint64_t trace_id = 0;
  std::uint64_t request_op_id = 0;
  std::string request_trace_id;
  ExternalRequestTraceSource attribution_source =
      ExternalRequestTraceSource::kNone;
  TraceEventKind event = TraceEventKind::kParentSubmit;
  OperationKind operation = OperationKind::kRead;
  DeviceOffset offset_blocks = 0;
  DeviceSize num_blocks = 0;
  ByteCount bytes = 0;
  std::int32_t replica_index = -1;
  std::string bdev_name;
  bool success = false;
  int rc = 0;
  std::uint64_t tsc = 0;
};

struct PerRequestTraceSnapshot {
  bool enabled = false;
  std::uint32_t sample_rate = 1;
  std::uint64_t max_events = 0;
  std::uint64_t dropped_events = 0;
  std::uint64_t next_trace_id = 1;
  std::uint64_t ticks_hz = 0;
  std::uint64_t external_context_set_count = 0;
  std::uint64_t external_context_thread_hit_count = 0;
  std::uint64_t external_context_process_hit_count = 0;
  std::uint64_t external_context_empty_count = 0;
  bool external_context_process_fallback_enabled = false;
  std::vector<PerRequestTraceEvent> events;
};

struct ExternalRequestTraceContext {
  std::uint64_t op_id = 0;
  std::string trace_id;
  ExternalRequestTraceSource source = ExternalRequestTraceSource::kNone;
};

const char* TraceEventKindName(TraceEventKind event);

const char* OperationKindName(OperationKind operation);

const char* ExternalRequestTraceSourceName(ExternalRequestTraceSource source);

void SetCurrentExternalRequestTraceContext(std::uint64_t op_id,
                                           const std::string& trace_id);

void ClearCurrentExternalRequestTraceContext();

ExternalRequestTraceContext CurrentExternalRequestTraceContext();

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_TRACE_PER_REQUEST_TRACE_H
