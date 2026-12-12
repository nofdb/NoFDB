#ifndef NOFDB_FULL_SERVER_H
#define NOFDB_FULL_SERVER_H

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "rocksdb/db.h"
#include "rocksdb/status.h"
#include "nofdb_full_rpc_latency_breakdown.h"
#include "nofdb_high_performance_client.h"
#include "nofdb_native_rdma_transport.h"

namespace ROCKSDB_NAMESPACE {
class NoFDBImpl;
}  // namespace ROCKSDB_NAMESPACE

namespace nofdb {
class DBFullOwnerRecoveryCommand;
class DBFullOwnerRecoveryReply;
}  // namespace nofdb

namespace brpc {
class Server;
}  // namespace brpc

namespace nofdb_rpc {

class NoFDBOwnerDataPoller;

enum class NoFDBOwnerDataTransport {
  kTcpBaiduStd = 0,
  kNativeTcp = 1,
  kNativeRdma = 2,
};

enum class NoFDBReplicationMode {
  kDefaultNvmeOf = 0,
  kWalBufferedNvmeOf = 1,
  kRpcReplication = 2,
};

enum class NoFDBStorageReplicaMode {
  kNoFReplicated = 0,
  kWalBufferedNoF = 1,
  kLocalNvmeOnly = 2,
};

struct NoFDBFullServerOptions {
  uint32_t node_id = 0;
  uint32_t logical_node_id = 0;
  bool is_degraded_service = false;
  std::string node_ip;
  std::string listen_ip = "0.0.0.0";
  std::vector<uint16_t> ports;
  uint32_t kvs_num = 1;
  uint64_t thread_num = 1;
  uint32_t global_owner_count = 0;
  uint32_t global_owner_base = 0;
  uint64_t wal_buffer_size = 4096;
  std::string db_path = "/mnt/nofdb";
  bool force_fresh = false;
  bool read_kv_cache_enabled = true;
  uint64_t read_kv_cache_read_entries = 1000;
  uint64_t read_kv_cache_recent_write_entries = 1000;
  bool enable_control_plane = false;
  bool eval11_monitor_recovery_enabled = false;
  std::string eval11_recovery_event_file;
  uint32_t control_port = 0;
  std::vector<int> owner_core_ids;
  std::string background_core_ids;
  uint32_t background_worker_count = 0;
  bool require_owner_affinity = true;
  int owner_socket_rcvbuf_bytes = 0;
  int owner_socket_sndbuf_bytes = 0;
  int owner_socket_priority = -1;
  bool owner_tcp_nodelay = true;
  bool owner_tcp_quickack = true;
  NoFDBNativeRdmaOptions owner_rdma_options;
  NoFDBFullRpcLatencyBreakdownOptions latency_breakdown_options;
  NoFDBOwnerDataTransport owner_data_transport =
      NoFDBOwnerDataTransport::kNativeTcp;
  NoFDBReplicationMode replication_mode =
      NoFDBReplicationMode::kDefaultNvmeOf;
  NoFDBStorageReplicaMode storage_replica_mode =
      NoFDBStorageReplicaMode::kNoFReplicated;
  std::vector<std::vector<NoFDBHighPerformanceClientEndpoint>>
      rpc_replica_owner_endpoints;
};

class NoFDBFullServer {
 public:
  explicit NoFDBFullServer(NoFDBFullServerOptions options);
  ~NoFDBFullServer();

  NoFDBFullServer(const NoFDBFullServer&) = delete;
  NoFDBFullServer& operator=(const NoFDBFullServer&) = delete;

  ROCKSDB_NAMESPACE::Status Start();
  void Stop();
  void Join();

  bool stop_requested() const {
    return stop_requested_.load(std::memory_order_acquire);
  }

 private:
  class ControlService;
  class NoFDBFullOwnerInstance;

  ROCKSDB_NAMESPACE::Status StartInitialInstance();
  ROCKSDB_NAMESPACE::Status ValidateInstanceOptions(
      const NoFDBFullServerOptions& options) const;
  ROCKSDB_NAMESPACE::Status CreateAndStartInstance(
      const NoFDBFullServerOptions& options, uint64_t* instance_id,
      std::vector<NoFDBHighPerformanceClientEndpoint>* endpoints,
      const std::string& degraded_event_prefix = "");
  void RecordEval11Event(const std::string& event,
                         uint64_t instance_id,
                         const std::string& detail) const;
  std::string SerializeNodeInfoForControlPlane() const;
  void HandleFullOwnerRecoveryCommand(
      const nofdb::DBFullOwnerRecoveryCommand& command,
      nofdb::DBFullOwnerRecoveryReply* reply, bool prepare_only);
  void PrepareFullOwner(const nofdb::DBFullOwnerRecoveryCommand& command,
                        nofdb::DBFullOwnerRecoveryReply* reply);
  void RecoverFullOwner(const nofdb::DBFullOwnerRecoveryCommand& command,
                        nofdb::DBFullOwnerRecoveryReply* reply);
  ROCKSDB_NAMESPACE::Status StartControlPlane();

  NoFDBFullServerOptions options_;
  std::atomic<bool> stop_requested_{false};
  uint64_t next_instance_id_ = 0;
  mutable std::mutex instances_mu_;
  std::vector<std::unique_ptr<NoFDBFullOwnerInstance>> instances_;
  std::unique_ptr<ControlService> control_service_;
  std::unique_ptr<brpc::Server> control_server_;
};

}  // namespace nofdb_rpc

#endif  // NOFDB_FULL_SERVER_H
