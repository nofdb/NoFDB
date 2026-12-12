#ifndef NOFDB_OWNER_RDMA_POLLER_H
#define NOFDB_OWNER_RDMA_POLLER_H

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "nofdb_high_performance_client.h"
#include "nofdb_native_rdma_transport.h"
#include "nofdb_owner_data_poller.h"
#include "nofdb_full_rpc_latency_breakdown.h"
#include "rocksdb/status.h"

namespace ROCKSDB_NAMESPACE {
class NoFDBImpl;
}  // namespace ROCKSDB_NAMESPACE

namespace nofdb_rpc {

struct NoFDBOwnerRdmaPollerOptions {
  uint32_t local_owner_id = 0;
  uint32_t local_owner_count = 1;
  uint32_t route_owner_id = 0;
  uint32_t route_owner_count = 1;
  std::string listen_ip = "0.0.0.0";
  uint16_t port = 0;
  int core_id = -1;
  bool require_affinity = true;
  size_t max_body_size = 64ULL * 1024ULL * 1024ULL;
  size_t max_staged_requests = 8192;
  uint64_t max_staged_bytes = 128ULL * 1024ULL * 1024ULL;
  NoFDBNativeRdmaOptions rdma;
  bool rpc_replication_enabled = false;
  std::vector<NoFDBHighPerformanceClientEndpoint> rpc_replica_endpoints;
  NoFDBHighPerformanceClientTransport rpc_replica_transport =
      NoFDBHighPerformanceClientTransport::kNativeRdma;
  NoFDBNativeTcpOptions rpc_replica_tcp;
  NoFDBNativeRdmaOptions rpc_replica_rdma;
  NoFDBFullRpcLatencyBreakdownOptions latency_breakdown;
  std::string eval11_event_file;
  uint64_t eval11_instance_id = 0;
};

class NoFDBOwnerRdmaPoller : public NoFDBOwnerDataPoller {
 public:
  NoFDBOwnerRdmaPoller(const NoFDBOwnerRdmaPollerOptions& options,
                       ROCKSDB_NAMESPACE::NoFDBImpl* db);
  ~NoFDBOwnerRdmaPoller();

  NoFDBOwnerRdmaPoller(const NoFDBOwnerRdmaPoller&) = delete;
  NoFDBOwnerRdmaPoller& operator=(const NoFDBOwnerRdmaPoller&) = delete;

  ROCKSDB_NAMESPACE::Status Start() override;
  void Stop() override;
  void Join() override;
  void FlushLatencyBreakdown() override;

  uint32_t owner_id() const { return options_.local_owner_id; }
  uint32_t route_owner_id() const { return options_.route_owner_id; }
  uint16_t port() const { return options_.port; }

 private:
  struct Impl;

  NoFDBOwnerRdmaPollerOptions options_;
  ROCKSDB_NAMESPACE::NoFDBImpl* db_;
  std::unique_ptr<Impl> impl_;
  std::atomic<bool> stop_{false};
  std::thread thread_;
};

}  // namespace nofdb_rpc

#endif  // NOFDB_OWNER_RDMA_POLLER_H
