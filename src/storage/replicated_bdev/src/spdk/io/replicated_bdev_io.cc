#include "io/replicated_bdev_io.h"

#include <algorithm>
#include <cerrno>
#include <cstddef>
#include <cstdio>
#include <cstring>

#include "channel/replicated_bdev_channel.h"
#include "device/replicated_bdev_device.h"
#include "metrics/replicated_bdev_metrics.h"
#include "monitor/replicated_bdev_monitor.h"
#include "spdk/bdev.h"
#include "spdk/bdev_module.h"
#include "spdk/env.h"
#include "spdk/thread.h"
#include "trace/replicated_bdev_trace.h"

namespace replicated_bdev {

namespace {

ByteCount ParentIoBytes(const spdk_bdev_io* bdev_io) {
  return bdev_io->u.bdev.num_blocks * bdev_io->bdev->blocklen;
}

DeviceOffset ParentOffsetBlocks(const spdk_bdev_io* bdev_io) {
  return bdev_io->u.bdev.offset_blocks;
}

DeviceSize ParentNumBlocks(const spdk_bdev_io* bdev_io) {
  return bdev_io->u.bdev.num_blocks;
}

void InitExtIoOpts(spdk_bdev_io* bdev_io, spdk_bdev_ext_io_opts* opts) {
  std::memset(opts, 0, sizeof(*opts));
  opts->size = sizeof(*opts);
  opts->memory_domain = bdev_io->u.bdev.memory_domain;
  opts->memory_domain_ctx = bdev_io->u.bdev.memory_domain_ctx;
  opts->metadata = bdev_io->u.bdev.md_buf;
}

ReplicatedBdevIo* IoContext(spdk_bdev_io* bdev_io) {
  return reinterpret_cast<ReplicatedBdevIo*>(bdev_io->driver_ctx);
}

void InitIoContext(ReplicatedBdevIo* ctx,
                   ReplicatedBdevDevice* device,
                   ReplicatedBdevChannel* channel,
                   spdk_bdev_io* parent_io,
                   OperationKind kind,
                   std::uint32_t expected_success_count) {
  ctx->device = device;
  ctx->channel = channel;
  ctx->parent_io = parent_io;
  ctx->kind = kind;
  ctx->pending = 0;
  ctx->success_count = 0;
  ctx->expected_success_count = expected_success_count;
  ctx->read_attempts = 0;
  ctx->submitting = false;
  ctx->failed = false;
  ctx->nomem = false;
  ctx->user_bytes = ParentIoBytes(parent_io);
  ctx->replicated_bytes = 0;
  ctx->start_tsc = spdk_get_ticks();
  ctx->trace_id = device->trace.AllocateTraceId();
  const auto external_trace = CurrentExternalRequestTraceContext();
  ctx->request_op_id = external_trace.op_id;
  ctx->request_attribution_source = external_trace.source;
  ctx->request_trace_id = {};
  if (!external_trace.trace_id.empty()) {
    std::snprintf(ctx->request_trace_id.data(), ctx->request_trace_id.size(),
                  "%s", external_trace.trace_id.c_str());
  }
  if (device->monitor.attribution_enabled()) {
    ResetReplicatedBdevMonitorIoState(ctx);
    ctx->monitor_replica_count = static_cast<std::uint32_t>(
        std::min<std::size_t>(device->replicas.size(),
                              kReplicatedBdevMonitorMaxReplicas));
  } else {
    ctx->monitor_replica_count = 0;
    ctx->monitor_first_child_submit_tsc = 0;
  }
}

const char* ReplicaBdevName(const ReplicatedBdevIo* ctx,
                            std::size_t replica_index) {
  if (ctx == nullptr || ctx->device == nullptr ||
      replica_index >= ctx->device->replicas.size()) {
    return "";
  }
  auto* bdev = ctx->device->replicas[replica_index].bdev;
  return bdev == nullptr ? "" : spdk_bdev_get_name(bdev);
}

std::int32_t ReplicaIndexByBdev(const ReplicatedBdevIo* ctx,
                                const spdk_bdev* bdev) {
  if (ctx == nullptr || ctx->device == nullptr || bdev == nullptr) {
    return -1;
  }
  for (std::size_t i = 0; i < ctx->device->replicas.size(); ++i) {
    if (ctx->device->replicas[i].bdev == bdev) {
      return static_cast<std::int32_t>(i);
    }
  }
  return -1;
}

void RecordTrace(ReplicatedBdevIo* ctx,
                 TraceEventKind event,
                 std::int32_t replica_index,
                 const char* bdev_name,
                 bool success,
                 int rc,
                 std::uint64_t tsc) {
  if (ctx == nullptr || ctx->trace_id == 0) {
    return;
  }

  PerRequestTraceEvent trace_event;
  trace_event.trace_id = ctx->trace_id;
  trace_event.request_op_id = ctx->request_op_id;
  trace_event.request_trace_id = ctx->request_trace_id.data();
  trace_event.attribution_source = ctx->request_attribution_source;
  trace_event.event = event;
  trace_event.operation = ctx->kind;
  trace_event.offset_blocks = ParentOffsetBlocks(ctx->parent_io);
  trace_event.num_blocks = ParentNumBlocks(ctx->parent_io);
  trace_event.bytes = ctx->user_bytes;
  trace_event.replica_index = replica_index;
  trace_event.bdev_name = bdev_name == nullptr ? "" : bdev_name;
  trace_event.success = success;
  trace_event.rc = rc;
  trace_event.tsc = tsc;
  ctx->device->trace.Record(trace_event);
}

void RecordTraceNow(ReplicatedBdevIo* ctx,
                    TraceEventKind event,
                    std::int32_t replica_index,
                    const char* bdev_name,
                    bool success,
                    int rc) {
  RecordTrace(ctx, event, replica_index, bdev_name, success, rc,
              spdk_get_ticks());
}

void MarkSubmitFailure(ReplicatedBdevIo* ctx, int rc) {
  if (rc == -ENOMEM) {
    ctx->nomem = true;
  } else {
    ctx->failed = true;
  }
}

void CompleteParentIfReady(ReplicatedBdevIo* ctx) {
  if (ctx->submitting || ctx->pending != 0) {
    return;
  }

  const bool success =
      !ctx->failed && ctx->success_count >= ctx->expected_success_count;
  const auto completion_tsc = spdk_get_ticks();
  RecordMonitorParentComplete(ctx, success, completion_tsc);
  RecordSpdkBdevIoResult(ctx->device, ctx->kind, success, ctx->user_bytes,
                         ctx->replicated_bytes, ctx->start_tsc);
  RecordTrace(ctx, TraceEventKind::kParentComplete, -1,
              ctx->device->options.name.c_str(), success, 0, completion_tsc);

  auto status = SPDK_BDEV_IO_STATUS_SUCCESS;
  if (!success) {
    status = ctx->nomem ? SPDK_BDEV_IO_STATUS_NOMEM
                        : SPDK_BDEV_IO_STATUS_FAILED;
  }
  spdk_bdev_io_complete(ctx->parent_io, status);
}

std::size_t ReadReplicaIndex(const ReplicatedBdevIo* ctx) {
  return (ctx->device->read_replica_index + ctx->read_attempts) %
         ctx->device->replicas.size();
}

bool SubmitNextReadAttempt(ReplicatedBdevIo* ctx);

bool OperationReplicatesLogicalBytes(OperationKind kind) {
  return kind == OperationKind::kWrite ||
         kind == OperationKind::kWriteZeroes ||
         kind == OperationKind::kUnmap;
}

void ChildReadComplete(spdk_bdev_io* child_io, bool success, void* cb_arg) {
  auto* parent_io = static_cast<spdk_bdev_io*>(cb_arg);
  auto* ctx = IoContext(parent_io);
  std::int32_t replica_index = -1;
  const char* bdev_name = "";

  if (child_io != nullptr) {
    const auto completion_tsc = spdk_get_ticks();
    replica_index = ReplicaIndexByBdev(ctx, child_io->bdev);
    if (replica_index >= 0) {
      bdev_name = ReplicaBdevName(ctx, static_cast<std::size_t>(replica_index));
      RecordMonitorChildComplete(ctx, static_cast<std::uint32_t>(replica_index),
                                 success, completion_tsc);
    }
    RecordTrace(ctx, TraceEventKind::kChildComplete, replica_index,
                bdev_name, success, 0, completion_tsc);
    spdk_bdev_free_io(child_io);
  }
  ctx->pending--;

  if (success) {
    ctx->success_count = 1;
    CompleteParentIfReady(ctx);
    return;
  }

  if (ctx->read_attempts < ctx->device->replicas.size()) {
    if (replica_index >= 0) {
      RecordMonitorReadRetry(ctx, static_cast<std::uint32_t>(replica_index));
    }
    RecordTraceNow(ctx, TraceEventKind::kReadRetry, replica_index, bdev_name,
                   false, 0);
  }
  if (SubmitNextReadAttempt(ctx)) {
    return;
  }

  ctx->failed = true;
  CompleteParentIfReady(ctx);
}

bool SubmitNextReadAttempt(ReplicatedBdevIo* ctx) {
  spdk_bdev_ext_io_opts io_opts;
  InitExtIoOpts(ctx->parent_io, &io_opts);

  while (ctx->read_attempts < ctx->device->replicas.size()) {
    const auto replica_index = ReadReplicaIndex(ctx);
    ctx->read_attempts++;
    ctx->pending++;

    auto& replica = ctx->device->replicas[replica_index];
    auto* child_channel = ctx->channel->replica_channels[replica_index];
    const auto submit_tsc = spdk_get_ticks();
    RecordMonitorChildSubmit(ctx, static_cast<std::uint32_t>(replica_index),
                             submit_tsc);
    RecordTrace(ctx, TraceEventKind::kChildSubmit,
                static_cast<std::int32_t>(replica_index),
                ReplicaBdevName(ctx, replica_index), true, 0, submit_tsc);
    const int rc = spdk_bdev_readv_blocks_ext(
        replica.desc, child_channel, ctx->parent_io->u.bdev.iovs,
        ctx->parent_io->u.bdev.iovcnt, ctx->parent_io->u.bdev.offset_blocks,
        ctx->parent_io->u.bdev.num_blocks, ChildReadComplete, ctx->parent_io,
        &io_opts);
    if (rc == 0) {
      return true;
    }

    const auto fail_tsc = spdk_get_ticks();
    RecordMonitorChildSubmitFailure(ctx,
                                    static_cast<std::uint32_t>(replica_index));
    RecordTrace(ctx, TraceEventKind::kChildSubmitFail,
                static_cast<std::int32_t>(replica_index),
                ReplicaBdevName(ctx, replica_index), false, rc, fail_tsc);
    ctx->pending--;
    if (rc == -ENOMEM) {
      ctx->nomem = true;
    }
  }

  return false;
}

void ReadGetBufComplete(spdk_io_channel* /*ch*/,
                        spdk_bdev_io* bdev_io,
                        bool success) {
  auto* ctx = IoContext(bdev_io);
  RecordTraceNow(ctx, TraceEventKind::kReadGetBufDone, -1,
                 ctx->device->options.name.c_str(), success, 0);
  if (!success) {
    ctx->failed = true;
    CompleteParentIfReady(ctx);
    return;
  }

  ctx->submitting = true;
  SubmitNextReadAttempt(ctx);
  ctx->submitting = false;
  CompleteParentIfReady(ctx);
}

void ChildFanoutComplete(spdk_bdev_io* child_io, bool success, void* cb_arg) {
  auto* parent_io = static_cast<spdk_bdev_io*>(cb_arg);
  auto* ctx = IoContext(parent_io);
  std::int32_t replica_index = -1;
  const char* bdev_name = "";

  if (child_io != nullptr) {
    const auto completion_tsc = spdk_get_ticks();
    replica_index = ReplicaIndexByBdev(ctx, child_io->bdev);
    if (replica_index >= 0) {
      bdev_name = ReplicaBdevName(ctx, static_cast<std::size_t>(replica_index));
      RecordMonitorChildComplete(ctx, static_cast<std::uint32_t>(replica_index),
                                 success, completion_tsc);
    }
    RecordTrace(ctx, TraceEventKind::kChildComplete, replica_index,
                bdev_name, success, 0, completion_tsc);
    spdk_bdev_free_io(child_io);
  }

  if (success) {
    ctx->success_count++;
    if (OperationReplicatesLogicalBytes(ctx->kind)) {
      ctx->replicated_bytes += ctx->user_bytes;
    }
  } else {
    ctx->failed = true;
  }

  ctx->pending--;
  CompleteParentIfReady(ctx);
}

void SubmitWriteFanout(ReplicatedBdevIo* ctx) {
  spdk_bdev_ext_io_opts io_opts;
  InitExtIoOpts(ctx->parent_io, &io_opts);

  const auto count = ctx->device->required_replica_count;
  for (std::size_t i = 0; i < count; ++i) {
    auto& replica = ctx->device->replicas[i];
    auto* child_channel = ctx->channel->replica_channels[i];
    ctx->pending++;

    const auto submit_tsc = spdk_get_ticks();
    RecordMonitorChildSubmit(ctx, static_cast<std::uint32_t>(i), submit_tsc);
    RecordTrace(ctx, TraceEventKind::kChildSubmit,
                static_cast<std::int32_t>(i), ReplicaBdevName(ctx, i), true, 0,
                submit_tsc);
    const int rc = spdk_bdev_writev_blocks_ext(
        replica.desc, child_channel, ctx->parent_io->u.bdev.iovs,
        ctx->parent_io->u.bdev.iovcnt, ctx->parent_io->u.bdev.offset_blocks,
        ctx->parent_io->u.bdev.num_blocks, ChildFanoutComplete,
        ctx->parent_io, &io_opts);
    if (rc != 0) {
      const auto fail_tsc = spdk_get_ticks();
      RecordMonitorChildSubmitFailure(ctx, static_cast<std::uint32_t>(i));
      RecordTrace(ctx, TraceEventKind::kChildSubmitFail,
                  static_cast<std::int32_t>(i), ReplicaBdevName(ctx, i),
                  false, rc, fail_tsc);
      ctx->pending--;
      MarkSubmitFailure(ctx, rc);
    }
  }
}

void SubmitFlushFanout(ReplicatedBdevIo* ctx) {
  const auto count = ctx->device->required_replica_count;
  for (std::size_t i = 0; i < count; ++i) {
    auto& replica = ctx->device->replicas[i];
    auto* child_channel = ctx->channel->replica_channels[i];
    ctx->pending++;

    const auto submit_tsc = spdk_get_ticks();
    RecordMonitorChildSubmit(ctx, static_cast<std::uint32_t>(i), submit_tsc);
    RecordTrace(ctx, TraceEventKind::kChildSubmit,
                static_cast<std::int32_t>(i), ReplicaBdevName(ctx, i), true, 0,
                submit_tsc);
    const int rc = spdk_bdev_flush_blocks(
        replica.desc, child_channel, ctx->parent_io->u.bdev.offset_blocks,
        ctx->parent_io->u.bdev.num_blocks, ChildFanoutComplete,
        ctx->parent_io);
    if (rc != 0) {
      const auto fail_tsc = spdk_get_ticks();
      RecordMonitorChildSubmitFailure(ctx, static_cast<std::uint32_t>(i));
      RecordTrace(ctx, TraceEventKind::kChildSubmitFail,
                  static_cast<std::int32_t>(i), ReplicaBdevName(ctx, i),
                  false, rc, fail_tsc);
      ctx->pending--;
      MarkSubmitFailure(ctx, rc);
    }
  }
}

void SubmitWriteZeroesFanout(ReplicatedBdevIo* ctx) {
  const auto count = ctx->device->required_replica_count;
  for (std::size_t i = 0; i < count; ++i) {
    auto& replica = ctx->device->replicas[i];
    auto* child_channel = ctx->channel->replica_channels[i];
    ctx->pending++;

    const auto submit_tsc = spdk_get_ticks();
    RecordMonitorChildSubmit(ctx, static_cast<std::uint32_t>(i), submit_tsc);
    RecordTrace(ctx, TraceEventKind::kChildSubmit,
                static_cast<std::int32_t>(i), ReplicaBdevName(ctx, i), true, 0,
                submit_tsc);
    const int rc = spdk_bdev_write_zeroes_blocks(
        replica.desc, child_channel, ctx->parent_io->u.bdev.offset_blocks,
        ctx->parent_io->u.bdev.num_blocks, ChildFanoutComplete,
        ctx->parent_io);
    if (rc != 0) {
      const auto fail_tsc = spdk_get_ticks();
      RecordMonitorChildSubmitFailure(ctx, static_cast<std::uint32_t>(i));
      RecordTrace(ctx, TraceEventKind::kChildSubmitFail,
                  static_cast<std::int32_t>(i), ReplicaBdevName(ctx, i),
                  false, rc, fail_tsc);
      ctx->pending--;
      MarkSubmitFailure(ctx, rc);
    }
  }
}

void SubmitUnmapFanout(ReplicatedBdevIo* ctx) {
  const auto count = ctx->device->required_replica_count;
  for (std::size_t i = 0; i < count; ++i) {
    auto& replica = ctx->device->replicas[i];
    auto* child_channel = ctx->channel->replica_channels[i];
    ctx->pending++;

    const auto submit_tsc = spdk_get_ticks();
    RecordMonitorChildSubmit(ctx, static_cast<std::uint32_t>(i), submit_tsc);
    RecordTrace(ctx, TraceEventKind::kChildSubmit,
                static_cast<std::int32_t>(i), ReplicaBdevName(ctx, i), true, 0,
                submit_tsc);
    const int rc = spdk_bdev_unmap_blocks(
        replica.desc, child_channel, ctx->parent_io->u.bdev.offset_blocks,
        ctx->parent_io->u.bdev.num_blocks, ChildFanoutComplete,
        ctx->parent_io);
    if (rc != 0) {
      const auto fail_tsc = spdk_get_ticks();
      RecordMonitorChildSubmitFailure(ctx, static_cast<std::uint32_t>(i));
      RecordTrace(ctx, TraceEventKind::kChildSubmitFail,
                  static_cast<std::int32_t>(i), ReplicaBdevName(ctx, i),
                  false, rc, fail_tsc);
      ctx->pending--;
      MarkSubmitFailure(ctx, rc);
    }
  }
}

}  // namespace

void SubmitReplicatedBdevRequest(spdk_io_channel* ch, spdk_bdev_io* bdev_io) {
  auto* device = DeviceFromBdev(bdev_io->bdev);
  auto* channel = static_cast<ReplicatedBdevChannel*>(
      spdk_io_channel_get_ctx(ch));
  auto* ctx = IoContext(bdev_io);

  switch (static_cast<enum spdk_bdev_io_type>(bdev_io->type)) {
    case SPDK_BDEV_IO_TYPE_READ:
      InitIoContext(ctx, device, channel, bdev_io, OperationKind::kRead, 1);
      RecordTrace(ctx, TraceEventKind::kParentSubmit, -1,
                  device->options.name.c_str(), true, 0, ctx->start_tsc);
      spdk_bdev_io_get_buf(bdev_io, ReadGetBufComplete,
                           ParentIoBytes(bdev_io));
      return;
    case SPDK_BDEV_IO_TYPE_WRITE:
      InitIoContext(ctx, device, channel, bdev_io, OperationKind::kWrite,
                    static_cast<std::uint32_t>(device->required_replica_count));
      RecordTrace(ctx, TraceEventKind::kParentSubmit, -1,
                  device->options.name.c_str(), true, 0, ctx->start_tsc);
      ctx->submitting = true;
      SubmitWriteFanout(ctx);
      ctx->submitting = false;
      CompleteParentIfReady(ctx);
      return;
    case SPDK_BDEV_IO_TYPE_FLUSH:
      InitIoContext(ctx, device, channel, bdev_io, OperationKind::kFlush,
                    static_cast<std::uint32_t>(device->required_replica_count));
      RecordTrace(ctx, TraceEventKind::kParentSubmit, -1,
                  device->options.name.c_str(), true, 0, ctx->start_tsc);
      ctx->submitting = true;
      SubmitFlushFanout(ctx);
      ctx->submitting = false;
      CompleteParentIfReady(ctx);
      return;
    case SPDK_BDEV_IO_TYPE_WRITE_ZEROES:
      InitIoContext(ctx, device, channel, bdev_io,
                    OperationKind::kWriteZeroes,
                    static_cast<std::uint32_t>(device->required_replica_count));
      RecordTrace(ctx, TraceEventKind::kParentSubmit, -1,
                  device->options.name.c_str(), true, 0, ctx->start_tsc);
      ctx->submitting = true;
      SubmitWriteZeroesFanout(ctx);
      ctx->submitting = false;
      CompleteParentIfReady(ctx);
      return;
    case SPDK_BDEV_IO_TYPE_UNMAP:
      InitIoContext(ctx, device, channel, bdev_io, OperationKind::kUnmap,
                    static_cast<std::uint32_t>(device->required_replica_count));
      RecordTrace(ctx, TraceEventKind::kParentSubmit, -1,
                  device->options.name.c_str(), true, 0, ctx->start_tsc);
      ctx->submitting = true;
      SubmitUnmapFanout(ctx);
      ctx->submitting = false;
      CompleteParentIfReady(ctx);
      return;
    default:
      spdk_bdev_io_complete(bdev_io, SPDK_BDEV_IO_STATUS_FAILED);
      return;
  }
}

}  // namespace replicated_bdev
