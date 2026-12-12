#include "nofdb_full_server.h"

#include <execinfo.h>
#include <gflags/gflags.h>
#include <glog/logging.h>
#include <signal.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <queue>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include "rpc_utils.h"

DEFINE_uint32(node_id, 0, "server node id");
DEFINE_string(node_ip, "", "local internal ipv4 address");
DEFINE_string(listen_ip, "0.0.0.0", "local listen ipv4 address");
DEFINE_string(ports, "", "comma-separated owner data ports");
DEFINE_uint32(kvs_num, 1, "amount of KVDB instances; full owner poller supports 1");
DEFINE_uint64(thread_num, 1, "owner thread count");
DEFINE_uint32(global_owner_count, 0,
              "total owner count in the client-visible key routing space; 0 uses thread_num");
DEFINE_uint32(global_owner_base, 0,
              "first client-visible owner id served by this process");
DEFINE_uint64(wal_buffer_size, 4096, "WAL buffer size in blocks");
DEFINE_string(db_path, "/mnt/nofdb", "NoFDB DB path/name");
DEFINE_string(nofdb_rdma_device, "",
              "RDMA device name for native_rdma owner data backend; empty selects first device");
DEFINE_uint32(nofdb_rdma_ib_port, 1, "RDMA IB/RoCE port for native_rdma owner data backend");
DEFINE_int32(nofdb_rdma_gid_index, -1,
             "RDMA GID index for native_rdma owner data backend; -1 uses 0");
DEFINE_uint32(nofdb_rdma_cq_depth, 1024, "native_rdma CQ depth per owner connection");
DEFINE_uint32(nofdb_rdma_send_queue_depth, 256,
              "native_rdma send queue depth per owner connection");
DEFINE_uint32(nofdb_rdma_recv_queue_depth, 256,
              "native_rdma receive queue depth per owner connection");
DEFINE_uint32(nofdb_rdma_buffer_size, 65536,
              "native_rdma registered SEND/RECV buffer size");
DEFINE_uint32(nofdb_rdma_send_buffer_count, 256,
              "native_rdma registered SEND buffer count per owner connection");
DEFINE_uint32(nofdb_rdma_recv_buffer_count, 256,
              "native_rdma registered RECV buffer count per owner connection");
DEFINE_uint32(nofdb_rdma_poll_cq_batch, 32,
              "native_rdma CQ completions polled per owner loop iteration");
DEFINE_int32(nofdb_rdma_traffic_class, -1,
             "native_rdma RoCE GRH traffic class; -1 leaves default");
DEFINE_bool(nofdb_force_fresh, false, "destructively initialize a fresh NoFDB DB");
DEFINE_bool(nofdb_read_kv_cache_enabled, true,
            "enable NoFDB read KV cache at startup; can be toggled later by native control");
DEFINE_uint64(nofdb_read_kv_cache_read_entries, 1000,
              "NoFDB read KV cache read partition entries per owner");
DEFINE_uint64(nofdb_read_kv_cache_recent_write_entries, 1000,
              "NoFDB read KV cache recent-write partition entries per owner");
DEFINE_bool(enable_control_plane, false,
            "start the legacy bRPC control-plane server; disabled on the performance data path");
DEFINE_bool(eval11_monitor_recovery_enabled, false,
            "enable Eval11-only monitor driven in-process full-owner recovery");
DEFINE_string(eval11_recovery_event_file, "",
              "Eval11 server-side recovery event TSV path");
DEFINE_uint32(control_port, 0,
              "control-plane port; 0 uses NoFDBConfig::heartbeat_port");
DEFINE_string(nofdb_diag_export, "", "legacy compatibility flag; diagnostics are not exported by this server yet");
DEFINE_string(nofdb_diag_level, "off", "legacy compatibility flag");
DEFINE_bool(nofdb_request_trace, false, "legacy compatibility flag");
DEFINE_uint64(nofdb_request_trace_sample_rate, 1000, "legacy compatibility flag");
DEFINE_uint64(nofdb_request_trace_max_events, 200000, "legacy compatibility flag");
DEFINE_bool(nofdb_latency_breakdown, false,
            "enable sampled full-RPC server-side latency breakdown export");
DEFINE_string(nofdb_latency_breakdown_dir, "",
              "directory for sampled full-RPC latency breakdown TSV files");
DEFINE_uint64(nofdb_latency_sample_start_op, 5001,
              "first per-owner operation sequence eligible for latency sampling");
DEFINE_uint64(nofdb_latency_sample_count, 2000,
              "maximum sampled operations per owner for latency breakdown");
DEFINE_uint64(nofdb_latency_sample_rate, 1,
              "sample every N eligible operations inside the sample window");
DEFINE_string(owner_core_ids, "",
              "comma-separated CPU core ids for owner poller threads");
DEFINE_string(background_core_ids, "",
              "comma-separated CPU core ids for NoFDB background poller threads; "
              "empty uses the RocksDB/NoFDB default");
DEFINE_uint32(background_worker_count, 0,
              "NoFDB background poller worker count; 0 uses the RocksDB/NoFDB default");
DEFINE_bool(require_owner_affinity, true,
            "fail startup if owner poller affinity cannot be set");
DEFINE_int32(owner_socket_rcvbuf_bytes, 0,
             "owner TCP receive socket buffer size; 0 keeps system default");
DEFINE_int32(owner_socket_sndbuf_bytes, 0,
             "owner TCP send socket buffer size; 0 keeps system default");
DEFINE_int32(owner_socket_priority, -1,
             "owner native TCP SO_PRIORITY; -1 leaves system default");
DEFINE_bool(owner_tcp_nodelay, true,
            "enable TCP_NODELAY on owner TCP data connections");
DEFINE_bool(owner_tcp_quickack, true,
            "enable TCP_QUICKACK refresh on native owner TCP data connections");
DEFINE_string(owner_data_transport, "tcp_native",
              "owner data transport: tcp_native, tcp_baidu_std, or native_rdma");
DEFINE_string(nofdb_replication_mode, "default_nvmeof",
              "end-to-end replica mode: default_nvmeof, wal_buffered_nvmeof, or rpc_replication");
DEFINE_string(nofdb_storage_replica_mode, "",
              "storage replica mode: nof_replicated, wal_buffered_nof, or local_nvme_only; empty derives from nofdb_replication_mode");
DEFINE_string(rpc_replica_owner_addrs, "",
              "semicolon-separated per-owner secondary endpoint lists for rpc_replication, e.g. host1:port,host2:port;host1:port,host2:port");

namespace {

std::atomic<bool> g_stop{false};
std::atomic<int> g_last_signal{0};

void HandleSignal(int sig) {
  g_last_signal.store(sig, std::memory_order_release);
  g_stop.store(true, std::memory_order_release);
  const char message[] = "NoFDB full server received stop signal\n";
  (void)write(STDERR_FILENO, message, sizeof(message) - 1);
}

void HandleCrashSignal(int sig) {
  const char message[] = "NoFDB full server crash backtrace:\n";
  (void)write(STDERR_FILENO, message, sizeof(message) - 1);
  void* frames[64];
  const int frame_count = backtrace(frames, 64);
  backtrace_symbols_fd(frames, frame_count, STDERR_FILENO);
  signal(sig, SIG_DFL);
  raise(sig);
}

void InstallSignalHandlers() {
  signal(SIGINT, HandleSignal);
  signal(SIGTERM, HandleSignal);
  signal(SIGSEGV, HandleCrashSignal);
  signal(SIGABRT, HandleCrashSignal);
  signal(SIGBUS, HandleCrashSignal);
  signal(SIGILL, HandleCrashSignal);
}

std::vector<uint16_t> ParsePortsOrExit(const std::string& ports) {
  size_t count = 0;
  std::queue<uint16_t> queue = split_ports_string(ports, count);
  std::vector<uint16_t> result;
  result.reserve(count);
  while (!queue.empty()) {
    result.push_back(queue.front());
    queue.pop();
  }
  return result;
}

std::vector<int> ParseCoreIdsOrExit(const std::string& core_ids) {
  std::vector<int> result;
  if (core_ids.empty()) {
    return result;
  }
  std::stringstream ss(core_ids);
  std::string token;
  while (std::getline(ss, token, ',')) {
    if (token.empty()) {
      std::cerr << "invalid empty owner core id in --owner_core_ids"
                << std::endl;
      std::exit(2);
    }
    char* end = nullptr;
    const long value = std::strtol(token.c_str(), &end, 10);
    if (end == token.c_str() || *end != '\0' || value < 0) {
      std::cerr << "invalid owner core id: " << token << std::endl;
      std::exit(2);
    }
    result.push_back(static_cast<int>(value));
  }
  return result;
}

nofdb_rpc::NoFDBOwnerDataTransport ParseOwnerDataTransportOrExit(
    const std::string& transport) {
  if (transport == "tcp_native" || transport == "native_tcp" ||
      transport == "tcp") {
    return nofdb_rpc::NoFDBOwnerDataTransport::kNativeTcp;
  }
  if (transport == "tcp_baidu_std" ||
      transport == "tcp_baidu_std_legacy" ||
      transport == "baidu_std") {
    return nofdb_rpc::NoFDBOwnerDataTransport::kTcpBaiduStd;
  }
  if (transport == "native_rdma") {
    return nofdb_rpc::NoFDBOwnerDataTransport::kNativeRdma;
  }
  std::cerr << "invalid --owner_data_transport: " << transport
            << " (expected tcp_native, tcp_baidu_std, or native_rdma)"
            << std::endl;
  std::exit(2);
}

nofdb_rpc::NoFDBReplicationMode ParseReplicationModeOrExit(
    const std::string& mode) {
  if (mode == "default_nvmeof" || mode == "nvmeof") {
    return nofdb_rpc::NoFDBReplicationMode::kDefaultNvmeOf;
  }
  if (mode == "wal_buffered_nvmeof") {
    return nofdb_rpc::NoFDBReplicationMode::kWalBufferedNvmeOf;
  }
  if (mode == "rpc_replication" || mode == "rpc_baseline") {
    return nofdb_rpc::NoFDBReplicationMode::kRpcReplication;
  }
  std::cerr << "invalid --nofdb_replication_mode: " << mode
            << " (expected default_nvmeof, wal_buffered_nvmeof, or rpc_replication)"
            << std::endl;
  std::exit(2);
}

nofdb_rpc::NoFDBStorageReplicaMode DeriveStorageReplicaMode(
    nofdb_rpc::NoFDBReplicationMode mode) {
  switch (mode) {
    case nofdb_rpc::NoFDBReplicationMode::kDefaultNvmeOf:
      return nofdb_rpc::NoFDBStorageReplicaMode::kNoFReplicated;
    case nofdb_rpc::NoFDBReplicationMode::kWalBufferedNvmeOf:
      return nofdb_rpc::NoFDBStorageReplicaMode::kWalBufferedNoF;
    case nofdb_rpc::NoFDBReplicationMode::kRpcReplication:
      return nofdb_rpc::NoFDBStorageReplicaMode::kLocalNvmeOnly;
  }
  return nofdb_rpc::NoFDBStorageReplicaMode::kNoFReplicated;
}

nofdb_rpc::NoFDBStorageReplicaMode ParseStorageReplicaModeOrExit(
    const std::string& mode,
    nofdb_rpc::NoFDBReplicationMode replication_mode) {
  if (mode.empty()) {
    return DeriveStorageReplicaMode(replication_mode);
  }
  if (mode == "nof_replicated") {
    return nofdb_rpc::NoFDBStorageReplicaMode::kNoFReplicated;
  }
  if (mode == "wal_buffered_nof") {
    return nofdb_rpc::NoFDBStorageReplicaMode::kWalBufferedNoF;
  }
  if (mode == "local_nvme_only") {
    return nofdb_rpc::NoFDBStorageReplicaMode::kLocalNvmeOnly;
  }
  std::cerr << "invalid --nofdb_storage_replica_mode: " << mode
            << " (expected nof_replicated, wal_buffered_nof, or local_nvme_only)"
            << std::endl;
  std::exit(2);
}

const char* ReplicationModeName(nofdb_rpc::NoFDBReplicationMode mode) {
  switch (mode) {
    case nofdb_rpc::NoFDBReplicationMode::kDefaultNvmeOf:
      return "default_nvmeof";
    case nofdb_rpc::NoFDBReplicationMode::kWalBufferedNvmeOf:
      return "wal_buffered_nvmeof";
    case nofdb_rpc::NoFDBReplicationMode::kRpcReplication:
      return "rpc_replication";
  }
  return "unknown";
}

const char* StorageReplicaModeName(
    nofdb_rpc::NoFDBStorageReplicaMode mode) {
  switch (mode) {
    case nofdb_rpc::NoFDBStorageReplicaMode::kNoFReplicated:
      return "nof_replicated";
    case nofdb_rpc::NoFDBStorageReplicaMode::kWalBufferedNoF:
      return "wal_buffered_nof";
    case nofdb_rpc::NoFDBStorageReplicaMode::kLocalNvmeOnly:
      return "local_nvme_only";
  }
  return "unknown";
}

nofdb_rpc::NoFDBHighPerformanceClientEndpoint ParseEndpointOrExit(
    const std::string& token) {
  const size_t colon = token.rfind(':');
  if (colon == std::string::npos || colon == 0 || colon + 1 >= token.size()) {
    std::cerr << "invalid rpc replica endpoint: " << token << std::endl;
    std::exit(2);
  }
  nofdb_rpc::NoFDBHighPerformanceClientEndpoint endpoint;
  endpoint.host = token.substr(0, colon);
  char* end = nullptr;
  const long port = std::strtol(token.c_str() + colon + 1, &end, 10);
  if (end == token.c_str() + colon + 1 || *end != '\0' || port <= 0 ||
      port > 65535) {
    std::cerr << "invalid rpc replica endpoint port: " << token << std::endl;
    std::exit(2);
  }
  endpoint.port = static_cast<uint16_t>(port);
  return endpoint;
}

std::vector<std::vector<nofdb_rpc::NoFDBHighPerformanceClientEndpoint>>
ParseRpcReplicaOwnerAddrsOrExit(const std::string& raw,
                                uint64_t owner_count) {
  std::vector<std::vector<nofdb_rpc::NoFDBHighPerformanceClientEndpoint>>
      result(owner_count);
  if (raw.empty()) {
    return result;
  }
  std::stringstream owners(raw);
  std::string owner_group;
  uint64_t owner = 0;
  while (std::getline(owners, owner_group, ';')) {
    if (owner >= owner_count) {
      std::cerr << "too many groups in --rpc_replica_owner_addrs"
                << std::endl;
      std::exit(2);
    }
    std::stringstream endpoints(owner_group);
    std::string endpoint;
    while (std::getline(endpoints, endpoint, ',')) {
      if (endpoint.empty()) {
        continue;
      }
      result[owner].push_back(ParseEndpointOrExit(endpoint));
    }
    ++owner;
  }
  if (owner_count == 1 && owner == 0) {
    return result;
  }
  if (owner != owner_count) {
    std::cerr << "--rpc_replica_owner_addrs must provide one group per owner"
              << std::endl;
    std::exit(2);
  }
  return result;
}

}  // namespace

int main(int argc, char* argv[]) {
  google::InitGoogleLogging(argv[0]);
  google::ParseCommandLineFlags(&argc, &argv, true);

  InstallSignalHandlers();

  nofdb_rpc::NoFDBFullServerOptions options;
  options.node_id = FLAGS_node_id;
  options.logical_node_id = FLAGS_node_id;
  options.node_ip = FLAGS_node_ip;
  options.listen_ip = FLAGS_listen_ip;
  options.ports = ParsePortsOrExit(FLAGS_ports);
  options.kvs_num = FLAGS_kvs_num;
  options.thread_num = FLAGS_thread_num;
  options.global_owner_count = FLAGS_global_owner_count;
  options.global_owner_base = FLAGS_global_owner_base;
  options.wal_buffer_size = FLAGS_wal_buffer_size;
  options.db_path = FLAGS_db_path;
  options.force_fresh = FLAGS_nofdb_force_fresh;
  options.read_kv_cache_enabled = FLAGS_nofdb_read_kv_cache_enabled;
  options.read_kv_cache_read_entries =
      FLAGS_nofdb_read_kv_cache_read_entries;
  options.read_kv_cache_recent_write_entries =
      FLAGS_nofdb_read_kv_cache_recent_write_entries;
  options.enable_control_plane = FLAGS_enable_control_plane;
  options.eval11_monitor_recovery_enabled =
      FLAGS_eval11_monitor_recovery_enabled;
  options.eval11_recovery_event_file = FLAGS_eval11_recovery_event_file;
  options.control_port = FLAGS_control_port;
  options.owner_core_ids = ParseCoreIdsOrExit(FLAGS_owner_core_ids);
  options.background_core_ids = FLAGS_background_core_ids;
  options.background_worker_count = FLAGS_background_worker_count;
  options.require_owner_affinity = FLAGS_require_owner_affinity;
  options.owner_socket_rcvbuf_bytes = FLAGS_owner_socket_rcvbuf_bytes;
  options.owner_socket_sndbuf_bytes = FLAGS_owner_socket_sndbuf_bytes;
  if (FLAGS_owner_socket_priority < -1 ||
      FLAGS_owner_socket_priority > 255) {
    std::cerr << "invalid --owner_socket_priority: "
              << FLAGS_owner_socket_priority << std::endl;
    google::ShutdownGoogleLogging();
    return 2;
  }
  options.owner_socket_priority = FLAGS_owner_socket_priority;
  options.owner_tcp_nodelay = FLAGS_owner_tcp_nodelay;
  options.owner_tcp_quickack = FLAGS_owner_tcp_quickack;
  options.latency_breakdown_options.enabled = FLAGS_nofdb_latency_breakdown;
  options.latency_breakdown_options.export_dir =
      FLAGS_nofdb_latency_breakdown_dir;
  options.latency_breakdown_options.sample_start_op =
      FLAGS_nofdb_latency_sample_start_op;
  options.latency_breakdown_options.sample_count =
      FLAGS_nofdb_latency_sample_count;
  options.latency_breakdown_options.sample_rate =
      FLAGS_nofdb_latency_sample_rate;
  if (FLAGS_nofdb_rdma_ib_port == 0 || FLAGS_nofdb_rdma_ib_port > 255) {
    std::cerr << "invalid --nofdb_rdma_ib_port: "
              << FLAGS_nofdb_rdma_ib_port
              << std::endl;
    google::ShutdownGoogleLogging();
    return 2;
  }
  options.owner_rdma_options.device_name = FLAGS_nofdb_rdma_device;
  options.owner_rdma_options.ib_port =
      static_cast<uint8_t>(FLAGS_nofdb_rdma_ib_port);
  options.owner_rdma_options.gid_index = FLAGS_nofdb_rdma_gid_index;
  options.owner_rdma_options.cq_depth = FLAGS_nofdb_rdma_cq_depth;
  options.owner_rdma_options.send_queue_depth =
      FLAGS_nofdb_rdma_send_queue_depth;
  options.owner_rdma_options.recv_queue_depth =
      FLAGS_nofdb_rdma_recv_queue_depth;
  options.owner_rdma_options.buffer_size = FLAGS_nofdb_rdma_buffer_size;
  options.owner_rdma_options.send_buffer_count =
      FLAGS_nofdb_rdma_send_buffer_count;
  options.owner_rdma_options.recv_buffer_count =
      FLAGS_nofdb_rdma_recv_buffer_count;
  options.owner_rdma_options.poll_cq_batch = FLAGS_nofdb_rdma_poll_cq_batch;
  if (FLAGS_nofdb_rdma_traffic_class < -1 ||
      FLAGS_nofdb_rdma_traffic_class > 255) {
    std::cerr << "invalid --nofdb_rdma_traffic_class: "
              << FLAGS_nofdb_rdma_traffic_class << std::endl;
    google::ShutdownGoogleLogging();
    return 2;
  }
  if (FLAGS_nofdb_rdma_traffic_class >= 0) {
    options.owner_rdma_options.traffic_class_set = true;
    options.owner_rdma_options.traffic_class =
        static_cast<uint8_t>(FLAGS_nofdb_rdma_traffic_class);
  }
  options.owner_data_transport =
      ParseOwnerDataTransportOrExit(FLAGS_owner_data_transport);
  options.replication_mode =
      ParseReplicationModeOrExit(FLAGS_nofdb_replication_mode);
  options.storage_replica_mode = ParseStorageReplicaModeOrExit(
      FLAGS_nofdb_storage_replica_mode, options.replication_mode);
  options.rpc_replica_owner_endpoints = ParseRpcReplicaOwnerAddrsOrExit(
      FLAGS_rpc_replica_owner_addrs, options.thread_num);

  std::cout << "NoFDB full owner-poller server starting\n"
            << "  node_id: " << options.node_id << "\n"
            << "  node_ip: " << options.node_ip << "\n"
            << "  listen_ip: " << options.listen_ip << "\n"
            << "  owner threads: " << options.thread_num << "\n"
            << "  global owner base: " << options.global_owner_base << "\n"
            << "  global owner count: "
            << (options.global_owner_count == 0
                    ? static_cast<uint32_t>(options.thread_num)
                    : options.global_owner_count)
            << "\n"
            << "  owner core ids: " << FLAGS_owner_core_ids << "\n"
            << "  background core ids: " << FLAGS_background_core_ids << "\n"
            << "  background worker count: "
            << FLAGS_background_worker_count << "\n"
            << "  owner data transport: " << FLAGS_owner_data_transport << "\n"
            << "  owner socket priority: "
            << options.owner_socket_priority << "\n"
            << "  replication mode: "
            << ReplicationModeName(options.replication_mode) << "\n"
            << "  storage replica mode: "
            << StorageReplicaModeName(options.storage_replica_mode) << "\n"
            << "  rpc replica owner addrs: "
            << FLAGS_rpc_replica_owner_addrs << "\n"
            << "  rdma device: " << FLAGS_nofdb_rdma_device << "\n"
            << "  rdma ib port: " << FLAGS_nofdb_rdma_ib_port << "\n"
            << "  rdma gid index: " << FLAGS_nofdb_rdma_gid_index << "\n"
            << "  rdma traffic class: "
            << FLAGS_nofdb_rdma_traffic_class << "\n"
            << "  require owner affinity: "
            << (options.require_owner_affinity ? "true" : "false") << "\n"
            << "  control plane: "
            << (options.enable_control_plane ? "enabled" : "disabled") << "\n"
            << "  control port: "
            << (options.control_port == 0
                    ? 0
                    : static_cast<int>(options.control_port)) << "\n"
            << "  Eval11 monitor recovery: "
            << (options.eval11_monitor_recovery_enabled ? "enabled"
                                                        : "disabled") << "\n"
            << "  Eval11 recovery event file: "
            << options.eval11_recovery_event_file << "\n"
            << "  read kv cache enabled: "
            << (options.read_kv_cache_enabled ? "true" : "false") << "\n"
            << "  read kv cache read entries: "
            << options.read_kv_cache_read_entries << "\n"
            << "  read kv cache recent-write entries: "
            << options.read_kv_cache_recent_write_entries << "\n"
            << "  latency breakdown: "
            << (options.latency_breakdown_options.enabled ? "enabled"
                                                          : "disabled") << "\n"
            << "  latency breakdown dir: "
            << options.latency_breakdown_options.export_dir << "\n"
            << "  db_path: " << options.db_path << std::endl;

  {
    nofdb_rpc::NoFDBFullServer server(options);
    ROCKSDB_NAMESPACE::Status status = server.Start();
    if (!status.ok()) {
      std::cerr << "NoFDB full server start failed: " << status.ToString()
                << std::endl;
      google::ShutdownGoogleLogging();
      return 1;
    }

    while (!g_stop.load(std::memory_order_acquire) &&
           !server.stop_requested()) {
      std::this_thread::sleep_for(std::chrono::milliseconds(200));
    }

    std::cerr << "NoFDB full server main loop exiting: g_stop="
              << (g_stop.load(std::memory_order_acquire) ? 1 : 0)
              << " last_signal="
              << g_last_signal.load(std::memory_order_acquire)
              << " server_stop_requested="
              << (server.stop_requested() ? 1 : 0) << std::endl;
    server.Stop();
    server.Join();
  }
  google::ShutdownGoogleLogging();
  return 0;
}
