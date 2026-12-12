#ifndef REPLICATED_BDEV_SRC_SPDK_DEVICE_REPLICATED_BDEV_DEVICE_H
#define REPLICATED_BDEV_SRC_SPDK_DEVICE_REPLICATED_BDEV_DEVICE_H

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "replica/replicated_bdev_replica.h"
#include "replicated_bdev/spdk/replicated_bdev_options.h"
#include "replicated_bdev/stats/replication_metrics.h"
#include "monitor/replicated_bdev_monitor.h"
#include "spdk/bdev_module.h"
#include "spdk/thread.h"
#include "trace/replicated_bdev_trace.h"

namespace replicated_bdev {

struct ReplicatedBdevDevice {
  SpdkReplicatedBdevOptions options;
  spdk_bdev bdev = {};
  std::vector<ReplicatedBdevReplica> replicas;
  ReplicationMetrics metrics;
  ReplicatedBdevMonitor monitor;
  ReplicatedBdevTraceRecorder trace;
  std::size_t required_replica_count = 0;
  std::size_t read_replica_index = 0;
  std::uint32_t block_size = 0;
  std::uint64_t block_count = 0;
  spdk_thread* open_thread = nullptr;
  bool io_device_registered = false;
};

ReplicatedBdevDevice* DeviceFromBdev(spdk_bdev* bdev);

int DestructReplicatedBdevDevice(void* ctx);

bool ReplicatedBdevIoTypeSupported(void* ctx,
                                   enum spdk_bdev_io_type io_type);

spdk_io_channel* GetReplicatedBdevIoChannel(void* ctx);

int GetReplicatedBdevMemoryDomains(void* ctx,
                                   struct spdk_memory_domain** domains,
                                   int array_size);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SRC_SPDK_DEVICE_REPLICATED_BDEV_DEVICE_H
