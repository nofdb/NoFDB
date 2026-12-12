#ifndef REPLICATED_BDEV_SRC_SPDK_REPLICA_REPLICATED_BDEV_REPLICA_H
#define REPLICATED_BDEV_SRC_SPDK_REPLICA_REPLICATED_BDEV_REPLICA_H

#include <cstdint>
#include <string>
#include <vector>

#include "replicated_bdev/common/status.h"
#include "replicated_bdev/spdk/replicated_bdev_options.h"
#include "spdk/bdev.h"

struct spdk_bdev_module;

namespace replicated_bdev {

struct ReplicatedBdevReplica {
  std::string configured_name;
  spdk_bdev_desc* desc = nullptr;
  spdk_bdev* bdev = nullptr;
  bool claimed = false;
};

using ReplicaEventCallback = spdk_bdev_event_cb_t;

Status OpenAndClaimReplicas(const SpdkReplicatedBdevOptions& options,
                            spdk_bdev_module* module,
                            ReplicaEventCallback event_cb,
                            void* event_ctx,
                            std::vector<ReplicatedBdevReplica>* replicas);

void ReleaseReplicas(std::vector<ReplicatedBdevReplica>* replicas);

Status ValidateReplicaGeometry(const std::vector<ReplicatedBdevReplica>& replicas,
                               std::uint32_t* block_size,
                               std::uint64_t* block_count);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SRC_SPDK_REPLICA_REPLICATED_BDEV_REPLICA_H
