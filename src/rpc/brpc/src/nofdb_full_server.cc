#include "nofdb_full_server.h"

#include <brpc/closure_guard.h>
#include <brpc/server.h>

#include <algorithm>
#include <chrono>
#include <ctime>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <limits>
#include <mutex>
#include <set>
#include <sstream>
#include <string>
#include <time.h>
#include <utility>

#include "db/nofdb/nofdb_config_default.h"
#include "db/nofdb/nofdb_impl.h"
#include "nofdb_owner_data_poller.h"
#include "nofdb_owner_native_tcp_poller.h"
#include "nofdb_owner_rdma_poller.h"
#include "nofdb_owner_socket_poller.h"
#include "rpc_utils.h"

namespace nofdb_rpc {

namespace {

std::string JoinPorts(const std::vector<uint16_t>& ports, size_t count) {
  std::ostringstream oss;
  for (size_t i = 0; i < count && i < ports.size(); ++i) {
    if (i != 0) {
      oss << ",";
    }
    oss << ports[i];
  }
  return oss.str();
}

std::string JoinCoreIds(const std::vector<int>& core_ids, size_t count) {
  std::ostringstream oss;
  for (size_t i = 0; i < count && i < core_ids.size(); ++i) {
    if (i != 0) {
      oss << ",";
    }
    oss << core_ids[i];
  }
  return oss.str();
}

bool ContainsNoFAddrSeparator(const std::string& addrs) {
  return addrs.find('|') != std::string::npos;
}

bool IsLocalPcieNoFAddrForNode(const std::string& addrs, uint32_t node_id) {
  const size_t comma = addrs.find(',');
  if (comma == std::string::npos || comma == 0) {
    return false;
  }
  const std::string node_token = addrs.substr(0, comma);
  char* end = nullptr;
  const unsigned long parsed =
      std::strtoul(node_token.c_str(), &end, 10);
  if (end == nullptr || *end != '\0' || parsed != node_id) {
    return false;
  }
  const std::string trid = addrs.substr(comma + 1);
  return trid.find("trtype:PCIe") != std::string::npos &&
         trid.find("trtype:rdma") == std::string::npos &&
         trid.find("trtype:tcp") == std::string::npos;
}

uint64_t NowNs() {
  struct timespec ts;
  if (clock_gettime(CLOCK_REALTIME, &ts) == 0) {
    return static_cast<uint64_t>(ts.tv_sec) * 1000000000ULL +
           static_cast<uint64_t>(ts.tv_nsec);
  }
  return 0;
}

uint32_t EffectiveLogicalNodeId(const NoFDBFullServerOptions& options) {
  return options.is_degraded_service ? options.logical_node_id
                                     : options.node_id;
}

uint32_t EffectiveControlPort(const NoFDBFullServerOptions& options) {
  return options.control_port == 0
             ? ROCKSDB_NAMESPACE::NoFDBConfig::heartbeat_port
             : options.control_port;
}

std::mutex& NoFDBDBOpenEnvMutex() {
  static std::mutex mu;
  return mu;
}

class ScopedEnvVar {
 public:
  ScopedEnvVar(const char* name, const std::string& value, bool enabled)
      : name_(name), enabled_(enabled) {
    if (!enabled_ || name_ == nullptr) {
      return;
    }
    const char* old = std::getenv(name_);
    if (old != nullptr) {
      had_old_ = true;
      old_value_ = old;
    }
    setenv(name_, value.c_str(), 1);
  }

  ~ScopedEnvVar() {
    if (!enabled_ || name_ == nullptr) {
      return;
    }
    if (had_old_) {
      setenv(name_, old_value_.c_str(), 1);
    } else {
      unsetenv(name_);
    }
  }

  ScopedEnvVar(const ScopedEnvVar&) = delete;
  ScopedEnvVar& operator=(const ScopedEnvVar&) = delete;

 private:
  const char* name_ = nullptr;
  bool enabled_ = false;
  bool had_old_ = false;
  std::string old_value_;
};

uint32_t EffectiveRouteOwnerCount(const NoFDBFullServerOptions& options) {
  return options.global_owner_count == 0
             ? static_cast<uint32_t>(options.thread_num)
             : options.global_owner_count;
}

std::vector<uint16_t> ParsePortList(const std::string& raw,
                                    std::string* error) {
  std::vector<uint16_t> result;
  std::stringstream ss(raw);
  std::string token;
  while (std::getline(ss, token, ',')) {
    if (token.empty()) {
      if (error != nullptr) {
        *error = "empty port token";
      }
      return {};
    }
    char* end = nullptr;
    const unsigned long value = std::strtoul(token.c_str(), &end, 10);
    if (end == token.c_str() || *end != '\0' || value == 0 ||
        value > std::numeric_limits<uint16_t>::max()) {
      if (error != nullptr) {
        *error = "invalid port token: " + token;
      }
      return {};
    }
    result.push_back(static_cast<uint16_t>(value));
  }
  return result;
}

std::vector<int> ParseCoreIdList(const std::string& raw,
                                 std::string* error) {
  std::vector<int> result;
  std::stringstream ss(raw);
  std::string token;
  while (std::getline(ss, token, ',')) {
    if (token.empty()) {
      if (error != nullptr) {
        *error = "empty core token";
      }
      return {};
    }
    char* end = nullptr;
    const long value = std::strtol(token.c_str(), &end, 10);
    if (end == token.c_str() || *end != '\0' || value < 0 ||
        value > std::numeric_limits<int>::max()) {
      if (error != nullptr) {
        *error = "invalid core token: " + token;
      }
      return {};
    }
    result.push_back(static_cast<int>(value));
  }
  return result;
}

bool ParseTransportName(const std::string& raw,
                        NoFDBOwnerDataTransport* transport) {
  if (raw.empty() || transport == nullptr) {
    return true;
  }
  if (raw == "tcp_native" || raw == "native_tcp" || raw == "tcp") {
    *transport = NoFDBOwnerDataTransport::kNativeTcp;
    return true;
  }
  if (raw == "tcp_baidu_std" || raw == "tcp_baidu_std_legacy" ||
      raw == "baidu_std") {
    *transport = NoFDBOwnerDataTransport::kTcpBaiduStd;
    return true;
  }
  if (raw == "native_rdma" || raw == "rdma") {
    *transport = NoFDBOwnerDataTransport::kNativeRdma;
    return true;
  }
  return false;
}

bool ParseReplicationModeName(const std::string& raw,
                              NoFDBReplicationMode* mode) {
  if (raw.empty() || mode == nullptr) {
    return true;
  }
  if (raw == "default_nvmeof" || raw == "nvmeof") {
    *mode = NoFDBReplicationMode::kDefaultNvmeOf;
    return true;
  }
  if (raw == "wal_buffered_nvmeof") {
    *mode = NoFDBReplicationMode::kWalBufferedNvmeOf;
    return true;
  }
  if (raw == "rpc_replication" || raw == "rpc_baseline") {
    *mode = NoFDBReplicationMode::kRpcReplication;
    return true;
  }
  return false;
}

bool ParseStorageReplicaModeName(const std::string& raw,
                                 NoFDBStorageReplicaMode* mode) {
  if (raw.empty() || mode == nullptr) {
    return true;
  }
  if (raw == "nof_replicated") {
    *mode = NoFDBStorageReplicaMode::kNoFReplicated;
    return true;
  }
  if (raw == "wal_buffered_nof") {
    *mode = NoFDBStorageReplicaMode::kWalBufferedNoF;
    return true;
  }
  if (raw == "local_nvme_only") {
    *mode = NoFDBStorageReplicaMode::kLocalNvmeOnly;
    return true;
  }
  return false;
}

}  // namespace

class NoFDBFullServer::NoFDBFullOwnerInstance {
 public:
  NoFDBFullOwnerInstance(uint64_t instance_id,
                         NoFDBFullServerOptions options)
      : instance_id_(instance_id), options_(std::move(options)) {}

  ~NoFDBFullOwnerInstance() {
    Stop();
    Join();
    if (db_raw_ != nullptr) {
      db_raw_->Close();
      delete db_raw_;
      db_raw_ = nullptr;
      nofdb_ = nullptr;
    }
  }

  NoFDBFullOwnerInstance(const NoFDBFullOwnerInstance&) = delete;
  NoFDBFullOwnerInstance& operator=(const NoFDBFullOwnerInstance&) = delete;

  ROCKSDB_NAMESPACE::Status Start() {
    ROCKSDB_NAMESPACE::Status status = OpenDB();
    if (!status.ok()) {
      return status;
    }
    return StartOwnerPollers();
  }

  void Stop() {
    for (auto& poller : pollers_) {
      if (poller != nullptr) {
        poller->Stop();
      }
    }
  }

  void Join() {
    for (auto& poller : pollers_) {
      if (poller != nullptr) {
        poller->Join();
        poller->FlushLatencyBreakdown();
      }
    }
  }

  uint64_t instance_id() const { return instance_id_; }
  const NoFDBFullServerOptions& options() const { return options_; }

  std::vector<NoFDBHighPerformanceClientEndpoint> Endpoints() const {
    std::vector<NoFDBHighPerformanceClientEndpoint> endpoints;
    endpoints.reserve(options_.thread_num);
    for (uint32_t owner = 0; owner < options_.thread_num; ++owner) {
      NoFDBHighPerformanceClientEndpoint endpoint;
      endpoint.host = options_.node_ip;
      endpoint.port = options_.ports[owner];
      endpoints.push_back(std::move(endpoint));
    }
    return endpoints;
  }

 private:
  ROCKSDB_NAMESPACE::Status OpenDB() {
    setenv("NOFDB_READ_KV_CACHE_ENABLED",
           options_.read_kv_cache_enabled ? "1" : "0", 1);
    const std::string read_entries =
        std::to_string(options_.read_kv_cache_read_entries);
    const std::string recent_write_entries =
        std::to_string(options_.read_kv_cache_recent_write_entries);
    setenv("NOFDB_READ_KV_CACHE_READ_ENTRIES", read_entries.c_str(), 1);
    setenv("NOFDB_READ_KV_CACHE_RECENT_WRITE_ENTRIES",
           recent_write_entries.c_str(), 1);

    ROCKSDB_NAMESPACE::Options options;
    options.OptimizeLevelStyleCompaction();
    options.IncreaseParallelism(8);
    options.create_if_missing = true;
    options.use_direct_io_for_flush_and_compaction = true;
    options.use_direct_reads = true;
    options.use_nofdb_impl = true;
    options.nofdb_thread_num = options_.thread_num;
    options.wal_buffer_size = options_.wal_buffer_size;
    options.whoami = static_cast<uint8_t>(EffectiveLogicalNodeId(options_));
    options.whoami_of_current_process = options_.node_id;
    options.is_degraded_service = options_.is_degraded_service;
    options.nofdb_force_fresh = options_.force_fresh;

    std::lock_guard<std::mutex> env_guard(NoFDBDBOpenEnvMutex());
    const std::string background_worker_count =
        std::to_string(options_.background_worker_count);
    ScopedEnvVar background_cores_env(
        "NOFDB_BACKGROUND_CORE_IDS", options_.background_core_ids,
        !options_.background_core_ids.empty());
    ScopedEnvVar background_worker_count_env(
        "NOFDB_BACKGROUND_WORKER_COUNT", background_worker_count,
        options_.background_worker_count != 0);
    ROCKSDB_NAMESPACE::Status status =
        ROCKSDB_NAMESPACE::DB::Open(options, options_.db_path, &db_raw_);
    if (!status.ok()) {
      return status;
    }
    nofdb_ = static_cast<ROCKSDB_NAMESPACE::NoFDBImpl*>(db_raw_);
    return ROCKSDB_NAMESPACE::Status::OK();
  }

  ROCKSDB_NAMESPACE::Status StartOwnerPollers() {
    pollers_.clear();
    pollers_.reserve(options_.thread_num);
    const uint32_t route_owner_count = EffectiveRouteOwnerCount(options_);
    for (uint32_t owner = 0; owner < options_.thread_num; ++owner) {
      std::unique_ptr<NoFDBOwnerDataPoller> poller;
      const uint32_t route_owner_id = options_.global_owner_base + owner;
      if (options_.owner_data_transport ==
          NoFDBOwnerDataTransport::kNativeRdma) {
        NoFDBOwnerRdmaPollerOptions poller_options;
        poller_options.local_owner_id = owner;
        poller_options.local_owner_count =
            static_cast<uint32_t>(options_.thread_num);
        poller_options.route_owner_id = route_owner_id;
        poller_options.route_owner_count = route_owner_count;
        poller_options.listen_ip = options_.listen_ip;
        poller_options.port = options_.ports[owner];
        poller_options.core_id = owner < options_.owner_core_ids.size()
                                     ? options_.owner_core_ids[owner]
                                     : -1;
        poller_options.require_affinity = options_.require_owner_affinity;
        poller_options.rdma = options_.owner_rdma_options;
        poller_options.latency_breakdown = options_.latency_breakdown_options;
        poller_options.rpc_replication_enabled =
            options_.replication_mode ==
            NoFDBReplicationMode::kRpcReplication;
        if (owner < options_.rpc_replica_owner_endpoints.size()) {
          poller_options.rpc_replica_endpoints =
              options_.rpc_replica_owner_endpoints[owner];
        }
        poller_options.rpc_replica_transport =
            NoFDBHighPerformanceClientTransport::kNativeRdma;
        poller_options.rpc_replica_tcp.tcp_nodelay =
            options_.owner_tcp_nodelay;
        poller_options.rpc_replica_tcp.tcp_quickack =
            options_.owner_tcp_quickack;
        poller_options.rpc_replica_tcp.socket_rcvbuf_bytes =
            options_.owner_socket_rcvbuf_bytes;
        poller_options.rpc_replica_tcp.socket_sndbuf_bytes =
            options_.owner_socket_sndbuf_bytes;
        poller_options.rpc_replica_tcp.socket_priority =
            options_.owner_socket_priority;
        poller_options.rpc_replica_rdma = options_.owner_rdma_options;
        poller_options.eval11_event_file = options_.eval11_recovery_event_file;
        poller_options.eval11_instance_id = instance_id_;
        poller.reset(new NoFDBOwnerRdmaPoller(poller_options, nofdb_));
      } else if (options_.owner_data_transport ==
                 NoFDBOwnerDataTransport::kNativeTcp) {
        NoFDBOwnerNativeTcpPollerOptions poller_options;
        poller_options.local_owner_id = owner;
        poller_options.local_owner_count =
            static_cast<uint32_t>(options_.thread_num);
        poller_options.route_owner_id = route_owner_id;
        poller_options.route_owner_count = route_owner_count;
        poller_options.listen_ip = options_.listen_ip;
        poller_options.port = options_.ports[owner];
        poller_options.core_id = owner < options_.owner_core_ids.size()
                                     ? options_.owner_core_ids[owner]
                                     : -1;
        poller_options.require_affinity = options_.require_owner_affinity;
        poller_options.tcp.socket_rcvbuf_bytes =
            options_.owner_socket_rcvbuf_bytes;
        poller_options.tcp.socket_sndbuf_bytes =
            options_.owner_socket_sndbuf_bytes;
        poller_options.tcp.socket_priority = options_.owner_socket_priority;
        poller_options.tcp.tcp_nodelay = options_.owner_tcp_nodelay;
        poller_options.tcp.tcp_quickack = options_.owner_tcp_quickack;
        poller_options.latency_breakdown = options_.latency_breakdown_options;
        poller_options.rpc_replication_enabled =
            options_.replication_mode ==
            NoFDBReplicationMode::kRpcReplication;
        if (owner < options_.rpc_replica_owner_endpoints.size()) {
          poller_options.rpc_replica_endpoints =
              options_.rpc_replica_owner_endpoints[owner];
        }
        poller_options.rpc_replica_transport =
            NoFDBHighPerformanceClientTransport::kNativeTcp;
        poller_options.rpc_replica_tcp = poller_options.tcp;
        poller_options.rpc_replica_rdma = options_.owner_rdma_options;
        poller.reset(new NoFDBOwnerNativeTcpPoller(poller_options, nofdb_));
      } else {
        NoFDBOwnerSocketPollerOptions poller_options;
        poller_options.local_owner_id = owner;
        poller_options.local_owner_count =
            static_cast<uint32_t>(options_.thread_num);
        poller_options.route_owner_id = route_owner_id;
        poller_options.route_owner_count = route_owner_count;
        poller_options.listen_ip = options_.listen_ip;
        poller_options.port = options_.ports[owner];
        poller_options.core_id = owner < options_.owner_core_ids.size()
                                     ? options_.owner_core_ids[owner]
                                     : -1;
        poller_options.require_affinity = options_.require_owner_affinity;
        poller_options.socket_rcvbuf_bytes =
            options_.owner_socket_rcvbuf_bytes;
        poller_options.socket_sndbuf_bytes =
            options_.owner_socket_sndbuf_bytes;
        poller_options.tcp_nodelay = options_.owner_tcp_nodelay;
        poller_options.latency_breakdown = options_.latency_breakdown_options;
        poller.reset(new NoFDBOwnerSocketPoller(poller_options, nofdb_));
      }
      ROCKSDB_NAMESPACE::Status status = poller->Start();
      if (!status.ok()) {
        return status;
      }
      pollers_.push_back(std::move(poller));
    }
    return ROCKSDB_NAMESPACE::Status::OK();
  }

  uint64_t instance_id_ = 0;
  NoFDBFullServerOptions options_;
  ROCKSDB_NAMESPACE::DB* db_raw_ = nullptr;
  ROCKSDB_NAMESPACE::NoFDBImpl* nofdb_ = nullptr;
  std::vector<std::unique_ptr<NoFDBOwnerDataPoller>> pollers_;
};

class NoFDBFullServer::ControlService : public nofdb::DBMaintainService {
 public:
  explicit ControlService(NoFDBFullServer* server) : server_(server) {}

  void SendMaintainMsg(google::protobuf::RpcController*,
                       const nofdb::DBMaintainRequest* request,
                       nofdb::DBMaintainReply* reply,
                       google::protobuf::Closure* done) override {
    brpc::ClosureGuard guard(done);
    if (request == nullptr || reply == nullptr) {
      return;
    }
    switch (request->type()) {
      case nofdb::CHECK:
      case nofdb::PAUSE:
        reply->set_ok(true);
        break;
      case nofdb::PULL:
        reply->set_ok(true);
        reply->set_data(server_ == nullptr ? std::string()
                                           : server_->SerializeNodeInfoForControlPlane());
        break;
      case nofdb::STOP:
        reply->set_ok(true);
        if (server_ != nullptr) {
          server_->stop_requested_.store(true, std::memory_order_release);
        }
        break;
      case nofdb::PREPARE_FULL_OWNER:
      case nofdb::RECOVER_FULL_OWNER: {
        nofdb::DBFullOwnerRecoveryCommand command;
        nofdb::DBFullOwnerRecoveryReply recovery_reply;
        if (!command.ParseFromString(request->data())) {
          reply->set_ok(false);
          reply->set_data("invalid DBFullOwnerRecoveryCommand payload");
          break;
        }
        if (server_ == nullptr) {
          recovery_reply.set_ok(false);
          recovery_reply.set_status("missing NoFDB full server");
        } else if (request->type() == nofdb::PREPARE_FULL_OWNER) {
          server_->PrepareFullOwner(command, &recovery_reply);
        } else {
          server_->RecoverFullOwner(command, &recovery_reply);
        }
        reply->set_ok(recovery_reply.ok());
        std::string encoded;
        recovery_reply.SerializeToString(&encoded);
        reply->set_data(encoded);
        break;
      }
      case nofdb::PUSH:
        reply->set_ok(false);
        reply->set_data("NoFDB full server does not support legacy degrade PUSH");
        break;
      default:
        reply->set_ok(false);
        reply->set_data("unsupported NoFDB maintain operation");
        break;
    }
  }

 private:
  NoFDBFullServer* server_ = nullptr;
};

NoFDBFullServer::NoFDBFullServer(NoFDBFullServerOptions options)
    : options_(std::move(options)) {}

NoFDBFullServer::~NoFDBFullServer() {
  Stop();
  Join();
}

ROCKSDB_NAMESPACE::Status NoFDBFullServer::Start() {
  if (options_.logical_node_id == 0 && options_.node_id != 0) {
    options_.logical_node_id = options_.node_id;
  }
  ROCKSDB_NAMESPACE::Status status = ValidateInstanceOptions(options_);
  if (!status.ok()) {
    return status;
  }
  status = StartInitialInstance();
  if (!status.ok()) {
    return status;
  }
  if (!options_.enable_control_plane) {
    return ROCKSDB_NAMESPACE::Status::OK();
  }
  return StartControlPlane();
}

void NoFDBFullServer::Stop() {
  stop_requested_.store(true, std::memory_order_release);
  {
    std::lock_guard<std::mutex> lock(instances_mu_);
    for (auto& instance : instances_) {
      if (instance != nullptr) {
        instance->Stop();
      }
    }
  }
  if (control_server_ != nullptr) {
    control_server_->Stop(0);
  }
}

void NoFDBFullServer::Join() {
  {
    std::lock_guard<std::mutex> lock(instances_mu_);
    for (auto& instance : instances_) {
      if (instance != nullptr) {
        instance->Join();
      }
    }
  }
  if (control_server_ != nullptr) {
    control_server_->Join();
  }
}

ROCKSDB_NAMESPACE::Status NoFDBFullServer::StartInitialInstance() {
  uint64_t instance_id = 0;
  return CreateAndStartInstance(options_, &instance_id, nullptr);
}

ROCKSDB_NAMESPACE::Status NoFDBFullServer::ValidateInstanceOptions(
    const NoFDBFullServerOptions& options) const {
  if (options.kvs_num != 1) {
    return ROCKSDB_NAMESPACE::Status::NotSupported(
        "NoFDB full owner poller server currently supports kvs_num=1");
  }
  if (options.thread_num == 0 || options.ports.size() < options.thread_num) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB full server requires one data port per owner thread");
  }
  if (options.node_ip.empty()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB full server requires node_ip");
  }
  if (options.require_owner_affinity &&
      options.owner_core_ids.size() < options.thread_num) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB full server requires one owner core id per owner thread");
  }
  const uint32_t route_owner_count = EffectiveRouteOwnerCount(options);
  if (route_owner_count == 0 ||
      options.global_owner_base + options.thread_num > route_owner_count) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB full server requires a valid global owner range");
  }
  if (options.replication_mode ==
          NoFDBReplicationMode::kRpcReplication &&
      options.storage_replica_mode !=
          NoFDBStorageReplicaMode::kLocalNvmeOnly) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "rpc_replication requires storage replica mode local_nvme_only");
  }
  if (options.replication_mode !=
          NoFDBReplicationMode::kRpcReplication &&
      options.storage_replica_mode ==
          NoFDBStorageReplicaMode::kLocalNvmeOnly) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "local_nvme_only storage mode is reserved for rpc_replication");
  }
  if (options.replication_mode ==
      NoFDBReplicationMode::kRpcReplication) {
    if (options.owner_data_transport ==
        NoFDBOwnerDataTransport::kTcpBaiduStd) {
      return ROCKSDB_NAMESPACE::Status::NotSupported(
          "rpc_replication is supported only on native TCP/RDMA owner data "
          "transports");
    }
    if (options.rpc_replica_owner_endpoints.size() < options.thread_num) {
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "rpc_replication requires secondary endpoints for every owner");
    }
    for (uint32_t owner = 0; owner < options.thread_num; ++owner) {
      if (options.rpc_replica_owner_endpoints[owner].empty()) {
        return ROCKSDB_NAMESPACE::Status::InvalidArgument(
            "rpc_replication owner has no secondary endpoints");
      }
    }
    const char* env_addrs = std::getenv("NOFDB_SERVER_ADDRS");
    const std::string nof_addrs =
        env_addrs != nullptr ? std::string(env_addrs) : std::string();
    if (nof_addrs.empty()) {
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "rpc_replication requires explicit local-only NOFDB_SERVER_ADDRS");
    }
    if (ContainsNoFAddrSeparator(nof_addrs) ||
        !IsLocalPcieNoFAddrForNode(nof_addrs, options.node_id)) {
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "rpc_replication requires exactly one local PCIe NOFDB_SERVER_ADDRS "
          "entry matching this node_id");
    }
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBFullServer::CreateAndStartInstance(
    const NoFDBFullServerOptions& options, uint64_t* instance_id,
    std::vector<NoFDBHighPerformanceClientEndpoint>* endpoints,
    const std::string& degraded_event_prefix) {
  ROCKSDB_NAMESPACE::Status status = ValidateInstanceOptions(options);
  if (!status.ok()) {
    return status;
  }
  uint64_t new_instance_id = 0;
  {
    std::lock_guard<std::mutex> lock(instances_mu_);
    new_instance_id = next_instance_id_++;
  }
  std::unique_ptr<NoFDBFullOwnerInstance> instance(
      new NoFDBFullOwnerInstance(new_instance_id, options));
  const bool replacement = options.is_degraded_service;
  const std::string event_prefix =
      replacement ? (degraded_event_prefix.empty() ? "replacement"
                                                   : degraded_event_prefix)
                  : "initial";
  RecordEval11Event(event_prefix + "_start_begin",
                    new_instance_id,
                    options.is_degraded_service ? "degraded=1" : "degraded=0");
  status = instance->Start();
  if (!status.ok()) {
    RecordEval11Event(event_prefix + "_start_failed",
                      new_instance_id,
                      status.ToString());
    return status;
  }
  if (endpoints != nullptr) {
    *endpoints = instance->Endpoints();
  }
  {
    std::lock_guard<std::mutex> lock(instances_mu_);
    instances_.push_back(std::move(instance));
  }
  if (instance_id != nullptr) {
    *instance_id = new_instance_id;
  }
  RecordEval11Event(event_prefix + "_ready",
                    new_instance_id,
                    options.is_degraded_service ? "degraded=1" : "degraded=0");
  return ROCKSDB_NAMESPACE::Status::OK();
}

void NoFDBFullServer::RecordEval11Event(const std::string& event,
                                        uint64_t instance_id,
                                        const std::string& detail) const {
  if (options_.eval11_recovery_event_file.empty()) {
    return;
  }
  std::ofstream out(options_.eval11_recovery_event_file,
                    std::ios::out | std::ios::app);
  if (!out.is_open()) {
    return;
  }
  out << NowNs() << '\t' << event << '\t' << instance_id << '\t'
      << detail << '\n';
}

std::string NoFDBFullServer::SerializeNodeInfoForControlPlane() const {
  NodeInfo node_info;
  node_info.node_id = options_.node_id;
  node_info.node_ip = options_.node_ip;
  node_info.maintainer_port = EffectiveControlPort(options_);
  node_info.remaining_cpu_cores = "";
  node_info.remaining_ports = "";

  std::lock_guard<std::mutex> lock(instances_mu_);
  for (const auto& instance : instances_) {
    if (instance == nullptr) {
      continue;
    }
    const NoFDBFullServerOptions& options = instance->options();
    KVSInfo kvs;
    kvs.kvs_id = static_cast<uint32_t>(instance->instance_id());
    kvs.belong_to_node_id = options.node_id;
    kvs.required_cpu_core_num = static_cast<uint32_t>(options.thread_num);
    kvs.using_cpu_cores = JoinCoreIds(options.owner_core_ids,
                                      options.thread_num);
    kvs.using_ports = JoinPorts(options.ports, options.thread_num);
    const auto replicas =
        split_server_addrs(ROCKSDB_NAMESPACE::NoFDBConfig::server_addrs);
    for (const auto& replica : replicas) {
      kvs.replications.emplace_back(replica.first, replica.second);
    }
    node_info.kvses.push_back(std::move(kvs));
  }
  return SerializeNodeInfoToString(node_info);
}

void NoFDBFullServer::HandleFullOwnerRecoveryCommand(
    const nofdb::DBFullOwnerRecoveryCommand& command,
    nofdb::DBFullOwnerRecoveryReply* reply, bool prepare_only) {
  if (reply == nullptr) {
    return;
  }
  reply->set_ok(false);
  if (!options_.eval11_monitor_recovery_enabled) {
    reply->set_status("Eval11 full-owner recovery is disabled");
    return;
  }
  if (!command.has_failed_node_id() ||
      !command.has_failed_global_owner_base() ||
      !command.has_owner_thread_num() ||
      !command.has_replacement_ports() ||
      !command.has_replacement_core_ids() ||
      !command.has_db_path()) {
    reply->set_status("missing required full-owner recovery fields");
    return;
  }

  NoFDBFullServerOptions recovery_options = options_;
  recovery_options.is_degraded_service = true;
  recovery_options.force_fresh = false;
  recovery_options.logical_node_id = command.failed_node_id();
  recovery_options.global_owner_base = command.failed_global_owner_base();
  recovery_options.thread_num = command.owner_thread_num();
  if (command.has_failed_global_owner_count() &&
      command.failed_global_owner_count() != 0) {
    recovery_options.global_owner_count =
        command.failed_global_owner_count();
    if (recovery_options.global_owner_base + recovery_options.thread_num >
        recovery_options.global_owner_count) {
      reply->set_status(
          "failed_global_owner_count is smaller than replacement owner range");
      return;
    }
  }
  if (command.has_replacement_node_ip() &&
      !command.replacement_node_ip().empty()) {
    recovery_options.node_ip = command.replacement_node_ip();
  }
  recovery_options.db_path = command.db_path();

  std::string parse_error;
  recovery_options.ports =
      ParsePortList(command.replacement_ports(), &parse_error);
  if (!parse_error.empty()) {
    reply->set_status(parse_error);
    return;
  }
  recovery_options.owner_core_ids =
      ParseCoreIdList(command.replacement_core_ids(), &parse_error);
  if (!parse_error.empty()) {
    reply->set_status(parse_error);
    return;
  }
  if (command.has_owner_data_transport() &&
      !ParseTransportName(command.owner_data_transport(),
                          &recovery_options.owner_data_transport)) {
    reply->set_status("invalid owner_data_transport");
    return;
  }
  if (command.has_replication_mode() &&
      !ParseReplicationModeName(command.replication_mode(),
                                &recovery_options.replication_mode)) {
    reply->set_status("invalid replication_mode");
    return;
  }
  if (command.has_storage_replica_mode() &&
      !ParseStorageReplicaModeName(command.storage_replica_mode(),
                                   &recovery_options.storage_replica_mode)) {
    reply->set_status("invalid storage_replica_mode");
    return;
  }
  if (command.has_nof_server_addrs() &&
      !command.nof_server_addrs().empty()) {
    setenv("NOFDB_SERVER_ADDRS", command.nof_server_addrs().c_str(), 1);
    setenv("NOFDB_FOREGROUND_SERVER_ADDRS", command.nof_server_addrs().c_str(),
           1);
    // Keep the background address mapping process-local. Eval11 replacement
    // owners inherit the recovery node's local background/flush path, while
    // the command's nof_server_addrs describes the failed logical owner's
    // foreground replica set.
  }

  {
    std::lock_guard<std::mutex> lock(instances_mu_);
    for (const auto& instance : instances_) {
      if (instance == nullptr) {
        continue;
      }
      const NoFDBFullServerOptions& existing = instance->options();
      if (!existing.is_degraded_service ||
          existing.logical_node_id != recovery_options.logical_node_id ||
          existing.global_owner_base != recovery_options.global_owner_base ||
          existing.thread_num != recovery_options.thread_num) {
        continue;
      }
      const std::vector<NoFDBHighPerformanceClientEndpoint> endpoints =
          instance->Endpoints();
      for (size_t i = 0; i < endpoints.size(); ++i) {
        nofdb::DBFullOwnerEndpoint* endpoint = reply->add_endpoints();
        endpoint->set_route_owner_id(existing.global_owner_base +
                                     static_cast<uint32_t>(i));
        endpoint->set_host(endpoints[i].host);
        endpoint->set_port(endpoints[i].port);
      }
      reply->set_replacement_instance_id(instance->instance_id());
      reply->set_ready_time_ns(NowNs());
      reply->set_ok(true);
      reply->set_status(prepare_only ? "prepared_existing" : "ok_existing");
      RecordEval11Event(prepare_only ? "replacement_prepare_reuse"
                                     : "replacement_reuse",
                        instance->instance_id(), "degraded=1");
      return;
    }
  }

  std::set<uint16_t> used_ports;
  std::set<int> used_cores;
  {
    std::lock_guard<std::mutex> lock(instances_mu_);
    for (const auto& instance : instances_) {
      if (instance == nullptr) {
        continue;
      }
      const NoFDBFullServerOptions& existing = instance->options();
      for (size_t i = 0;
           i < existing.ports.size() && i < existing.thread_num; ++i) {
        used_ports.insert(existing.ports[i]);
      }
      for (size_t i = 0;
           i < existing.owner_core_ids.size() && i < existing.thread_num; ++i) {
        used_cores.insert(existing.owner_core_ids[i]);
      }
      if (!existing.background_core_ids.empty()) {
        std::string existing_background_parse_error;
        const std::vector<int> background_cores =
            ParseCoreIdList(existing.background_core_ids,
                            &existing_background_parse_error);
        if (!existing_background_parse_error.empty()) {
          reply->set_status(existing_background_parse_error);
          return;
        }
        for (int core : background_cores) {
          used_cores.insert(core);
        }
      }
    }
  }
  for (uint16_t port : recovery_options.ports) {
    if (used_ports.find(port) != used_ports.end()) {
      reply->set_status("replacement port conflicts with existing owner");
      return;
    }
  }
  for (int core : recovery_options.owner_core_ids) {
    if (used_cores.find(core) != used_cores.end()) {
      reply->set_status("replacement core conflicts with existing owner");
      return;
    }
    used_cores.insert(core);
  }
  if (command.has_replacement_background_core_ids() &&
      !command.replacement_background_core_ids().empty()) {
    recovery_options.background_core_ids =
        command.replacement_background_core_ids();
  } else {
    reply->set_status("missing replacement background core ids");
    return;
  }
  const std::vector<int> replacement_background_cores =
      ParseCoreIdList(recovery_options.background_core_ids, &parse_error);
  if (!parse_error.empty()) {
    reply->set_status(parse_error);
    return;
  }
  for (int core : replacement_background_cores) {
    if (used_cores.find(core) != used_cores.end()) {
      reply->set_status(
          "replacement background core conflicts with existing instance");
      return;
    }
    used_cores.insert(core);
  }

  uint64_t instance_id = 0;
  std::vector<NoFDBHighPerformanceClientEndpoint> endpoints;
  const ROCKSDB_NAMESPACE::Status status =
      CreateAndStartInstance(recovery_options, &instance_id, &endpoints,
                             prepare_only ? "replacement_prepare"
                                          : std::string());
  if (!status.ok()) {
    reply->set_status(status.ToString());
    return;
  }
  for (size_t i = 0; i < endpoints.size(); ++i) {
    nofdb::DBFullOwnerEndpoint* endpoint = reply->add_endpoints();
    endpoint->set_route_owner_id(recovery_options.global_owner_base +
                                 static_cast<uint32_t>(i));
    endpoint->set_host(endpoints[i].host);
    endpoint->set_port(endpoints[i].port);
  }
  reply->set_replacement_instance_id(instance_id);
  reply->set_ready_time_ns(NowNs());
  reply->set_ok(true);
  reply->set_status(prepare_only ? "prepared" : "ok");
}

void NoFDBFullServer::PrepareFullOwner(
    const nofdb::DBFullOwnerRecoveryCommand& command,
    nofdb::DBFullOwnerRecoveryReply* reply) {
  HandleFullOwnerRecoveryCommand(command, reply, true);
}

void NoFDBFullServer::RecoverFullOwner(
    const nofdb::DBFullOwnerRecoveryCommand& command,
    nofdb::DBFullOwnerRecoveryReply* reply) {
  HandleFullOwnerRecoveryCommand(command, reply, false);
}

ROCKSDB_NAMESPACE::Status NoFDBFullServer::StartControlPlane() {
  control_service_.reset(new ControlService(this));
  control_server_.reset(new brpc::Server);
  if (control_server_->AddService(control_service_.get(),
                                  brpc::SERVER_DOESNT_OWN_SERVICE) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError(
        "NoFDB full server failed to add control service");
  }
  brpc::ServerOptions options;
  options.use_rdma = ROCKSDB_NAMESPACE::NoFDBConfig::public_use_rdma;
  options.num_threads = 1;
  const std::string control_addr =
      options_.listen_ip + ":" +
      std::to_string(EffectiveControlPort(options_));
  if (control_server_->Start(control_addr.c_str(), &options) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError(
        "NoFDB full server failed to start control service");
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

}  // namespace nofdb_rpc
