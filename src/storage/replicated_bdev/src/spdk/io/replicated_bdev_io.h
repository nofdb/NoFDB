#ifndef REPLICATED_BDEV_SRC_SPDK_IO_REPLICATED_BDEV_IO_H
#define REPLICATED_BDEV_SRC_SPDK_IO_REPLICATED_BDEV_IO_H

#include <array>
#include <cstdint>

#include "replicated_bdev/common/types.h"
#include "replicated_bdev/monitor/attribution_monitor.h"
#include "replicated_bdev/operation/io_result.h"
#include "replicated_bdev/trace/per_request_trace.h"

struct spdk_bdev_io;
struct spdk_io_channel;

namespace replicated_bdev {

struct ReplicatedBdevChannel;
struct ReplicatedBdevDevice;

struct ReplicatedBdevIo {
  ReplicatedBdevDevice* device = nullptr;
  ReplicatedBdevChannel* channel = nullptr;
  spdk_bdev_io* parent_io = nullptr;
  OperationKind kind = OperationKind::kRead;
  std::uint32_t pending = 0;
  std::uint32_t success_count = 0;
  std::uint32_t expected_success_count = 0;
  std::uint32_t read_attempts = 0;
  bool submitting = false;
  bool failed = false;
  bool nomem = false;
  ByteCount user_bytes = 0;
  ByteCount replicated_bytes = 0;
  std::uint64_t start_tsc = 0;
  std::uint64_t trace_id = 0;
  std::uint64_t request_op_id = 0;
  std::array<char, 128> request_trace_id = {};
  ExternalRequestTraceSource request_attribution_source =
      ExternalRequestTraceSource::kNone;
  std::uint32_t monitor_replica_count = 0;
  std::uint64_t monitor_first_child_submit_tsc = 0;
  std::array<std::uint64_t, kReplicatedBdevMonitorMaxReplicas>
      monitor_child_submit_tsc = {};
  std::array<std::uint64_t, kReplicatedBdevMonitorMaxReplicas>
      monitor_child_complete_tsc = {};
  std::array<bool, kReplicatedBdevMonitorMaxReplicas> monitor_child_success =
      {};
};

void SubmitReplicatedBdevRequest(spdk_io_channel* ch, spdk_bdev_io* bdev_io);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SRC_SPDK_IO_REPLICATED_BDEV_IO_H
