#include "nofdb_connection.h"

#include <cstdlib>
#include <cstdint>
#include <ctime>
#include <limits>
#include <time.h>

#include "nofdb_owner_routing.h"

using nofdb::DBReply;
using nofdb::DBRequest;
using nofdb::DBService;

namespace {

int ParsePositiveEnvInt(const char* name, int fallback)
{
  const char* raw = std::getenv(name);
  if (raw == nullptr || raw[0] == '\0') {
    return fallback;
  }
  char* end = nullptr;
  const long value = std::strtol(raw, &end, 10);
  if (end == raw || *end != '\0' || value <= 0 ||
      value > std::numeric_limits<int>::max()) {
    return fallback;
  }
  return static_cast<int>(value);
}

uint64_t SystemNowNs()
{
  struct timespec ts;
  if (clock_gettime(CLOCK_REALTIME, &ts) == 0) {
    return static_cast<uint64_t>(ts.tv_sec) * 1000000000ULL +
           static_cast<uint64_t>(ts.tv_nsec);
  }
  return 0;
}

}  // namespace

/**
 * NoFDBConnection 成员函数实现
 */

NoFDBConnection::NoFDBConnection()
{
  // init options
  init_brpc_options();
}

NoFDBConnection::NoFDBConnection(const std::vector<std::string> &server_address_list)
  : server_address_list_(server_address_list)
{
  // init options
  init_brpc_options();
  // init channel & stubs
  init_connections_and_stubs(server_address_list);
}

void NoFDBConnection::init_brpc_options()
{
  options_.use_rdma = ROCKSDB_NAMESPACE::NoFDBConfig::public_use_rdma;
  options_.protocol = "baidu_std";
  options_.connection_type = "single";
  // Full NoFDB RPC tests set this explicitly to fail fast when the owner
  // poller does not return a completion. Legacy callers keep the old default.
  options_.timeout_ms = ParsePositiveEnvInt("NOFDB_BRPC_TIMEOUT_MS", 120000);
  options_.max_retry = 0;
}

void NoFDBConnection::init_connections_and_stubs(const std::vector<std::string> &server_address_list) 
{
  this->server_address_list_ = server_address_list;

  for (size_t i=0; i < server_address_list.size(); i++) {
    this->channels_.emplace_back(std::make_unique<brpc::Channel>()); // 直接构造 Channel
    if (this->channels_[i]->Init(server_address_list[i].c_str(), &this->options_) != 0) {
      std::cerr << "Fail to initialize channel, server:" << server_address_list[i] << std::endl;
      exit(-1);
    }
    this->stubs_.emplace_back(std::make_unique<nofdb::DBService_Stub>(this->channels_[i].get())); // 直接构造 stub
  }
}

void NoFDBConnection::SetDegradeState(bool degrade_state)
{
  this->degrade_state_.store(degrade_state, std::memory_order_release);
}

size_t NoFDBConnection::SelectConnection(const std::string &key)
{
  if (this->stubs_.empty()) {
    return 0;
  }
  size_t conn_idx =
      static_cast<size_t>(
          nofdb_rpc::StableNoFDBOwnerHash(key) % this->stubs_.size());

  #ifdef DEBUG
  std::cout << "Node index after hashing: " << conn_idx << std::endl;
  #endif

  return conn_idx;
}

bool NoFDBConnection::ReplaceStub(const size_t &target_idx, const std::string &new_server_address)
{
  if (target_idx >= channels_.size()) {
    std::cerr << "Failed to ReplaceStub: target_idx: " << target_idx << ", channel size:" << channels_.size() << std::endl;
    exit(-1);
  }
  this->channels_[target_idx] = std::make_unique<brpc::Channel>();
  if (channels_[target_idx]->Init(new_server_address.c_str(), &options_) != 0) {
    std::cerr << "Fail to initialize channel, server: " << new_server_address << std::endl;
    exit(-1);
  }
  this->stubs_[target_idx] = std::make_unique<nofdb::DBService_Stub>(this->channels_[target_idx].get());
  this->server_address_list_[target_idx] = new_server_address;
  return true;
}

bool NoFDBConnection::ReplaceAllConnections(const std::vector<std::string> &server_address_list)
{ 
  if (this->stubs_.size() == 0) { //刚初始化，还没有任何 stubs
    init_connections_and_stubs(server_address_list);
    return true;
  }

  assert(this->server_address_list_.size() == server_address_list.size());
  assert(this->stubs_.size() == server_address_list.size());

  std::unique_lock<std::mutex> try_lock(this->degrade_mtx_, std::try_to_lock);
  // owns the lock
  if (try_lock.owns_lock())
  {
     // clear
    this->channels_.clear();
    this->channels_.shrink_to_fit();
    this->stubs_.clear();
    this->stubs_.shrink_to_fit();
    this->server_address_list_.clear();
    this->server_address_list_.shrink_to_fit();

    init_connections_and_stubs(server_address_list);

    // 确保长度一致
    assert(this->server_address_list_.size() == server_address_list.size());
    assert(this->stubs_.size() == server_address_list.size());
    
    this->degrade_ready_.store(true, std::memory_order_release);
    try_lock.unlock();
    this->degrade_cv_.notify_all();
  } else { // fails to get lock
    // wait
    std::unique_lock<std::mutex> wait_lock(this->degrade_mtx_);
    this->degrade_cv_.wait(wait_lock, [this]
                                      {
                                        return this->degrade_ready_.load(std::memory_order_acquire);
                                      });
  }

  this->degrade_state_.store(false, std::memory_order_release);

  return true;
}

bool NoFDBConnection::ReplaceOneNodeConnections(const size_t &broken_idx, 
    const std::vector<std::string> &server_address_list)
{
  // 这里每个Node占用的端口数应该是一样的，
  // 所以可以直接计算索引
  bool replace_res = true;
  size_t node_stub_start_idx = broken_idx * server_address_list.size();

  std::unique_lock<std::mutex> try_lock(this->degrade_mtx_, std::try_to_lock);
  
  if (try_lock.owns_lock()) { // owns the lock
    for (size_t i = 0; i < server_address_list_.size(); i++) {
      replace_res = this->ReplaceStub((node_stub_start_idx + i), server_address_list[i]);
      if (!replace_res) break;
      this->server_address_list_[node_stub_start_idx + i] = server_address_list[i];
    }

    this->degrade_ready_.store(true, std::memory_order_release);
    try_lock.unlock();
    this->degrade_cv_.notify_all();
  } else { // fails to get lock
      std::unique_lock<std::mutex> wait_lock(this->degrade_mtx_);
      this->degrade_cv_.wait(wait_lock, [this]
          {
            return this->degrade_ready_.load(std::memory_order_acquire);
          });
  }

  this->degrade_state_.store(false, std::memory_order_release);

  return replace_res;
}

bool NoFDBConnection::SendRequest(const int &idx,
                                  const DBRequest& request, 
                                  DBReply* response,
                                  NoFDBRpcTiming* timing)
{  
  while (this->degrade_state_.load(std::memory_order_acquire)) { // 在发送前，确保不处于降级模式
    std::this_thread::sleep_for(std::chrono::milliseconds(100)); // block 100ms
  }

  this->degrade_state_.store(false);
  this->degrade_ready_.store(false);

  if (idx == -1) { // 所有节点都发送该请求，为特殊请求
    for (size_t i = 0; i < this->stubs_.size(); i++) {
      brpc::Controller cntl;
      this->stubs_[i]->SendRequest(&cntl, &request, response, NULL);
      if (cntl.Failed()) {
        std::cerr << "brpc first try failed: " << cntl.ErrorText() << std::endl;
        return false;
      } 
    }
    return true;
  } else { // 指定节点发送请求
    brpc::Controller cntl;
    if (timing != nullptr && timing->client_send_ns == 0) {
      timing->client_send_ns = SystemNowNs();
    }
#ifdef RPC_REPLICA
    uint64_t send_tp_ns = SystemNowNs();
#endif
    this->stubs_[idx]->SendRequest(&cntl, &request, response, NULL);
    if (timing != nullptr) {
      timing->client_done_ns = SystemNowNs();
      timing->server_receive_ns = response->rpc_receive_time();
      timing->server_reply_ns = response->rpc_reply_time();
    }
    if (cntl.Failed()) {
      std::cerr << "brpc first try failed: " << cntl.ErrorText() << std::endl;
      return false;
    }
    else
    {
#ifdef RPC_REPLICA
      uint64_t receive_tp_ns = SystemNowNs();

      // 处理时间差
      uint64_t arrive_tp_ns = response->rpc_receive_time();
      uint64_t complete_tp_ns = response->rpc_reply_time();

      this->total_requests_ += 1;
      this->total_send_latencies_.fetch_add(arrive_tp_ns - send_tp_ns);
      this->total_receive_latencies_.fetch_add(receive_tp_ns - complete_tp_ns);
#endif
    }
    #ifdef DEBUG
    std::cout << "response ok: " << response->ok() << std::endl;
    #endif
    #ifdef CHECK_ALIVE
    if (!response->ok()) { // TODO: 如果发送失败，尝试手动触发 Monitor 去执行降级服务
      std::this_thread::sleep_for(std::chrono::milliseconds(100));
      while (this->degrade_state_.load(std::memory_order_acquire) && !this->degrade_ready_.load(std::memory_order_acquire)) {
        std::this_thread::sleep_for(std::chrono::milliseconds(50)); // block 50ms
      }
      brpc::Controller tmp_cntl;
      this->stubs_[idx]->SendRequest(&tmp_cntl, &request, response, NULL);
      if (cntl.Failed()) {
        std::cerr << "brpc second try failed: " << cntl.ErrorText() << std::endl;
      } 
    }
    #endif
    return true;
  }
}

#ifdef RPC_REPLICA
uint64_t NoFDBConnection::GetTotalSendLatencies()
{
  return this->total_send_latencies_.load();
}
uint64_t NoFDBConnection::GetTotalReceiveLatencies()
{
  return this->total_receive_latencies_.load();
}
size_t NoFDBConnection::GetTotalRequests()
{
  return this->total_requests_.load();
}
#endif
