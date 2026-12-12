#ifndef NOFDB_CONNECTION_H
#define NOFDB_CONNECTION_H

#include <iostream>
#include <thread>
#include <vector>
#include <chrono>
#include <atomic>
#include <cstdint>
#include <algorithm>
#include <iomanip>
#include <numeric>
#include <functional>
#include <mutex>
#include <condition_variable>

#include <brpc/channel.h>
#include "db.pb.h"

#include "db/nofdb/nofdb_config_default.h"

using nofdb::DBReply;
using nofdb::DBRequest;

struct NoFDBRpcTiming {
  uint64_t trace_id = 0;
  uint64_t correlation_id = 0;
  uint64_t client_send_ns = 0;
  uint64_t server_receive_ns = 0;
  uint64_t server_reply_ns = 0;
  uint64_t client_done_ns = 0;
};

/**
 * NoFDBConnection 类
 * 对外暴露为 Connection，内部为 Stub
 */
class NoFDBConnection
{
#ifdef DEBUG
friend class DegradeTest;
#endif

public:
  NoFDBConnection();
  NoFDBConnection(const std::vector<std::string> &server_address_list);
    
  /**
   * @brief Set degrade state interface for client to invoke
   */
  void SetDegradeState(bool degrade_state);

  /**
   * @brief Select one connection (node) by Hash means, to do CRUD OPs;
   * @param key is recognized as the Hash Key
   * @return stubs_ vector index. Range: 0 ~ N-1
   */
  size_t SelectConnection(const std::string &key);

  /**
   * @brief Replace all stubs in 'stubs_'
   * @param server_address_list all server address list to replace old 'stubs_'
   */
  bool ReplaceAllConnections(const std::vector<std::string> &server_address_list);

  /**
   * @brief 替换某个节点的所有 KVS 的所有 stubs
   * @param broken_idx the target node
   * @param server_address_list
   */
  bool ReplaceOneNodeConnections(const size_t &broken_idx, 
                                 const std::vector<std::string> &server_address_list);

  /**
   * @brief Restore connection. Use it when a broken node has recovered from failure
   * @param to_restore_index implies the node index that needs to be restore
   */
  // bool RestoreConnection(const size_t &to_restore_index);

  /**
   * @brief Wrap the stub->SendRequest()
   * @return what's the return value?
   */
  bool SendRequest(const int &index, 
                   const DBRequest& request, 
                   DBReply* response,
                   NoFDBRpcTiming* timing = nullptr);

#ifdef RPC_REPLICA
  uint64_t GetTotalSendLatencies();
  uint64_t GetTotalReceiveLatencies();
  size_t GetTotalRequests();
#endif

private:
  // stub_ index can be regarded as node index


  // for multi-threads recovery
  std::mutex degrade_mtx_; // add mutex
  std::condition_variable degrade_cv_; // add condition variable
  std::atomic<bool> degrade_state_{false};
  std::atomic<bool> degrade_ready_{false};

#ifdef RPC_REPLICA
  std::atomic<size_t> total_requests_{0};
  // unit: ns
  std::atomic<uint64_t> total_send_latencies_{0};
  std::atomic<uint64_t> total_receive_latencies_{0};
#endif

  /**
   * @brief Change one stub of the 'stubs_' list to the alternate server stub. Private
   * @param target_idx implies the stub index that needs to be changed. Range: 0 ~ N-1
   * @param new_server_address is the address that the target stub needs to be created with
   */
  bool ReplaceStub(const size_t &target_idx, const std::string &new_server_address);

  void init_brpc_options();
  void init_connections_and_stubs(const std::vector<std::string> &server_address_list);

  brpc::ChannelOptions options_;
  std::vector<std::unique_ptr<brpc::Channel>> channels_;
  std::vector<std::unique_ptr<nofdb::DBService_Stub>> stubs_;
  std::vector<std::string> server_address_list_;
};

#endif
