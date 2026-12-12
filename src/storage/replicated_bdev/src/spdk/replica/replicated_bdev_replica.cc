#include "replica/replicated_bdev_replica.h"

#include <cerrno>
#include <string>

#include "spdk/bdev.h"
#include "spdk/bdev_module.h"

namespace replicated_bdev {

namespace {

Status FromErrno(int rc, const std::string& action, const std::string& name) {
  return Status::IoError(action + " failed for bdev '" + name +
                         "' with rc=" + std::to_string(rc));
}

}  // namespace

Status OpenAndClaimReplicas(const SpdkReplicatedBdevOptions& options,
                            spdk_bdev_module* module,
                            ReplicaEventCallback event_cb,
                            void* event_ctx,
                            std::vector<ReplicatedBdevReplica>* replicas) {
  if (replicas == nullptr) {
    return Status::InvalidArgument("replica output must not be null");
  }

  replicas->clear();
  replicas->reserve(options.replicas.size());

  for (const auto& replica_options : options.replicas) {
    ReplicatedBdevReplica replica;
    replica.configured_name = replica_options.bdev_name;

    int rc = spdk_bdev_open_ext(replica.configured_name.c_str(), true,
                                event_cb, event_ctx, &replica.desc);
    if (rc != 0) {
      ReleaseReplicas(replicas);
      return FromErrno(rc, "open replica", replica.configured_name);
    }

    replica.bdev = spdk_bdev_desc_get_bdev(replica.desc);
    rc = spdk_bdev_module_claim_bdev(replica.bdev, replica.desc, module);
    if (rc != 0) {
      spdk_bdev_close(replica.desc);
      replica.desc = nullptr;
      ReleaseReplicas(replicas);
      return FromErrno(rc, "claim replica", replica.configured_name);
    }
    replica.claimed = true;
    replicas->push_back(replica);
  }

  return Status::Ok();
}

void ReleaseReplicas(std::vector<ReplicatedBdevReplica>* replicas) {
  if (replicas == nullptr) {
    return;
  }

  for (auto& replica : *replicas) {
    if (replica.claimed && replica.bdev != nullptr) {
      spdk_bdev_module_release_bdev(replica.bdev);
      replica.claimed = false;
    }
    if (replica.desc != nullptr) {
      spdk_bdev_close(replica.desc);
      replica.desc = nullptr;
    }
    replica.bdev = nullptr;
  }
  replicas->clear();
}

Status ValidateReplicaGeometry(const std::vector<ReplicatedBdevReplica>& replicas,
                               std::uint32_t* block_size,
                               std::uint64_t* block_count) {
  if (replicas.empty()) {
    return Status::NoReplica("replicated bdev requires at least one replica");
  }
  if (block_size == nullptr || block_count == nullptr) {
    return Status::InvalidArgument("geometry output must not be null");
  }

  const auto expected_block_size = spdk_bdev_get_block_size(replicas[0].bdev);
  const auto expected_block_count = spdk_bdev_get_num_blocks(replicas[0].bdev);
  if (expected_block_size == 0 || expected_block_count == 0) {
    return Status::InvalidArgument("replica geometry must be non-zero");
  }

  for (const auto& replica : replicas) {
    if (spdk_bdev_get_block_size(replica.bdev) != expected_block_size) {
      return Status::InvalidArgument(
          "all replica bdevs must have the same block size");
    }
    if (spdk_bdev_get_num_blocks(replica.bdev) != expected_block_count) {
      return Status::InvalidArgument(
          "all replica bdevs must have the same block count");
    }
  }

  *block_size = expected_block_size;
  *block_count = expected_block_count;
  return Status::Ok();
}

}  // namespace replicated_bdev
