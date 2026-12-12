#ifndef NOFDB_MONITOR_BRPC_H
#define NOFDB_MONITOR_BRPC_H

#include <iostream>
#include <thread>
#include <vector>
#include <queue>
#include <chrono>
#include <atomic>
#include <algorithm>
#include <iomanip>
#include <numeric>
#include <functional>
#include <mutex>
#include <condition_variable>
#include <brpc/channel.h>

#include "db.pb.h"
#include "rpc_utils.h"
#include "db/nofdb/nofdb_config_default.h"

using nofdb::DBMaintainService;
using nofdb::DBNode;
using nofdb::DBKVS;
using nofdb::DBReplication;
using nofdb::DBMaintainRequest;
using nofdb::DBMaintainReply;


class NoFDBClient;
#ifdef DEBUG
class DegradeTest;
#endif

/**
 * NoFDB rpc Monitor 类，监控 Server 存活;
 * 只与 KVS 心跳接口通信
 */
class NoFDBMonitorBrpc
{
#ifdef DEBUG
friend class DegradeTest;
#endif

public:
  NoFDBMonitorBrpc(const std::vector<std::string> &heartbeat_address_list);
  ~NoFDBMonitorBrpc();

  void AddNoFDBClient(NoFDBClient *nofdb_client);

  void SetStopMonitorFlag(bool flag);

  /**
   * @brief Fetch resources table from remote nodes to monitor local
   * @param node_idx index of the 'stubs_'
   */
  bool FetchConfigureTableFromService(const size_t &node_idx);

  /**
   * @brief Push local resources table to client. Push all KVSInfos
   * @param client_idx '-1' for all clients
   */
  bool PushConfigureTableToClient(int client_idx);

  /**
   * @brief Push local resources table to service nodes
   */
  bool PushConfigureTableToService(const size_t &to_recover_node_idx, const NodeInfo &down_node_info);

  /**
   * @brief Check one certain node is alive or not. Invoked by CheckAlive() in for loop
   * @param node_idx index of the 'stubs_'
   */
  bool CheckNodeAlive(const size_t &node_idx);

  /**
   * @brief Poll all node, to check if any check-alive request receives 'false' reply 
   * @param down_node_idx pass-out param
   * @return 'true' for alive, and 'false' for down
  */
  bool CheckAlive(std::atomic<size_t> &down_node_idx);

  /**
   * @brief Main workflow of NoFDB Monitor. Is it necessary to create a worker thread?
   */
  void RunMonitor();

  /**
   * @brief If one certain KVS is down, this function does below jobs:
   *        - Client threads (which send reqs to the broken KVS) get into block state;
   *        - Invoke one running node to start up a new KVS, 
   *            and monitor waits until new KVS is setup and return new source map;
   *        - Replace client's connections transparently, client does not sense it;
   *        - Wake up client's blocked threads, then go on sending reqs.
   * @param down_node_idx index of the 'stubs_'
   */
  bool DegradeService(const size_t &down_node_idx);

  /** @brief Print global configure table */
  void DisplayGlobalConfigureTable();

  /** @brief Special commands for load/run pause and stop */
  bool Special(const std::string &command, int target_node_idx);

private:
  // stub_ index can be regarded as node index
  // one stub is corresponding to one node

  std::vector<size_t> down_node_indices_;

  // client instance list
  std::vector<NoFDBClient*> nofdb_clients_;

  // global Configure Table
  std::vector<NodeInfo> global_configure_table_;

  std::thread monitor_thread_;

  std::atomic<bool> stop_monitor_flag_{false};

  /**
   * @brief replace down node's heartbeat stub
   * @param down_idx down node's index
   * @param recover_idx starts up new KVS node's index
   */
  bool ReplaceHeartbeatConnection(const size_t &down_idx, const size_t &recover_idx);

  /**
   * @brief notify all clients to stop sending, and get into degrade state
   */
  bool NotifyClientsToDegrade();

  /**
   * @brief select a node to do degrade workflow
   * @param down_node_idx the index of down node
   */
  size_t SelectDoDegradeServiceNode(const size_t &down_node_idx);

  void init_brpc_options();
  void init_connections_and_stubs();

  brpc::ChannelOptions options_;
  std::vector<std::unique_ptr<brpc::Channel>> channels_;
  std::vector<std::unique_ptr<nofdb::DBMaintainService_Stub>> stubs_;
  std::vector<std::string> heartbeat_address_list_;
};

#endif