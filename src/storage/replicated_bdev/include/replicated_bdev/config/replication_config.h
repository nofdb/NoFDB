#ifndef REPLICATED_BDEV_CONFIG_REPLICATION_CONFIG_H
#define REPLICATED_BDEV_CONFIG_REPLICATION_CONFIG_H

#include <cstddef>

#include "replicated_bdev/common/status.h"

namespace replicated_bdev {

enum class AckPolicy {
  kAllSync = 0,
};

enum class ReadPolicy {
  kLocalFirst = 0,
};

struct ReplicationConfig {
  AckPolicy ack_policy = AckPolicy::kAllSync;
  ReadPolicy read_policy = ReadPolicy::kLocalFirst;
  std::size_t required_replica_count = 0;
  bool collect_latency = true;
};

Status ValidateReplicationConfig(const ReplicationConfig& config,
                                 std::size_t replica_count);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_CONFIG_REPLICATION_CONFIG_H
