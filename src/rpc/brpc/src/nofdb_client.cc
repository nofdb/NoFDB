#include "nofdb_client.h"
#include "nofdb_monitor_brpc.h"

using nofdb::DBReply;
using nofdb::DBRequest;
using nofdb::DBService;

/** 
 * NoFDBClient 成员函数实现 
 */

NoFDBClient::NoFDBClient(const std::vector<std::string> &heartbeat_address_list)
{
  #ifdef DEBUG
  std::cout << "NoFDB Client running in DEBUG mode......" << std::endl;
  #endif
  
  this->nofdb_monitor_ = new NoFDBMonitorBrpc(heartbeat_address_list); // startup a monitor
  this->nofdb_monitor_->AddNoFDBClient(this);  // add client itself, and get client configure table
}

NoFDBClient::~NoFDBClient()
{
  // wait for monitor ending
  this->nofdb_monitor_->SetStopMonitorFlag(true);
  this->nofdb_monitor_->~NoFDBMonitorBrpc();
  this->nofdb_monitor_ = nullptr;
}

int NoFDBClient::Get(const std::string &key, std::string &value)
{
  DBRequest request;
  DBReply reply;

  request.set_key(key);
  request.set_type(nofdb::GET);

  // select one connection, and send request
  size_t conn_idx = this->connections_.SelectConnection(key);
  this->connections_.SendRequest(conn_idx, request, &reply);
  value = reply.value();

  #ifdef DEBUG
  std::cout << "===== CLIENT Get =====" << std::endl
              << "request: " << std::endl
              << "    key     = " << request.key() << std::endl
              << "    type    = " << request.type() << std::endl
              << "reply: " << std::endl
              << "    value   = " << reply.value() << std::endl;
  #endif

  return reply.ok() ? 0 : 1;
}

int NoFDBClient::Put(const std::string &key, const std::string &value)
{
  DBRequest request;
  DBReply reply;

  request.set_key(key);
  request.set_value(value);
  request.set_type(nofdb::PUT);

  // select one connection, and send request
  size_t conn_idx = this->connections_.SelectConnection(key);
  // only for rpc replica
  request.set_send_to_node_id((conn_idx / this->server_thread_num_));
  this->connections_.SendRequest(conn_idx, request, &reply);

  #ifdef DEBUG
  std::cout << "===== CLIENT Put =====" << std::endl
              << "request: " << std::endl
              << "    key     = " << request.key() << std::endl
              << "    value   = " << request.value() << std::endl
              << "    type    = " << request.type() << std::endl
              << "reply: " << std::endl
              << "    ok      = " << reply.ok() << std::endl;
  #endif

  return reply.ok() ? 0 : 1;
}

int NoFDBClient::Delete(const std::string &key)
{
  DBRequest request;
  DBReply reply;

  request.set_key(key);
  request.set_type(nofdb::DELETE);

  // select one connection, and send request
  size_t conn_idx = this->connections_.SelectConnection(key);
  request.set_send_to_node_id((conn_idx / this->server_thread_num_));
  this->connections_.SendRequest(conn_idx, request, &reply);

  #ifdef DEBUG
  std::cout << "===== CLIENT Delete =====" << std::endl
              << "request: " << std::endl
              << "    key     = " << request.key() << std::endl
              << "    type    = " << request.type() << std::endl
              << "reply: " << std::endl
              << "    ok      = " << reply.ok() << std::endl;
  #endif

  return reply.ok() ? 0 : 1;
}

// Function of sending special commands to server
int NoFDBClient::Special(const std::string &command, int target_index)
{
  if ("STOP" == command) {
    this->nofdb_monitor_->SetStopMonitorFlag(true);
  }
  // 调用 Monitor 接口，给 Server 节点的 Maintainer 发送特殊指令
  return (this->nofdb_monitor_->Special(command, target_index) ? 0 : 1);
}

bool NoFDBClient::SetDegradeState(bool state)
{
  this->connections_.SetDegradeState(true);
  return true;
}

bool NoFDBClient::UpdateConfigureTable(std::vector<ClientConfigureTableEntry> &client_configure_table_entries)
{
  this->client_configure_table_.clear();
  this->client_configure_table_ = client_configure_table_entries;
  #ifdef DEBUG
  this->DisplayClientConfigureTable();
  #endif
  // 拼接 node_ip 和 port
  std::vector<std::string> server_address_list;
  for (size_t i = 0; i < this->client_configure_table_.size(); i++)
  {
    size_t ports_num;
    auto ports = split_ports_string(this->client_configure_table_[i].using_ports, ports_num);
    this->server_thread_num_ = ports_num;
    while (!ports.empty())
    {
      uint16_t port = ports.front();
      ports.pop();
      server_address_list.push_back((this->client_configure_table_[i].node_ip + ":" + std::to_string(port)));
    }
  }

  return this->connections_.ReplaceAllConnections(server_address_list);
}

void NoFDBClient::DisplayClientConfigureTable()
{
  std::cout << "===== Client Configure Table =====" << std::endl;
  for (size_t i = 0; i < this->client_configure_table_.size(); i++)
  {
    ClientConfigureTableEntry ccte = this->client_configure_table_[i];
    std::cout << "    kvs_id: " << ccte.kvs_id << std::endl;
    std::cout << "    node_id: " << ccte.node_id << std::endl;
    std::cout << "    node_ip: " << ccte.node_ip << std::endl;
    std::cout << "    using_ports: " << ccte.using_ports << std::endl;
    std::cout << "====" << std::endl;
  }
  std::cout << "==================================" << std::endl << std::endl;
}

#ifdef RPC_REPLICA
size_t NoFDBClient::GetTotalRequests()
{
  return connections_.GetTotalRequests();
}
std::pair<uint64_t, uint64_t> NoFDBClient::GetTotalLatenciesPair()
{
  return (std::make_pair<uint64_t, uint64_t>(connections_.GetTotalSendLatencies(), connections_.GetTotalReceiveLatencies()));
}
#endif
