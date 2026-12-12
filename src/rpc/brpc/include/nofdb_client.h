#ifndef NOFDB_CLIENT_H
#define NOFDB_CLIENT_H

#include <iostream>
#include <thread>
#include <vector>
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

#include "nofdb_monitor_brpc.h"
#include "nofdb_connection.h"
#include "rpc_utils.h"
#include "db/nofdb/nofdb_config_default.h"

using nofdb::DBRequest;
using nofdb::DBReply;
using nofdb::DBNode;
using nofdb::DBKVS;
using nofdb::DBReplication;
using nofdb::DBMaintainRequest;
using nofdb::DBMaintainReply;

class NoFDBMonitor;
#ifdef DEBUG
class DegradeTest;
#endif

/**
 * NoFDBClient 类为 ycsbc 提供增删改查接口
 */
class NoFDBClient
{
#ifdef DEBUG
friend class DegradeTest;
#endif

public:
  NoFDBClient(const std::vector<std::string> &heartbeat_address_list);
  ~NoFDBClient();
  
  int Get(const std::string &key, std::string &value);
  int Put(const std::string &key, const std::string &value);
  int Delete(const std::string &key);

  // Function of sending special commands to server. target_node_idx default is -1, send all nodes
  int Special(const std::string &command, int target_node_idx = -1);

  // Get into degrade mode
  bool SetDegradeState(bool state);

  // Update Configure Table interface
  bool UpdateConfigureTable(std::vector<ClientConfigureTableEntry> &);

  void DisplayClientConfigureTable();

#ifdef RPC_REPLICA
  size_t GetTotalRequests();
  std::pair<uint64_t, uint64_t> GetTotalLatenciesPair();
#endif

private:
  // connections store N stubs, corresponding to N nodes
  // Ptr or Object?
  NoFDBConnection connections_;

  // client configure table
  std::vector<ClientConfigureTableEntry> client_configure_table_;

  // monitor pointer
  NoFDBMonitorBrpc *nofdb_monitor_;

  // only use for rpc replica
  size_t server_thread_num_ = 1;
};

#endif
