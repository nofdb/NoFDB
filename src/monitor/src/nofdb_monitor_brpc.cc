#include "nofdb_monitor_brpc.h"
#include "nofdb_client.h"
#include <fstream>

#define HEARTBEAT_PORT 50050

/** Global variables */


/** NoFDBMonitorBrpc Definations */

NoFDBMonitorBrpc::NoFDBMonitorBrpc(const std::vector<std::string> &kvs_heartbeat_address_list)
  : heartbeat_address_list_(kvs_heartbeat_address_list)
{
  // init stubs_
  init_brpc_options();
  init_connections_and_stubs();
  
  // fetch Configure Table from each node's heartbeat port
  bool fetch_from_service_res = true;
  this->global_configure_table_.clear();
  for (size_t i = 0; i < this->stubs_.size(); i++) {
    fetch_from_service_res = this->FetchConfigureTableFromService(i);
  }
  if (!fetch_from_service_res) {
    NOFDB_ERROR("Error occurred when fetching configure table from service node at beginning!\n");
    exit(EXIT_FAILURE);
  }

  this->DisplayGlobalConfigureTable();

  // start up thread
  #ifdef CHECK_ALIVE
  this->monitor_thread_ = std::thread(&NoFDBMonitorBrpc::RunMonitor, this);
  #endif
}

NoFDBMonitorBrpc::~NoFDBMonitorBrpc()
{
  this->nofdb_clients_.clear();
  #ifdef CHECK_ALIVE
  if (this->monitor_thread_.joinable())
      this->monitor_thread_.join();
  #endif
}

void NoFDBMonitorBrpc::init_brpc_options()
{
  options_.use_rdma = ROCKSDB_NAMESPACE::NoFDBConfig::public_use_rdma;
  options_.protocol = "baidu_std";
  options_.connection_type = "single";
  // 5s timeout for heartbeat
  options_.timeout_ms = 5000;
  options_.max_retry = 0;
}

void NoFDBMonitorBrpc::init_connections_and_stubs() 
{
  for (size_t i=0; i < heartbeat_address_list_.size(); i++) {
    this->channels_.emplace_back(std::make_unique<brpc::Channel>()); // 直接构造 Channel
    if (this->channels_[i]->Init(heartbeat_address_list_[i].c_str(), &this->options_) != 0) {
      std::cerr << "Fail to initialize channel, server:" << heartbeat_address_list_[i] << std::endl;
      exit(-1);
    }
    this->stubs_.emplace_back(std::make_unique<nofdb::DBMaintainService_Stub>(this->channels_[i].get())); // 直接构造 stub
  }
}

void NoFDBMonitorBrpc::AddNoFDBClient(NoFDBClient *nofdb_client)
{
  if (nofdb_client != nullptr){
    this->nofdb_clients_.push_back(nofdb_client);
  }
  
  // 为新增 Client 更新配置表
  bool push_to_client_res = this->PushConfigureTableToClient(this->nofdb_clients_.size() - 1);
  if (!push_to_client_res)
  {
    NOFDB_ERROR("Error occurred when pushing configure table to client!\n");
    exit(EXIT_FAILURE);
  }
}

void NoFDBMonitorBrpc::SetStopMonitorFlag(bool flag)
{
  this->stop_monitor_flag_.store(flag, std::memory_order_release);
}

bool NoFDBMonitorBrpc::FetchConfigureTableFromService(const size_t &node_idx)
{
  brpc::Controller cntl;
  DBMaintainRequest maintain_request;
  DBMaintainReply maintain_reply;

  maintain_request.set_type(nofdb::PULL);
  this->stubs_[node_idx]->SendMaintainMsg(&cntl, &maintain_request, &maintain_reply, NULL);
  if (cntl.Failed()) {
    std::cerr << "brpc fetch from service failed: " << cntl.ErrorText() << std::endl;
  }
  if (!maintain_reply.ok())
  {
    NOFDB_ERROR("Error occurred when fetching configure table from service node-%zu!\n", node_idx);
    exit(EXIT_FAILURE);
  }

  std::string dbnode_data = maintain_reply.data();
  NodeInfo fetched_node_info = ParseNodeInfoFromString(dbnode_data);

  this->global_configure_table_.push_back(fetched_node_info);

  return true;
}

bool NoFDBMonitorBrpc::PushConfigureTableToClient(int client_idx)
{
  // 这里将 global_configure_table_ 中的
  // 所有 NodeInfo 解包封装为 ClientConfigureTableEntry 列表传给客户端
  std::vector<ClientConfigureTableEntry> client_configure_table_entries;
  for (size_t i = 0; i < this->global_configure_table_.size(); i++)
  {
    for (size_t j = 0; j < this->global_configure_table_[i].kvses.size(); j++)
    {
      uint32_t node_id = this->global_configure_table_[i].node_id;
      std::string node_ip = this->global_configure_table_[i].node_ip;
      uint32_t kvs_id = this->global_configure_table_[i].kvses[j].kvs_id;
      std::string using_ports = this->global_configure_table_[i].kvses[j].using_ports;

      client_configure_table_entries.emplace_back(kvs_id, node_id, node_ip, using_ports);
    }
  }

  if (client_idx < 0) {
    for (size_t i = 0; i < this->nofdb_clients_.size(); i++) {
      this->nofdb_clients_[i]->UpdateConfigureTable(client_configure_table_entries);
    }
  } else {
    this->nofdb_clients_[client_idx]->UpdateConfigureTable(client_configure_table_entries);
  }

  return true;
}

bool NoFDBMonitorBrpc::PushConfigureTableToService(const size_t &to_recover_node_idx, const NodeInfo &down_node_info)
{
  brpc::Controller cntl;
  DBMaintainRequest maintain_request;
  DBMaintainReply maintain_reply;

  // set request
  maintain_request.set_type(nofdb::PUSH);
  std::string dbnode_data = SerializeNodeInfoToString(down_node_info);
  maintain_request.set_data(dbnode_data);

  this->stubs_[to_recover_node_idx]->SendMaintainMsg(&cntl, &maintain_request, &maintain_reply, NULL);
  if (cntl.Failed()) {
    std::cerr << "brpc push to service failed: " << cntl.ErrorText() << std::endl;
  }

  if (!maintain_reply.ok())
  {
    #ifdef DEBUG
    NOFDB_ERROR("Received not ok when pushing configure table to recover node\n");
    #endif
    return maintain_reply.ok();
  }

  // 替换宕机节点 heartbeat stub
  return this->ReplaceHeartbeatConnection(down_node_info.node_id, to_recover_node_idx);
}

bool NoFDBMonitorBrpc::CheckNodeAlive(const size_t &node_idx)
{
  brpc::Controller cntl;
  DBMaintainRequest maintain_request;
  DBMaintainReply maintain_reply;

  maintain_request.set_type(nofdb::CHECK);
  this->stubs_[node_idx]->SendMaintainMsg(&cntl, &maintain_request, &maintain_reply, NULL);
  if (cntl.Failed()) {
    std::cerr << "brpc check alive failed: " << cntl.ErrorText() << std::endl;
  }

  return maintain_reply.ok();
}

bool NoFDBMonitorBrpc::CheckAlive(std::atomic<size_t> &down_node_idx)
{
  // 这里保证只有一个节点宕机
  down_node_idx = this->stubs_.size();
  while (!this->stop_monitor_flag_.load(std::memory_order_acquire))
  {
    // starts to poll
    for (size_t i = 0; i < this->stubs_.size(); i++)
    {   
      if (!CheckNodeAlive(i))
      {
        down_node_idx = i;
        return false;
      }
    }
  }
  return true;
}

void NoFDBMonitorBrpc::RunMonitor()
{
  std::atomic<size_t> down_node_idx;
  std::cout << "NoFDB Monitor is running" << std::endl;
  while (!this->stop_monitor_flag_.load(std::memory_order_acquire))
  {
    // 每隔一段时间，检查心跳
    // 这里保证只可能有一个节点宕机
    while (this->CheckAlive(down_node_idx))
    {
      // 避免陷入死循环
      if (this->stop_monitor_flag_.load(std::memory_order_acquire))
          return;

      #ifdef DEBUG
      NOFDB_INFO("All server nodes are alive\n");
      std::this_thread::sleep_for(std::chrono::seconds(5));
      #else
      std::this_thread::sleep_for(std::chrono::milliseconds(ROCKSDB_NAMESPACE::NoFDBConfig::heartbeat_check_interval));
      #endif
    }
    if (this->stubs_.size() < 2)
    {
      NOFDB_ERROR("Cannot do degrade service, cause no available server node!\n");
      exit(EXIT_FAILURE);
    }
    assert(down_node_idx < this->stubs_.size());
    // 存在宕机节点，执行降级服务流程
    this->down_node_indices_.push_back(down_node_idx);
    auto degrade_start_time = std::chrono::steady_clock::now();
    if (!DegradeService(down_node_idx))
    {
      NOFDB_ERROR("Error occurred when degrading service!\n");
      exit(EXIT_FAILURE);
    }
    std::cout << "Successfully running in Degrade Service mode!" << std::endl;
    auto degrade_end_time = std::chrono::steady_clock::now();
    auto eplased_time_ms = std::chrono::duration_cast<std::chrono::milliseconds>(degrade_end_time - degrade_start_time).count();
    NOFDB_INFO("Degrade time elapsed (ms): %lu", eplased_time_ms);
    std::cout << std::endl;
  }
}

bool NoFDBMonitorBrpc::DegradeService(const size_t &down_node_idx)
{
  std::cout << std::endl << "Starting Degrade Service......" << std::endl << std::endl;
  // 通知 Client 进入降级模式
  this->NotifyClientsToDegrade();

  // 获取该节点信息
  NodeInfo down_node_info = this->global_configure_table_[down_node_idx];
  size_t to_recover_node_idx = this->SelectDoDegradeServiceNode(down_node_idx);
#ifdef DEBUG
  NOFDB_INFO("down_node_idx: %lu\n", down_node_idx);
  NOFDB_INFO("to_recover_node_idx: %lu\n", to_recover_node_idx);
#endif
  // 把该 down_node_info 推送至选择的节点
  // 返回成功后，更换 stub， Monitor 重新拉取所有节点的配置表，更新全局配置表
  if (!this->PushConfigureTableToService(to_recover_node_idx, down_node_info))
  {
    NOFDB_ERROR("Error occurred when pushing configure table to service node!\n");
    exit(EXIT_FAILURE);
  }
  bool fetch_from_service_res = true;
  this->global_configure_table_.clear();
  for (size_t i = 0; i < this->stubs_.size(); i++)
  {
    if (i == down_node_idx)
        continue;
    fetch_from_service_res = this->FetchConfigureTableFromService(i);
  }
  if (!fetch_from_service_res)
  {
    NOFDB_ERROR("Error occurred when fetching configure table from service node!\n");
    exit(EXIT_FAILURE);
  }
  this->DisplayGlobalConfigureTable();
  // 为 Client 更新配置表
  bool push_to_client_res = this->PushConfigureTableToClient(-1);
  if (!push_to_client_res)
  {
    NOFDB_ERROR("Error occurred when pushing configure table to client!\n");
    exit(EXIT_FAILURE);
  }
  
  return (fetch_from_service_res && push_to_client_res);
}

void NoFDBMonitorBrpc::DisplayGlobalConfigureTable()
{
  std::cout << "===== Global Configure Table =====" << std::endl;
  for (size_t i = 0; i < this->global_configure_table_.size(); i++)
  {
    NodeInfo ni = this->global_configure_table_[i];
    if (i)
      std::cout << "--------------------" << std::endl;
    std::cout << "    node_id: " << ni.node_id << std::endl;
    std::cout << "    node_ip: " << ni.node_ip << std::endl;
    std::cout << "    maintainer_port: " << ni.maintainer_port << std::endl;
    std::cout << "    remaining_cpu_cores: " << ni.remaining_cpu_cores << std::endl;
    std::cout << "    remaining_ports: " << ni.remaining_ports << std::endl;
    for (size_t j = 0; j < ni.kvses.size(); j++)
    {
      KVSInfo ki = ni.kvses[j];
      std::cout << "    kvses: " << std::endl;
      std::cout << "        kvs_id: " << ki.kvs_id << std::endl;
      std::cout << "        belong_to_node_id: " << ki.belong_to_node_id << std::endl;
      std::cout << "        required_cpu_core_num: " << ki.required_cpu_core_num << std::endl;
      std::cout << "        using_cpu_cores: " << ki.using_cpu_cores << std::endl;
      std::cout << "        using_ports: " << ki.using_ports << std::endl;
      for (size_t k = 0; k < ki.replications.size(); k++)
      {
        ReplicationInfo ri = ki.replications[k];
        std::cout << "        replications: " << std::endl;
        std::cout << "            node_id: " << ri.node_id << std::endl;
        std::cout << "            node_ip: " << ri.node_ip << std::endl;
      }
    }
  }
  std::cout << "==================================" << std::endl;
  std::cout << std::endl;
}

bool NoFDBMonitorBrpc::Special(const std::string &command, int target_node_idx)
{
  DBMaintainRequest maintain_request;
  DBMaintainReply maintain_reply;

  // set request
  if ("PAUSE" == command)
    maintain_request.set_type(nofdb::PAUSE);
  else if ("STOP" == command)
  {
    maintain_request.set_type(nofdb::STOP);
    // stop monitoring servers, but monitor is still alive
    this->stop_monitor_flag_.store(true, std::memory_order_release);
  }
  else
  {
    NOFDB_ERROR("Unsupported special command\n");
    exit(EXIT_FAILURE);
  }

  if (target_node_idx == -1)
  {
    for (size_t i = 0; i < this->stubs_.size(); i++)
    {
      // 如果是宕机节点，则对应的 stub（已经被替换为 recover 节点的 stub）不用再发
      if (std::find(this->down_node_indices_.begin(), this->down_node_indices_.end(), i) 
          != this->down_node_indices_.end())
          continue;

      brpc::Controller cntl;
      this->stubs_[i]->SendMaintainMsg(&cntl, &maintain_request, &maintain_reply, NULL);
      if (cntl.Failed()) {
        std::cerr << "brpc send special command failed: " << cntl.ErrorText() << std::endl;
      } 
    }
  }
  else
  {
    brpc::Controller cntl;
    this->stubs_[target_node_idx]->SendMaintainMsg(&cntl, &maintain_request, &maintain_reply, NULL);
    if (cntl.Failed()) {
      std::cerr << "brpc send special command failed: " << cntl.ErrorText() << std::endl;
    } 
  }

  return true;
}


bool NoFDBMonitorBrpc::ReplaceHeartbeatConnection(const size_t &down_idx, const size_t &recover_idx)
{
  if (down_idx >= channels_.size()) {
    std::cerr << "Failed to ReplaceHeartbeatConnection: down_idx : " << down_idx << ", channel size:" << channels_.size() << std::endl;
    exit(-1);
  }
  this->channels_[down_idx] = std::make_unique<brpc::Channel>();
  if (channels_[down_idx]->Init(heartbeat_address_list_[recover_idx].c_str(), &options_) != 0) {
    std::cerr << "Fail to initialize channel, server:" << heartbeat_address_list_[recover_idx] << std::endl;
    exit(-1);
  }

  this->stubs_[down_idx] = std::make_unique<nofdb::DBMaintainService_Stub>(this->channels_[down_idx].get());
  return true;
}

bool NoFDBMonitorBrpc::NotifyClientsToDegrade()
{
  for (size_t i = 0; i < this->nofdb_clients_.size(); i++)
  {
    this->nofdb_clients_[i]->SetDegradeState(true);
  }
  return true;
}

// TODO: choose which node?
size_t NoFDBMonitorBrpc::SelectDoDegradeServiceNode(const size_t &down_node_idx)
{
  return ((down_node_idx + 1) % this->stubs_.size());
}