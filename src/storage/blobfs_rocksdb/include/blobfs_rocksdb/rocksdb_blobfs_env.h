#ifndef NOFDB_STORAGE_BLOBFS_ROCKSDB_ENV_H
#define NOFDB_STORAGE_BLOBFS_ROCKSDB_ENV_H

#include <cstdint>
#include <memory>
#include <string>

#include "blobfs_rocksdb/blobfs_env_monitor.h"
#include "rocksdb/env.h"

namespace blobfs_rocksdb {

struct BlobfsEnvConfig {
  std::string db_directory;
  std::string spdk_json_config;
  std::string blobfs_bdev_name;
  std::uint64_t cache_size_mb = 512;
  bool enable_sst_read_storage_probe = true;
  std::string monitor_bdev_name;
  bool enable_env_latency_monitor = true;
};

class BlobfsEnvHandle {
 public:
  explicit BlobfsEnvHandle(BlobfsEnvConfig config);
  ~BlobfsEnvHandle();

  BlobfsEnvHandle(const BlobfsEnvHandle&) = delete;
  BlobfsEnvHandle& operator=(const BlobfsEnvHandle&) = delete;

  rocksdb::Env* env() const { return env_.get(); }
  const BlobfsEnvConfig& config() const { return config_; }

  bool HasMonitor() const;
  bool HasReplicatedBdevMonitor() const;
  bool HasEnvLatencyMonitor() const;
  bool ResetMonitor(std::string* error_message) const;
  bool ResetTrace(std::string* error_message) const;
  bool ExportMonitorJson(const std::string& output_path,
                         std::string* error_message) const;
  bool ExportTraceJson(const std::string& output_path,
                       std::string* error_message) const;

 private:
  BlobfsEnvConfig config_;
  std::unique_ptr<rocksdb::Env> env_;
  std::shared_ptr<BlobfsEnvLatencyMonitor> env_latency_monitor_;
};

}  // namespace blobfs_rocksdb

#endif  // NOFDB_STORAGE_BLOBFS_ROCKSDB_ENV_H
