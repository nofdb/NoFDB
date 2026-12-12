#include "channel/replicated_bdev_channel.h"

#include <new>

#include "device/replicated_bdev_device.h"
#include "spdk/bdev.h"
#include "spdk/thread.h"

namespace replicated_bdev {

int CreateReplicatedBdevChannel(void* io_device, void* ctx_buf) {
  auto* device = static_cast<ReplicatedBdevDevice*>(io_device);
  auto* channel = new (ctx_buf) ReplicatedBdevChannel();

  channel->device = device;
  channel->replica_channels.reserve(device->replicas.size());
  for (const auto& replica : device->replicas) {
    auto* child_channel = spdk_bdev_get_io_channel(replica.desc);
    if (child_channel == nullptr) {
      DestroyReplicatedBdevChannel(io_device, ctx_buf);
      return -1;
    }
    channel->replica_channels.push_back(child_channel);
  }
  device->monitor.RegisterChannel(&channel->monitor_metrics);

  return 0;
}

void DestroyReplicatedBdevChannel(void* /*io_device*/, void* ctx_buf) {
  auto* channel = static_cast<ReplicatedBdevChannel*>(ctx_buf);
  if (channel->device != nullptr) {
    channel->device->monitor.UnregisterChannel(&channel->monitor_metrics);
  }
  for (auto* child_channel : channel->replica_channels) {
    if (child_channel != nullptr) {
      spdk_put_io_channel(child_channel);
    }
  }
  channel->replica_channels.clear();
  channel->device = nullptr;
  channel->~ReplicatedBdevChannel();
}

}  // namespace replicated_bdev
