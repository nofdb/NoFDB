#include "replicated_bdev/config/replication_config.h"

namespace replicated_bdev {

Status ValidateReplicationConfig(const ReplicationConfig& config,
                                 std::size_t replica_count) {
  if (replica_count == 0) {
    return Status::NoReplica("replicated bdev requires at least one replica");
  }
  if (config.required_replica_count > replica_count) {
    return Status::InvalidArgument(
        "required replica count exceeds available replicas");
  }
  return Status::Ok();
}

}  // namespace replicated_bdev
