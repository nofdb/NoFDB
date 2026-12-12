#ifndef REPLICATED_BDEV_SPDK_REPLICATED_BDEV_H
#define REPLICATED_BDEV_SPDK_REPLICATED_BDEV_H

#include <string>

#include "replicated_bdev/common/status.h"
#include "replicated_bdev/monitor/attribution_monitor.h"
#include "replicated_bdev/spdk/replicated_bdev_options.h"
#include "replicated_bdev/stats/replication_metrics.h"
#include "replicated_bdev/trace/per_request_trace.h"

namespace replicated_bdev {

using SpdkReplicatedBdevCreateComplete = void (*)(void* ctx, int status);
using SpdkReplicatedBdevDeleteComplete = void (*)(void* ctx, int status);

int CreateSpdkReplicatedBdev(
    const SpdkReplicatedBdevOptions& options,
    SpdkReplicatedBdevCreateComplete cb_fn,
    void* cb_arg);

int DeleteSpdkReplicatedBdev(
    const std::string& bdev_name,
    SpdkReplicatedBdevDeleteComplete cb_fn,
    void* cb_arg);

Status GetSpdkReplicatedBdevMetrics(
    const std::string& bdev_name,
    ReplicationMetricsSnapshot* snapshot);

Status ResetSpdkReplicatedBdevMetrics(const std::string& bdev_name);

Status GetSpdkReplicatedBdevMonitor(
    const std::string& bdev_name,
    ReplicatedBdevMonitorSnapshot* snapshot);

Status ResetSpdkReplicatedBdevMonitor(const std::string& bdev_name);

Status GetSpdkReplicatedBdevTrace(const std::string& bdev_name,
                                  PerRequestTraceSnapshot* snapshot);

Status ResetSpdkReplicatedBdevTrace(const std::string& bdev_name);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SPDK_REPLICATED_BDEV_H
