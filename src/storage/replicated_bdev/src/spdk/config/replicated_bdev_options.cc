#include "replicated_bdev/spdk/replicated_bdev_options.h"

#include <set>

namespace replicated_bdev {

Status ValidateSpdkReplicatedBdevOptions(
    const SpdkReplicatedBdevOptions& options) {
  if (options.name.empty()) {
    return Status::InvalidArgument("replicated bdev name must not be empty");
  }
  if (options.replicas.empty()) {
    return Status::NoReplica("replicated bdev requires at least one replica");
  }
  if (options.replicas.size() > kReplicatedBdevMonitorMaxReplicas) {
    return Status::InvalidArgument(
        "replicated bdev monitor supports at most 16 replicas");
  }

  std::set<std::string> names;
  std::size_t preferred_read_replicas = 0;
  for (const auto& replica : options.replicas) {
    if (replica.bdev_name.empty()) {
      return Status::InvalidArgument("replica bdev name must not be empty");
    }
    if (!names.insert(replica.bdev_name).second) {
      return Status::InvalidArgument("replica bdev names must be unique");
    }
    if (replica.preferred_read_replica) {
      preferred_read_replicas++;
    }
  }

  if (preferred_read_replicas > 1) {
    return Status::InvalidArgument(
        "only one preferred read replica is supported");
  }
  if (options.replication.required_replica_count != 0 &&
      options.replication.required_replica_count != options.replicas.size()) {
    return Status::InvalidArgument(
        "kAllSync replicated bdev must require all configured replicas");
  }
  if (options.enable_trace) {
    if (options.trace_sample_rate == 0) {
      return Status::InvalidArgument("trace sample rate must be positive");
    }
    if (options.trace_max_events == 0) {
      return Status::InvalidArgument("trace max events must be positive");
    }
  }

  return ValidateReplicationConfig(options.replication, options.replicas.size());
}

std::size_t EffectiveRequiredReplicaCount(
    const SpdkReplicatedBdevOptions& options) {
  if (options.replication.required_replica_count == 0) {
    return options.replicas.size();
  }
  return options.replication.required_replica_count;
}

std::size_t PreferredReadReplicaIndex(
    const SpdkReplicatedBdevOptions& options) {
  for (std::size_t i = 0; i < options.replicas.size(); ++i) {
    if (options.replicas[i].preferred_read_replica) {
      return i;
    }
  }
  return 0;
}

}  // namespace replicated_bdev
