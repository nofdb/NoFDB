#ifndef NOFDB_HIGH_PERFORMANCE_CLIENT_H
#define NOFDB_HIGH_PERFORMANCE_CLIENT_H

#include <cstddef>
#include <cstdint>
#include <list>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

#include "nofdb_native_rdma_transport.h"
#include "nofdb_native_rpc_wire.h"
#include "nofdb_native_tcp_transport.h"
#include "rocksdb/status.h"

namespace nofdb_rpc {

enum class NoFDBHighPerformanceClientTransport {
  kNativeTcp,
  kNativeRdma,
};

struct NoFDBHighPerformanceClientEndpoint {
  std::string host;
  uint16_t port = 0;
};

struct NoFDBHighPerformanceClientOptions {
  std::vector<NoFDBHighPerformanceClientEndpoint> owners;
  NoFDBHighPerformanceClientTransport transport =
      NoFDBHighPerformanceClientTransport::kNativeRdma;
  NoFDBNativeTcpOptions tcp;
  NoFDBNativeRdmaOptions rdma;
  size_t max_response_size = 64ULL * 1024ULL * 1024ULL;
  std::string eval11_event_file;
  bool auto_reconnect_failed_endpoint = true;
};

class NoFDBHighPerformanceClientTicket {
 public:
  bool completed() const { return completed_; }
  bool reapable() const { return completed_ && send_buffer_ == nullptr; }
  const ROCKSDB_NAMESPACE::Status& status() const { return status_; }
  const std::string& value() const { return value_; }
  uint64_t correlation_id() const { return correlation_id_; }
  uint64_t server_receive_ns() const { return server_receive_ns_; }
  uint64_t server_reply_ns() const { return server_reply_ns_; }
  size_t owner_index() const { return owner_index_; }

 private:
  friend class NoFDBHighPerformanceClient;

  uint64_t correlation_id_ = 0;
  size_t owner_index_ = 0;
  bool completed_ = false;
  ROCKSDB_NAMESPACE::Status status_;
  std::string value_;
  uint64_t server_receive_ns_ = 0;
  uint64_t server_reply_ns_ = 0;
  NoFDBNativeRdmaBuffer* send_buffer_ = nullptr;
};

class NoFDBHighPerformanceClient {
 public:
  explicit NoFDBHighPerformanceClient(NoFDBHighPerformanceClientOptions options);
  ~NoFDBHighPerformanceClient();

  NoFDBHighPerformanceClient(const NoFDBHighPerformanceClient&) = delete;
  NoFDBHighPerformanceClient& operator=(const NoFDBHighPerformanceClient&) =
      delete;

  ROCKSDB_NAMESPACE::Status Connect();
  void Close();
  ROCKSDB_NAMESPACE::Status ReplaceEndpoint(
      size_t endpoint_index,
      const NoFDBHighPerformanceClientEndpoint& endpoint);
  ROCKSDB_NAMESPACE::Status ReconnectEndpoint(size_t endpoint_index);

  ROCKSDB_NAMESPACE::Status SubmitGet(
      const ROCKSDB_NAMESPACE::Slice& key,
      NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id = 0);
  ROCKSDB_NAMESPACE::Status SubmitPut(
      const ROCKSDB_NAMESPACE::Slice& key, const ROCKSDB_NAMESPACE::Slice& value,
      NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id = 0);
  ROCKSDB_NAMESPACE::Status SubmitDelete(
      const ROCKSDB_NAMESPACE::Slice& key,
      NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id = 0);
  ROCKSDB_NAMESPACE::Status SubmitPutToEndpoint(
      size_t endpoint_index, const ROCKSDB_NAMESPACE::Slice& key,
      const ROCKSDB_NAMESPACE::Slice& value,
      NoFDBHighPerformanceClientTicket** ticket,
      bool rpc_replica_forwarded, uint64_t trace_id = 0);
  ROCKSDB_NAMESPACE::Status SubmitDeleteToEndpoint(
      size_t endpoint_index, const ROCKSDB_NAMESPACE::Slice& key,
      NoFDBHighPerformanceClientTicket** ticket,
      bool rpc_replica_forwarded, uint64_t trace_id = 0);
  ROCKSDB_NAMESPACE::Status SubmitControlToEndpoint(
      size_t endpoint_index, const ROCKSDB_NAMESPACE::Slice& command,
      NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id = 0);
  size_t RouteOwnerForKey(const ROCKSDB_NAMESPACE::Slice& key) const {
    return OwnerForKey(key);
  }
  size_t EndpointCount() const { return options_.owners.size(); }

  uint32_t Poll(uint32_t budget = 0);
  void FailEndpoint(size_t endpoint_index,
                    const ROCKSDB_NAMESPACE::Status& status);
  void CompleteTicketWithStatus(NoFDBHighPerformanceClientTicket* ticket,
                                const ROCKSDB_NAMESPACE::Status& status);
  void Reap(NoFDBHighPerformanceClientTicket* ticket);

 private:
  struct EndpointState {
    NoFDBNativeTcpConnection tcp_endpoint;
    NoFDBNativeRdmaEndpoint rdma_endpoint;
    std::vector<NoFDBNativeRdmaCompletion> rdma_completions;
    bool failed = false;
  };

  ROCKSDB_NAMESPACE::Status ConnectEndpointState(
      const NoFDBHighPerformanceClientEndpoint& endpoint, EndpointState* state);
  ROCKSDB_NAMESPACE::Status SubmitTcp(
      EndpointState* endpoint, NoFDBNativeOp op, uint64_t correlation_id,
      uint64_t trace_id, const ROCKSDB_NAMESPACE::Slice& key,
      const ROCKSDB_NAMESPACE::Slice& value, bool rpc_replica_forwarded);
  ROCKSDB_NAMESPACE::Status SubmitRdma(
      EndpointState* endpoint, NoFDBNativeOp op, uint64_t correlation_id,
      uint64_t trace_id, const ROCKSDB_NAMESPACE::Slice& key,
      const ROCKSDB_NAMESPACE::Slice& value,
      NoFDBHighPerformanceClientTicket* ticket, bool rpc_replica_forwarded);
  uint32_t PollTcpEndpoint(size_t owner, EndpointState* endpoint,
                           uint32_t budget);
  uint32_t PollRdmaEndpoint(size_t owner, EndpointState* endpoint,
                            uint32_t budget);
  ROCKSDB_NAMESPACE::Status Submit(
      NoFDBNativeOp op, const ROCKSDB_NAMESPACE::Slice& key,
      const ROCKSDB_NAMESPACE::Slice& value,
      NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id);
  ROCKSDB_NAMESPACE::Status SubmitToEndpoint(
      size_t endpoint_index, NoFDBNativeOp op,
      const ROCKSDB_NAMESPACE::Slice& key,
      const ROCKSDB_NAMESPACE::Slice& value,
      NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id,
      bool rpc_replica_forwarded);
  ROCKSDB_NAMESPACE::Status StatusFromResponse(
      const NoFDBNativeResponseView& response) const;
  size_t OwnerForKey(const ROCKSDB_NAMESPACE::Slice& key) const;
  void MarkEndpointFailed(size_t owner_index,
                          const ROCKSDB_NAMESPACE::Status& status);
  void RecordEval11Event(size_t owner_index, const std::string& event,
                         const std::string& detail) const;

  NoFDBHighPerformanceClientOptions options_;
  std::vector<std::unique_ptr<EndpointState>> endpoints_;
  std::list<std::unique_ptr<NoFDBHighPerformanceClientTicket>> tickets_;
  std::unordered_map<uint64_t, NoFDBHighPerformanceClientTicket*> by_correlation_;
  std::unordered_map<NoFDBNativeRdmaBuffer*, NoFDBHighPerformanceClientTicket*>
      by_send_buffer_;
  uint64_t next_correlation_id_ = 1;
  bool connected_ = false;
  mutable uint32_t eval11_event_count_ = 0;
};

}  // namespace nofdb_rpc

#endif  // NOFDB_HIGH_PERFORMANCE_CLIENT_H
