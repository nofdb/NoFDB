#ifndef REPLICATED_BDEV_SRC_SPDK_CHANNEL_REPLICATED_BDEV_CHANNEL_H
#define REPLICATED_BDEV_SRC_SPDK_CHANNEL_REPLICATED_BDEV_CHANNEL_H

#include <vector>

#include "monitor/replicated_bdev_monitor.h"

struct spdk_io_channel;

namespace replicated_bdev {

struct ReplicatedBdevDevice;

struct ReplicatedBdevChannel {
  ReplicatedBdevDevice* device = nullptr;
  std::vector<spdk_io_channel*> replica_channels;
  AttributionChannelMetrics monitor_metrics;
};

int CreateReplicatedBdevChannel(void* io_device, void* ctx_buf);

void DestroyReplicatedBdevChannel(void* io_device, void* ctx_buf);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SRC_SPDK_CHANNEL_REPLICATED_BDEV_CHANNEL_H
