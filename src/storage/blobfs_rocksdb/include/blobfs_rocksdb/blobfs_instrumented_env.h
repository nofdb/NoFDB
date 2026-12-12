#ifndef NOFDB_STORAGE_BLOBFS_ROCKSDB_BLOBFS_INSTRUMENTED_ENV_H
#define NOFDB_STORAGE_BLOBFS_ROCKSDB_BLOBFS_INSTRUMENTED_ENV_H

#include <memory>

#include "blobfs_rocksdb/blobfs_env_monitor.h"
#include "rocksdb/env.h"

namespace blobfs_rocksdb {

std::unique_ptr<rocksdb::Env> NewInstrumentedBlobfsEnv(
    std::unique_ptr<rocksdb::Env> target,
    std::shared_ptr<BlobfsEnvLatencyMonitor> monitor);

}  // namespace blobfs_rocksdb

#endif  // NOFDB_STORAGE_BLOBFS_ROCKSDB_BLOBFS_INSTRUMENTED_ENV_H
