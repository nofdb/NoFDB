#ifndef REPLICATED_BDEV_SPDK_REPLICATED_BDEV_OPTIONS_H
#define REPLICATED_BDEV_SPDK_REPLICATED_BDEV_OPTIONS_H

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "replicated_bdev/common/status.h"
#include "replicated_bdev/config/replication_config.h"
#include "replicated_bdev/monitor/attribution_monitor.h"

namespace replicated_bdev {

struct SpdkReplicaOptions {
  std::string bdev_name;
  bool preferred_read_replica = false;
};

struct SpdkReplicatedBdevOptions {
  std::string name;
  std::vector<SpdkReplicaOptions> replicas;
  ReplicationConfig replication;
  bool enable_metrics = true;
  bool enable_attribution_monitor = true;
  bool enable_trace = false;
  std::uint32_t trace_sample_rate = 1;
  std::uint64_t trace_max_events = 0;
};

Status ValidateSpdkReplicatedBdevOptions(
    const SpdkReplicatedBdevOptions& options);

std::size_t EffectiveRequiredReplicaCount(
    const SpdkReplicatedBdevOptions& options);

std::size_t PreferredReadReplicaIndex(
    const SpdkReplicatedBdevOptions& options);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SPDK_REPLICATED_BDEV_OPTIONS_H
