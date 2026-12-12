#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "replicated_bdev/spdk/replicated_bdev.h"
#include "spdk/bdev.h"
#include "spdk/env.h"
#include "spdk/event.h"
#include "spdk/string.h"
#include "spdk/uuid.h"

extern "C" {
#include "bdev_malloc.h"
}

namespace {

constexpr char kReplicatedName[] = "ReplicatedSmoke0";
constexpr std::uint32_t kBlockSize = 4096;
constexpr std::uint64_t kBlockCount = 1024;

struct SmokeContext {
  std::vector<std::string> replica_names = {"SmokeReplica0", "SmokeReplica1",
                                            "SmokeReplica2"};
  spdk_bdev_desc* desc = nullptr;
  spdk_io_channel* channel = nullptr;
  spdk_bdev* bdev = nullptr;
  void* write_buf = nullptr;
  void* read_buf = nullptr;
  std::uint32_t io_size = kBlockSize;
  bool expect_zero_read = false;
  bool write_zeroes_supported = false;
  bool unmap_supported = false;
  int delete_children_pending = 0;
  bool failed = false;
};

void StopWithFailure(SmokeContext* ctx, const char* step, int rc) {
  ctx->failed = true;
  std::printf("SMOKE_FAIL step=%s rc=%d\n", step, rc);
  if (ctx->channel != nullptr) {
    spdk_put_io_channel(ctx->channel);
    ctx->channel = nullptr;
  }
  if (ctx->desc != nullptr) {
    spdk_bdev_close(ctx->desc);
    ctx->desc = nullptr;
  }
  if (ctx->write_buf != nullptr) {
    spdk_dma_free(ctx->write_buf);
    ctx->write_buf = nullptr;
  }
  if (ctx->read_buf != nullptr) {
    spdk_dma_free(ctx->read_buf);
    ctx->read_buf = nullptr;
  }
  spdk_app_stop(rc == 0 ? -1 : rc);
}

void ChildDeleteComplete(void* cb_arg, int rc) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  if (rc != 0) {
    std::printf("SMOKE_FAIL step=delete_child rc=%d\n", rc);
    ctx->failed = true;
  }

  ctx->delete_children_pending--;
  if (ctx->delete_children_pending == 0) {
    std::printf("SMOKE_PASS step=delete_children\n");
    spdk_app_stop(ctx->failed ? -1 : 0);
  }
}

void DeleteChildren(SmokeContext* ctx) {
  ctx->delete_children_pending = static_cast<int>(ctx->replica_names.size());
  for (const auto& name : ctx->replica_names) {
    delete_malloc_disk(name.c_str(), ChildDeleteComplete, ctx);
  }
}

void ReplicatedDeleteComplete(void* cb_arg, int rc) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  if (rc != 0) {
    StopWithFailure(ctx, "delete_replicated_bdev", rc);
    return;
  }
  std::printf("SMOKE_PASS step=delete_replicated_bdev\n");
  DeleteChildren(ctx);
}

const replicated_bdev::MonitorOperationSnapshot* FindMonitorOperation(
    const replicated_bdev::ReplicatedBdevMonitorSnapshot& snapshot,
    replicated_bdev::OperationKind kind) {
  for (const auto& operation : snapshot.operations) {
    if (operation.operation == kind) {
      return &operation;
    }
  }
  return nullptr;
}

void FinishIoPath(SmokeContext* ctx) {
  const std::uint64_t expected_read_ops =
      ctx->write_zeroes_supported ? 2 : 1;
  const std::uint64_t expected_write_zeroes_ops =
      ctx->write_zeroes_supported ? 1 : 0;
  const std::uint64_t expected_unmap_ops = ctx->unmap_supported ? 1 : 0;
  replicated_bdev::ReplicationMetricsSnapshot snapshot;
  auto status =
      replicated_bdev::GetSpdkReplicatedBdevMetrics(kReplicatedName, &snapshot);
  if (!status.ok()) {
    std::printf("SMOKE_FAIL step=get_metrics message=%s\n",
                status.message().c_str());
    StopWithFailure(ctx, "get_metrics", -EIO);
    return;
  }

  std::printf(
      "SMOKE_METRICS read_ops=%lu write_ops=%lu flush_ops=%lu "
      "write_zeroes_ops=%lu unmap_ops=%lu "
      "user_read_bytes=%lu user_write_bytes=%lu replicated_write_bytes=%lu "
      "user_write_zeroes_bytes=%lu replicated_write_zeroes_bytes=%lu "
      "user_unmap_bytes=%lu replicated_unmap_bytes=%lu "
      "failed_ops=%lu\n",
      snapshot.read_ops, snapshot.write_ops, snapshot.flush_ops,
      snapshot.write_zeroes_ops, snapshot.unmap_ops,
      snapshot.user_read_bytes, snapshot.user_write_bytes,
      snapshot.replicated_write_bytes, snapshot.user_write_zeroes_bytes,
      snapshot.replicated_write_zeroes_bytes, snapshot.user_unmap_bytes,
      snapshot.replicated_unmap_bytes, snapshot.failed_ops);

  if (snapshot.read_ops != expected_read_ops || snapshot.write_ops != 1 ||
      snapshot.flush_ops != 1 ||
      snapshot.write_zeroes_ops != expected_write_zeroes_ops ||
      snapshot.unmap_ops != expected_unmap_ops || snapshot.failed_ops != 0 ||
      snapshot.user_read_bytes != ctx->io_size * expected_read_ops ||
      snapshot.user_write_bytes != ctx->io_size ||
      snapshot.replicated_write_bytes != ctx->io_size * 3 ||
      snapshot.user_write_zeroes_bytes !=
          ctx->io_size * expected_write_zeroes_ops ||
      snapshot.replicated_write_zeroes_bytes !=
          ctx->io_size * expected_write_zeroes_ops * 3 ||
      snapshot.user_unmap_bytes != ctx->io_size * expected_unmap_ops ||
      snapshot.replicated_unmap_bytes !=
          ctx->io_size * expected_unmap_ops * 3) {
    StopWithFailure(ctx, "metrics_validation", -EIO);
    return;
  }
  std::printf("SMOKE_PASS step=metrics_validation\n");

  replicated_bdev::ReplicatedBdevMonitorSnapshot monitor;
  status =
      replicated_bdev::GetSpdkReplicatedBdevMonitor(kReplicatedName, &monitor);
  if (!status.ok()) {
    std::printf("SMOKE_FAIL step=get_monitor message=%s\n",
                status.message().c_str());
    StopWithFailure(ctx, "get_monitor", -EIO);
    return;
  }

  const auto* read_monitor = FindMonitorOperation(
      monitor, replicated_bdev::OperationKind::kRead);
  const auto* write_monitor = FindMonitorOperation(
      monitor, replicated_bdev::OperationKind::kWrite);
  const auto* flush_monitor = FindMonitorOperation(
      monitor, replicated_bdev::OperationKind::kFlush);
  const auto* write_zeroes_monitor = FindMonitorOperation(
      monitor, replicated_bdev::OperationKind::kWriteZeroes);
  const auto* unmap_monitor = FindMonitorOperation(
      monitor, replicated_bdev::OperationKind::kUnmap);
  std::uint64_t child_ops = 0;
  for (const auto& replica : monitor.replica_operations) {
    child_ops += replica.child_ops;
  }

  std::printf(
      "SMOKE_MONITOR enabled=%d replicas=%u read_parent_ops=%lu "
      "write_parent_ops=%lu flush_parent_ops=%lu write_zeroes_parent_ops=%lu "
      "unmap_parent_ops=%lu child_ops=%lu "
      "write_overhead_samples=%lu trace_events=%lu trace_dropped=%lu\n",
      monitor.attribution_enabled ? 1 : 0, monitor.replica_count,
      read_monitor == nullptr ? 0 : read_monitor->parent_ops,
      write_monitor == nullptr ? 0 : write_monitor->parent_ops,
      flush_monitor == nullptr ? 0 : flush_monitor->parent_ops,
      write_zeroes_monitor == nullptr ? 0 : write_zeroes_monitor->parent_ops,
      unmap_monitor == nullptr ? 0 : unmap_monitor->parent_ops, child_ops,
      write_monitor == nullptr
          ? 0
          : write_monitor->replicated_overhead_latency.total_count,
      monitor.trace_event_count, monitor.trace_dropped_events);
  const std::uint64_t expected_child_ops =
      expected_read_ops + 3 + 3 + expected_write_zeroes_ops * 3 +
      expected_unmap_ops * 3;
  if (!monitor.attribution_enabled || monitor.replica_count != 3 ||
      read_monitor == nullptr || write_monitor == nullptr ||
      flush_monitor == nullptr || write_zeroes_monitor == nullptr ||
      unmap_monitor == nullptr ||
      read_monitor->parent_ops != expected_read_ops ||
      write_monitor->parent_ops != 1 || flush_monitor->parent_ops != 1 ||
      write_zeroes_monitor->parent_ops != expected_write_zeroes_ops ||
      unmap_monitor->parent_ops != expected_unmap_ops ||
      read_monitor->parent_failed_ops != 0 ||
      write_monitor->parent_failed_ops != 0 ||
      flush_monitor->parent_failed_ops != 0 ||
      write_zeroes_monitor->parent_failed_ops != 0 ||
      unmap_monitor->parent_failed_ops != 0 ||
      write_monitor->replicated_bytes != ctx->io_size * 3 ||
      write_zeroes_monitor->replicated_bytes !=
          ctx->io_size * expected_write_zeroes_ops * 3 ||
      unmap_monitor->replicated_bytes != ctx->io_size * expected_unmap_ops * 3 ||
      read_monitor->critical_child_latency.total_count == 0 ||
      write_monitor->critical_child_latency.total_count == 0 ||
      flush_monitor->critical_child_latency.total_count == 0 ||
      write_monitor->replicated_overhead_latency.total_count == 0 ||
      child_ops < expected_child_ops) {
    StopWithFailure(ctx, "monitor_validation", -EIO);
    return;
  }
  std::printf("SMOKE_PASS step=monitor_validation\n");

  replicated_bdev::PerRequestTraceSnapshot trace;
  status = replicated_bdev::GetSpdkReplicatedBdevTrace(kReplicatedName, &trace);
  if (!status.ok()) {
    std::printf("SMOKE_FAIL step=get_trace message=%s\n",
                status.message().c_str());
    StopWithFailure(ctx, "get_trace", -EIO);
    return;
  }
  std::printf("SMOKE_TRACE enabled=%d events=%lu dropped=%lu ticks_hz=%lu\n",
              trace.enabled ? 1 : 0,
              static_cast<unsigned long>(trace.events.size()),
              static_cast<unsigned long>(trace.dropped_events),
              static_cast<unsigned long>(trace.ticks_hz));
  if (!trace.enabled || trace.events.empty() || trace.dropped_events != 0) {
    StopWithFailure(ctx, "trace_validation", -EIO);
    return;
  }
  std::printf("SMOKE_PASS step=trace_validation\n");

  spdk_put_io_channel(ctx->channel);
  ctx->channel = nullptr;
  spdk_bdev_close(ctx->desc);
  ctx->desc = nullptr;
  spdk_dma_free(ctx->write_buf);
  ctx->write_buf = nullptr;
  spdk_dma_free(ctx->read_buf);
  ctx->read_buf = nullptr;

  const int rc = replicated_bdev::DeleteSpdkReplicatedBdev(
      kReplicatedName, ReplicatedDeleteComplete, ctx);
  if (rc != 0) {
    StopWithFailure(ctx, "submit_delete_replicated_bdev", rc);
  }
}

void SubmitWriteZeroes(SmokeContext* ctx);
void SubmitUnmap(SmokeContext* ctx);

void ReadComplete(spdk_bdev_io* bdev_io, bool success, void* cb_arg) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  spdk_bdev_free_io(bdev_io);

  if (!success) {
    StopWithFailure(ctx, "read", -EIO);
    return;
  }
  if (ctx->expect_zero_read) {
    const auto* bytes = static_cast<const std::uint8_t*>(ctx->read_buf);
    for (std::uint32_t i = 0; i < ctx->io_size; ++i) {
      if (bytes[i] != 0) {
        StopWithFailure(ctx, "write_zeroes_read_verify", -EIO);
        return;
      }
    }
    std::printf("SMOKE_PASS step=write_zeroes_read_verify\n");
    SubmitUnmap(ctx);
    return;
  } else {
    if (std::memcmp(ctx->write_buf, ctx->read_buf, ctx->io_size) != 0) {
      StopWithFailure(ctx, "read_verify", -EIO);
      return;
    }
    std::printf("SMOKE_PASS step=read_verify\n");
    SubmitWriteZeroes(ctx);
    return;
  }
}

void SubmitRead(SmokeContext* ctx, bool expect_zero) {
  ctx->expect_zero_read = expect_zero;
  std::memset(ctx->read_buf, 0, ctx->io_size);
  const int rc = spdk_bdev_read(ctx->desc, ctx->channel, ctx->read_buf, 0,
                                ctx->io_size, ReadComplete, ctx);
  if (rc != 0) {
    StopWithFailure(ctx, "submit_read", rc);
  }
}

void UnmapComplete(spdk_bdev_io* bdev_io, bool success, void* cb_arg) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  spdk_bdev_free_io(bdev_io);

  if (!success) {
    StopWithFailure(ctx, "unmap", -EIO);
    return;
  }
  std::printf("SMOKE_PASS step=unmap\n");
  FinishIoPath(ctx);
}

void SubmitUnmap(SmokeContext* ctx) {
  if (!ctx->unmap_supported) {
    std::printf("SMOKE_SKIP step=unmap unsupported=1\n");
    FinishIoPath(ctx);
    return;
  }
  const int rc = spdk_bdev_unmap(ctx->desc, ctx->channel, 0, ctx->io_size,
                                 UnmapComplete, ctx);
  if (rc != 0) {
    StopWithFailure(ctx, "submit_unmap", rc);
  }
}

void WriteZeroesComplete(spdk_bdev_io* bdev_io, bool success, void* cb_arg) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  spdk_bdev_free_io(bdev_io);

  if (!success) {
    StopWithFailure(ctx, "write_zeroes", -EIO);
    return;
  }
  std::printf("SMOKE_PASS step=write_zeroes\n");
  SubmitRead(ctx, true);
}

void SubmitWriteZeroes(SmokeContext* ctx) {
  if (!ctx->write_zeroes_supported) {
    std::printf("SMOKE_SKIP step=write_zeroes unsupported=1\n");
    SubmitUnmap(ctx);
    return;
  }
  const int rc = spdk_bdev_write_zeroes(ctx->desc, ctx->channel, 0,
                                        ctx->io_size, WriteZeroesComplete, ctx);
  if (rc != 0) {
    StopWithFailure(ctx, "submit_write_zeroes", rc);
  }
}

void FlushComplete(spdk_bdev_io* bdev_io, bool success, void* cb_arg) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  spdk_bdev_free_io(bdev_io);

  if (!success) {
    StopWithFailure(ctx, "flush", -EIO);
    return;
  }
  std::printf("SMOKE_PASS step=flush\n");
  SubmitRead(ctx, false);
}

void SubmitFlush(SmokeContext* ctx) {
  const int rc = spdk_bdev_flush(ctx->desc, ctx->channel, 0, ctx->io_size,
                                 FlushComplete, ctx);
  if (rc != 0) {
    StopWithFailure(ctx, "submit_flush", rc);
  }
}

void WriteComplete(spdk_bdev_io* bdev_io, bool success, void* cb_arg) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  spdk_bdev_free_io(bdev_io);

  if (!success) {
    StopWithFailure(ctx, "write", -EIO);
    return;
  }
  std::printf("SMOKE_PASS step=write\n");
  SubmitFlush(ctx);
}

void SubmitWrite(SmokeContext* ctx) {
  const int rc = spdk_bdev_write(ctx->desc, ctx->channel, ctx->write_buf, 0,
                                 ctx->io_size, WriteComplete, ctx);
  if (rc != 0) {
    StopWithFailure(ctx, "submit_write", rc);
  }
}

void ReplicatedEventCb(spdk_bdev_event_type type,
                       spdk_bdev* /*bdev*/,
                       void* /*event_ctx*/) {
  std::printf("SMOKE_EVENT type=%d\n", type);
}

void OpenReplicatedBdev(SmokeContext* ctx) {
  const int rc = spdk_bdev_open_ext(kReplicatedName, true, ReplicatedEventCb,
                                    ctx, &ctx->desc);
  if (rc != 0) {
    StopWithFailure(ctx, "open_replicated_bdev", rc);
    return;
  }
  ctx->bdev = spdk_bdev_desc_get_bdev(ctx->desc);
  ctx->write_zeroes_supported =
      spdk_bdev_io_type_supported(ctx->bdev,
                                  SPDK_BDEV_IO_TYPE_WRITE_ZEROES);
  ctx->unmap_supported =
      spdk_bdev_io_type_supported(ctx->bdev, SPDK_BDEV_IO_TYPE_UNMAP);
  ctx->channel = spdk_bdev_get_io_channel(ctx->desc);
  if (ctx->channel == nullptr) {
    StopWithFailure(ctx, "get_io_channel", -ENOMEM);
    return;
  }

  ctx->io_size = spdk_bdev_get_block_size(ctx->bdev);
  const std::uint32_t align = spdk_bdev_get_buf_align(ctx->bdev);
  ctx->write_buf = spdk_dma_zmalloc(ctx->io_size, align, nullptr);
  ctx->read_buf = spdk_dma_zmalloc(ctx->io_size, align, nullptr);
  if (ctx->write_buf == nullptr || ctx->read_buf == nullptr) {
    StopWithFailure(ctx, "alloc_dma_buffers", -ENOMEM);
    return;
  }

  auto* bytes = static_cast<std::uint8_t*>(ctx->write_buf);
  for (std::uint32_t i = 0; i < ctx->io_size; ++i) {
    bytes[i] = static_cast<std::uint8_t>((i * 17 + 3) & 0xff);
  }

  auto status = replicated_bdev::ResetSpdkReplicatedBdevMetrics(kReplicatedName);
  if (!status.ok()) {
    std::printf("SMOKE_FAIL step=reset_metrics message=%s\n",
                status.message().c_str());
    StopWithFailure(ctx, "reset_metrics", -EIO);
    return;
  }
  status = replicated_bdev::ResetSpdkReplicatedBdevMonitor(kReplicatedName);
  if (!status.ok()) {
    std::printf("SMOKE_FAIL step=reset_monitor message=%s\n",
                status.message().c_str());
    StopWithFailure(ctx, "reset_monitor", -EIO);
    return;
  }
  status = replicated_bdev::ResetSpdkReplicatedBdevTrace(kReplicatedName);
  if (!status.ok()) {
    std::printf("SMOKE_FAIL step=reset_trace message=%s\n",
                status.message().c_str());
    StopWithFailure(ctx, "reset_trace", -EIO);
    return;
  }

  std::printf(
      "SMOKE_PASS step=open_replicated_bdev block_size=%u "
      "write_zeroes_supported=%d unmap_supported=%d\n",
      ctx->io_size, ctx->write_zeroes_supported ? 1 : 0,
      ctx->unmap_supported ? 1 : 0);
  std::printf("SMOKE_PASS step=reset_metrics\n");
  std::printf("SMOKE_PASS step=reset_monitor\n");
  std::printf("SMOKE_PASS step=reset_trace\n");
  SubmitWrite(ctx);
}

void ExamineComplete(void* cb_arg) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  std::printf("SMOKE_PASS step=wait_for_examine\n");
  OpenReplicatedBdev(ctx);
}

void CreateComplete(void* cb_arg, int rc) {
  auto* ctx = static_cast<SmokeContext*>(cb_arg);
  if (rc != 0) {
    StopWithFailure(ctx, "create_replicated_bdev", rc);
    return;
  }
  std::printf("SMOKE_PASS step=create_replicated_bdev\n");
  rc = spdk_bdev_wait_for_examine(ExamineComplete, ctx);
  if (rc != 0) {
    StopWithFailure(ctx, "wait_for_examine", rc);
  }
}

void CreateReplicatedBdev(SmokeContext* ctx) {
  replicated_bdev::SpdkReplicatedBdevOptions options;
  options.name = kReplicatedName;
  options.enable_metrics = true;
  options.enable_attribution_monitor = true;
  options.enable_trace = true;
  options.trace_sample_rate = 1;
  options.trace_max_events = 1024;
  options.replication.required_replica_count = ctx->replica_names.size();
  options.replication.collect_latency = true;

  for (std::size_t i = 0; i < ctx->replica_names.size(); ++i) {
    replicated_bdev::SpdkReplicaOptions replica;
    replica.bdev_name = ctx->replica_names[i];
    replica.preferred_read_replica = (i == 0);
    options.replicas.push_back(replica);
  }

  const int rc =
      replicated_bdev::CreateSpdkReplicatedBdev(options, CreateComplete, ctx);
  if (rc != 0) {
    StopWithFailure(ctx, "submit_create_replicated_bdev", rc);
  }
}

void CreateMallocReplicas(SmokeContext* ctx) {
  std::printf("SMOKE_STEP create_malloc_replicas\n");
  for (const auto& name : ctx->replica_names) {
    malloc_bdev_opts opts = {};
    opts.name = const_cast<char*>(name.c_str());
    opts.num_blocks = kBlockCount;
    opts.block_size = kBlockSize;
    opts.physical_block_size = kBlockSize;
    opts.optimal_io_boundary = 0;
    opts.md_size = 0;
    opts.md_interleave = false;
    opts.dif_type = SPDK_DIF_DISABLE;
    opts.dif_is_head_of_md = false;
    spdk_uuid_generate(&opts.uuid);

    spdk_bdev* bdev = nullptr;
    const int rc = create_malloc_disk(&bdev, &opts);
    if (rc != 0) {
      StopWithFailure(ctx, "create_malloc_replica", rc);
      return;
    }
    std::printf("SMOKE_PASS step=create_malloc_replica name=%s\n",
                name.c_str());
  }
  CreateReplicatedBdev(ctx);
}

void SmokeStart(void* arg) {
  auto* ctx = static_cast<SmokeContext*>(arg);
  std::printf("SMOKE_STEP start\n");
  CreateMallocReplicas(ctx);
}

}  // namespace

int main(int argc, char** argv) {
  SmokeContext ctx;
  spdk_app_opts opts = {};
  spdk_app_opts_init(&opts, sizeof(opts));
  opts.name = "replicated_bdev_smoke";
  opts.reactor_mask = "0x1";
  opts.no_pci = true;
  opts.no_huge = true;
  opts.iova_mode = "va";
  opts.mem_size = 512;

  if (argc > 1 && std::strcmp(argv[1], "--help") == 0) {
    std::printf("replicated_bdev_smoke has no custom options\n");
    return 0;
  }

  const int rc = spdk_app_start(&opts, SmokeStart, &ctx);
  spdk_app_fini();
  if (rc == 0) {
    std::printf("SMOKE_PASS step=app_exit\n");
  } else {
    std::printf("SMOKE_FAIL step=app_exit rc=%d\n", rc);
  }
  return rc == 0 ? 0 : 1;
}
