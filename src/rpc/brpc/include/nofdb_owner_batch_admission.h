#ifndef NOFDB_OWNER_BATCH_ADMISSION_H
#define NOFDB_OWNER_BATCH_ADMISSION_H

#include <cstddef>
#include <cstdint>
#include <deque>
#include <list>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "db/nofdb/nofdb_impl.h"
#include "db.pb.h"
#include "nofdb_full_rpc_latency_breakdown.h"
#include "rocksdb/slice.h"
#include "rocksdb/status.h"

namespace nofdb_rpc {

class NoFDBHighPerformanceClientTicket;

struct NoFDBOwnerRequestContext {
  int fd = -1;
  uint64_t connection_id = 0;
  int64_t correlation_id = 0;
  nofdb::OpType op = nofdb::GET;

  std::string owned_key;
  std::string owned_value;
  ROCKSDB_NAMESPACE::Slice key;
  ROCKSDB_NAMESPACE::Slice value;
  std::string read_value;
  ROCKSDB_NAMESPACE::NoFDBOwnerRuntimeTicket ticket;
  NoFDBFullRpcLatencyTrace latency_trace;
  bool rpc_replica_forwarded = false;
  bool rpc_replication_required = false;
  bool rpc_replication_fanout_complete = false;
  size_t rpc_replication_next_endpoint = 0;
  ROCKSDB_NAMESPACE::Status rpc_replication_status;
  std::vector<NoFDBHighPerformanceClientTicket*> rpc_replication_tickets;

  void* transport_connection = nullptr;
  void* transport_buffer = nullptr;
  uint32_t response_send_retry_count = 0;

  ~NoFDBOwnerRequestContext() = default;

  NoFDBOwnerRequestContext() = default;
  NoFDBOwnerRequestContext(const NoFDBOwnerRequestContext&) = delete;
  NoFDBOwnerRequestContext& operator=(const NoFDBOwnerRequestContext&) = delete;

  void SetOwnedKeyValue(std::string key_in, std::string value_in) {
    owned_key = std::move(key_in);
    owned_value = std::move(value_in);
    key = ROCKSDB_NAMESPACE::Slice(owned_key);
    value = ROCKSDB_NAMESPACE::Slice(owned_value);
  }

  void SetOwnedKeyOnly(std::string key_in) {
    owned_key = std::move(key_in);
    owned_value.clear();
    key = ROCKSDB_NAMESPACE::Slice(owned_key);
    value = ROCKSDB_NAMESPACE::Slice();
  }

};

using NoFDBOwnerRequestPtr = std::unique_ptr<NoFDBOwnerRequestContext>;

enum class NoFDBOwnerSubmitResult {
  kSubmitted,
  kRetryLater,
  kCompletedWithError,
};

class NoFDBOwnerBatchAdmission {
 public:
  struct Options {
    size_t max_staged_requests = 8192;
    uint64_t max_staged_bytes = 128ULL * 1024ULL * 1024ULL;
  };

  NoFDBOwnerBatchAdmission() = default;
  explicit NoFDBOwnerBatchAdmission(const Options& options)
      : options_(options) {}

  bool CanAccept(const NoFDBOwnerRequestContext& request) const;
  bool Enqueue(NoFDBOwnerRequestPtr request);

  template <typename Submitter>
  bool DrainToStorage(Submitter&& submitter,
                      std::list<NoFDBOwnerRequestPtr>* outstanding) {
    if (outstanding == nullptr) {
      return false;
    }
    bool progress = false;
    storage_backpressured_ = false;
    while (!ingress_.empty()) {
      NoFDBOwnerRequestContext* request = ingress_.front().get();
      const NoFDBOwnerSubmitResult result = submitter(request);
      if (result == NoFDBOwnerSubmitResult::kRetryLater) {
        storage_backpressured_ = true;
        break;
      }
      staged_bytes_ -= RequestBytes(*request);
      if (result == NoFDBOwnerSubmitResult::kSubmitted) {
        outstanding->splice(outstanding->end(), ingress_, ingress_.begin());
      } else {
        ingress_.pop_front();
      }
      progress = true;
    }
    return progress;
  }

  bool empty() const { return ingress_.empty(); }
  bool storage_backpressured() const { return storage_backpressured_; }
  size_t staged_requests() const { return ingress_.size(); }
  uint64_t staged_bytes() const { return staged_bytes_; }
  bool HasTransportConnection(const void* connection) const;

  static uint64_t RequestBytes(const NoFDBOwnerRequestContext& request) {
    return static_cast<uint64_t>(request.key.size() + request.value.size());
  }

 private:
  Options options_;
  std::list<NoFDBOwnerRequestPtr> ingress_;
  uint64_t staged_bytes_ = 0;
  bool storage_backpressured_ = false;
};

}  // namespace nofdb_rpc

#endif  // NOFDB_OWNER_BATCH_ADMISSION_H
