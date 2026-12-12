#include "nofdb_owner_rdma_poller.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <pthread.h>
#include <sched.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <cctype>
#include <cstring>
#include <fstream>
#include <iostream>
#include <list>
#include <memory>
#include <sstream>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

#include "db/nofdb/nofdb_impl.h"
#include "nofdb_native_rpc_wire.h"
#include "nofdb_owner_batch_admission.h"
#include "nofdb_owner_routing.h"
#include "rocksdb/options.h"
#include "rocksdb/slice.h"

namespace nofdb_rpc {

namespace {

constexpr int kMaxEpollEvents = 16;
constexpr uint32_t kMaxEval11ResponseSendEvents = 64;
constexpr uint32_t kMaxResponseNoBufferRetries = 4096;

enum class ResponseSendResult {
  kOk,
  kClosed,
  kNoBuffer,
  kEncodeError,
  kPostError,
};

const char* ResponseSendResultName(ResponseSendResult result) {
  switch (result) {
    case ResponseSendResult::kOk:
      return "ok";
    case ResponseSendResult::kClosed:
      return "closed";
    case ResponseSendResult::kNoBuffer:
      return "no_buffer";
    case ResponseSendResult::kEncodeError:
      return "encode_error";
    case ResponseSendResult::kPostError:
      return "post_error";
  }
  return "unknown";
}

void CpuRelax() {
#if defined(__x86_64__) || defined(__i386__)
  __asm__ __volatile__("pause");
#else
  std::this_thread::yield();
#endif
}

int SetNonBlocking(int fd) {
  const int flags = fcntl(fd, F_GETFL, 0);
  if (flags < 0) {
    return -1;
  }
  return fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

void CloseFd(int* fd) {
  if (fd != nullptr && *fd >= 0) {
    close(*fd);
    *fd = -1;
  }
}

ROCKSDB_NAMESPACE::Status SetPollerThreadAffinity(
    std::thread* thread, int core_id, bool require_affinity) {
  if (core_id < 0) {
    if (require_affinity) {
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "NoFDB RDMA owner poller requires an explicit core id");
    }
    return ROCKSDB_NAMESPACE::Status::OK();
  }
#if defined(__linux__)
  cpu_set_t cpuset;
  CPU_ZERO(&cpuset);
  CPU_SET(core_id, &cpuset);
  const int rc =
      pthread_setaffinity_np(thread->native_handle(), sizeof(cpuset), &cpuset);
  if (rc != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("pthread_setaffinity_np failed",
                                             std::strerror(rc));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
#else
  (void)thread;
  (void)core_id;
  if (require_affinity) {
    return ROCKSDB_NAMESPACE::Status::NotSupported(
        "NoFDB RDMA owner poller affinity is only implemented on Linux");
  }
  return ROCKSDB_NAMESPACE::Status::OK();
#endif
}

void SetPollerThreadName(std::thread* thread) {
#if defined(__linux__)
  if (thread != nullptr && thread->joinable()) {
    pthread_setname_np(thread->native_handle(), "nof_owner_rdma");
  }
#else
  (void)thread;
#endif
}

nofdb::OpType ToDbOp(NoFDBNativeOp op) {
  switch (op) {
    case kNoFDBNativeGet:
      return nofdb::GET;
    case kNoFDBNativePut:
      return nofdb::PUT;
    case kNoFDBNativeDelete:
      return nofdb::DELETE;
    default:
      return nofdb::GET;
  }
}

NoFDBRpcReadSource ToRpcReadSource(
    ROCKSDB_NAMESPACE::NoFDBForegroundReadSource source) {
  switch (source) {
    case ROCKSDB_NAMESPACE::NoFDBForegroundReadSource::kReadKVCache:
      return NoFDBRpcReadSource::kReadKVCache;
    case ROCKSDB_NAMESPACE::NoFDBForegroundReadSource::kMemtable:
      return NoFDBRpcReadSource::kMemtable;
    case ROCKSDB_NAMESPACE::NoFDBForegroundReadSource::kDeletedIndexEntry:
      return NoFDBRpcReadSource::kDeletedIndexEntry;
    case ROCKSDB_NAMESPACE::NoFDBForegroundReadSource::kValueIO:
      return NoFDBRpcReadSource::kValueIO;
    case ROCKSDB_NAMESPACE::NoFDBForegroundReadSource::kNone:
      return NoFDBRpcReadSource::kNone;
  }
  return NoFDBRpcReadSource::kNone;
}

void CopyReadTraceToRpc(const ROCKSDB_NAMESPACE::NoFDBForegroundReadTrace& src,
                        NoFDBRpcReadLatencyTrace* dst) {
  if (dst == nullptr) {
    return;
  }
  dst->enabled = src.enabled;
  dst->source = ToRpcReadSource(src.source);
  dst->read_kv_cache_lookup_us = src.read_kv_cache_lookup_us;
  dst->capture_refs_us = src.capture_refs_us;
  dst->memtable_lookup_us = src.memtable_lookup_us;
  dst->read_plan_build_us = src.read_plan_build_us;
  dst->value_io_prepare_submit_us = src.value_io_prepare_submit_us;
  dst->value_io_wait_us = src.value_io_wait_us;
  dst->value_io_poll_count = src.value_io_poll_count;
  dst->value_io_submit_to_first_poll_us =
      src.value_io_submit_to_first_poll_us;
  dst->value_io_last_poll_to_complete_us =
      src.value_io_last_poll_to_complete_us;
  dst->value_io_subop_count = src.value_io_subop_count;
  dst->value_io_subop_completed_count = src.value_io_subop_completed_count;
  dst->value_io_subop_io_us = src.value_io_subop_io_us;
  dst->value_io_subop_to_owner_poll_us =
      src.value_io_subop_to_owner_poll_us;
  dst->decode_copy_us = src.decode_copy_us;
  dst->foreground_total_us = src.foreground_total_us;
  dst->queued_complete_delay_us = src.queued_complete_delay_us;
}

void CopyWriteTraceToRpc(
    const ROCKSDB_NAMESPACE::NoFDBForegroundWriteTrace& src,
    NoFDBRpcWriteLatencyTrace* dst) {
  if (dst == nullptr) {
    return;
  }
  dst->enabled = src.enabled;
  dst->batch_records = src.batch_records;
  dst->aligned_wal_bytes = src.aligned_wal_bytes;
  dst->queue_wait_us = src.queue_wait_us;
  dst->batch_wait_us = src.batch_wait_us;
  dst->wal_size_us = src.wal_size_us;
  dst->prepare_target_us = src.prepare_target_us;
  dst->sequence_assign_us = src.sequence_assign_us;
  dst->wal_submit_us = src.wal_submit_us;
  dst->memtable_apply_us = src.memtable_apply_us;
  dst->wal_wait_us = src.wal_wait_us;
  dst->foreground_total_us = src.foreground_total_us;
  dst->queued_complete_delay_us = src.queued_complete_delay_us;
}

bool ParseControlBoolValue(const std::string& command, bool* value) {
  if (value == nullptr) {
    return false;
  }
  const size_t eq = command.find('=');
  if (eq == std::string::npos) {
    return false;
  }
  std::string raw = command.substr(eq + 1);
  for (char& ch : raw) {
    ch = static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
  }
  if (raw == "1" || raw == "true" || raw == "yes" || raw == "on") {
    *value = true;
    return true;
  }
  if (raw == "0" || raw == "false" || raw == "no" || raw == "off") {
    *value = false;
    return true;
  }
  return false;
}

std::string FormatReadCacheStatsRow(
    uint32_t owner_id, const ROCKSDB_NAMESPACE::ReadKVCacheStats& stats) {
  std::ostringstream oss;
  oss << owner_id << '\t' << stats.lookup << '\t' << stats.hit << '\t'
      << stats.miss << '\t' << stats.read_insert << '\t'
      << stats.put_update_hit << '\t' << stats.put_update_miss_noop << '\t'
      << stats.recent_write_insert << '\t' << stats.recent_write_hit << '\t'
      << stats.recent_write_promote << '\t' << stats.put_stale_ignored
      << '\t' << stats.invalidate << '\t' << stats.evict << '\t'
      << stats.read_partition_evict << '\t'
      << stats.recent_write_partition_evict << '\t' << stats.entries << '\t'
      << stats.read_partition_entries << '\t'
      << stats.recent_write_partition_entries << '\n';
  return oss.str();
}

std::string FormatWALBufferStatsRow(
    uint32_t owner_id,
    const ROCKSDB_NAMESPACE::NoFDBWALBufferStats& stats) {
  std::ostringstream oss;
  oss << owner_id << '\t' << (stats.enabled ? 1 : 0) << '\t'
      << stats.records_buffered << '\t' << stats.client_payload_bytes << '\t'
      << stats.pages_sealed << '\t' << stats.pages_submitted << '\t'
      << stats.pages_completed << '\t' << stats.pages_failed << '\n';
  return oss.str();
}

}  // namespace

struct NoFDBOwnerRdmaPoller::Impl {
  struct Connection {
    uint64_t id = 0;
    NoFDBNativeRdmaEndpoint endpoint;
    bool closing = false;
    uint32_t pending_sends = 0;
  };

  explicit Impl(NoFDBOwnerRdmaPoller* poller)
      : poller(poller),
        admission(NoFDBOwnerBatchAdmission::Options{
            poller->options_.max_staged_requests,
            poller->options_.max_staged_bytes}),
        latency(poller->options_.latency_breakdown,
                poller->options_.local_owner_id,
                poller->options_.route_owner_id, "rdma") {}

  NoFDBOwnerRdmaPoller* poller = nullptr;
  int listen_fd = -1;
  int epoll_fd = -1;
  uint64_t next_connection_id = 1;
  std::unordered_map<int, std::unique_ptr<Connection>> connections;
  NoFDBOwnerBatchAdmission admission;
  std::list<NoFDBOwnerRequestPtr> outstanding;
  std::vector<NoFDBNativeRdmaCompletion> completions;
  std::unique_ptr<NoFDBHighPerformanceClient> replica_client;
  bool replica_client_connected = false;
  NoFDBFullRpcLatencyBreakdownCollector latency;
  uint32_t eval11_accept_events = 0;
  uint32_t eval11_recv_events = 0;
  uint32_t eval11_submit_events = 0;
  uint32_t eval11_complete_events = 0;
  uint32_t eval11_reject_events = 0;
  uint32_t eval11_send_events = 0;
  uint32_t eval11_drop_events = 0;
  uint32_t eval11_wc_error_events = 0;
  uint64_t eval11_accept_total = 0;
  uint64_t eval11_recv_total = 0;
  uint64_t eval11_submit_total = 0;
  uint64_t eval11_complete_total = 0;
  uint64_t eval11_reject_total = 0;
  uint64_t eval11_send_no_buffer_total = 0;
  uint64_t eval11_send_encode_error_total = 0;
  uint64_t eval11_send_post_error_total = 0;
  uint64_t eval11_response_drop_total = 0;
  uint64_t eval11_wc_recv_total = 0;
  uint64_t eval11_wc_send_total = 0;
  uint64_t eval11_wc_error_total = 0;

  void RecordEval11PollerEvent(const std::string& event,
                               const std::string& detail) const {
    if (poller->options_.eval11_event_file.empty()) {
      return;
    }
    std::ofstream out(poller->options_.eval11_event_file,
                      std::ios::out | std::ios::app);
    if (!out.is_open()) {
      return;
    }
    out << NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs() << '\t'
        << event << '\t' << poller->options_.eval11_instance_id << '\t'
        << "owner=" << poller->options_.local_owner_id
        << " route_owner=" << poller->options_.route_owner_id
        << " port=" << poller->options_.port;
    if (!detail.empty()) {
      out << ' ' << detail;
    }
    out << '\n';
  }

  void RecordEval11PollerSummary(const std::string& reason) const {
    RecordEval11PollerEvent(
        "owner_poller_summary",
        "reason=" + reason +
            " accept_total=" + std::to_string(eval11_accept_total) +
            " recv_total=" + std::to_string(eval11_recv_total) +
            " submit_total=" + std::to_string(eval11_submit_total) +
            " complete_total=" + std::to_string(eval11_complete_total) +
            " reject_total=" + std::to_string(eval11_reject_total) +
            " send_no_buffer_total=" +
            std::to_string(eval11_send_no_buffer_total) +
            " send_encode_error_total=" +
            std::to_string(eval11_send_encode_error_total) +
            " send_post_error_total=" +
            std::to_string(eval11_send_post_error_total) +
            " response_drop_total=" +
            std::to_string(eval11_response_drop_total) +
            " wc_recv_total=" + std::to_string(eval11_wc_recv_total) +
            " wc_send_total=" + std::to_string(eval11_wc_send_total) +
            " wc_error_total=" + std::to_string(eval11_wc_error_total) +
            " staged_requests=" +
            std::to_string(admission.staged_requests()) +
            " outstanding=" + std::to_string(outstanding.size()) +
            " connections=" + std::to_string(connections.size()));
  }

  ROCKSDB_NAMESPACE::Status OpenListenSocket() {
    listen_fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
    if (listen_fd < 0) {
      return ROCKSDB_NAMESPACE::Status::IOError("socket failed",
                                               std::strerror(errno));
    }
    int reuse = 1;
    setsockopt(listen_fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));

    sockaddr_in addr;
    std::memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(poller->options_.port);
    if (inet_pton(AF_INET, poller->options_.listen_ip.c_str(),
                  &addr.sin_addr) != 1) {
      CloseFd(&listen_fd);
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "invalid RDMA owner listen ip");
    }
    if (bind(listen_fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) != 0) {
      const std::string err = std::strerror(errno);
      CloseFd(&listen_fd);
      return ROCKSDB_NAMESPACE::Status::IOError("bind failed", err);
    }
    if (listen(listen_fd, SOMAXCONN) != 0) {
      const std::string err = std::strerror(errno);
      CloseFd(&listen_fd);
      return ROCKSDB_NAMESPACE::Status::IOError("listen failed", err);
    }

    epoll_fd = epoll_create1(EPOLL_CLOEXEC);
    if (epoll_fd < 0) {
      const std::string err = std::strerror(errno);
      CloseFd(&listen_fd);
      return ROCKSDB_NAMESPACE::Status::IOError("epoll_create1 failed", err);
    }
    epoll_event ev;
    std::memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN;
    ev.data.fd = listen_fd;
    if (epoll_ctl(epoll_fd, EPOLL_CTL_ADD, listen_fd, &ev) != 0) {
      const std::string err = std::strerror(errno);
      CloseFd(&epoll_fd);
      CloseFd(&listen_fd);
      return ROCKSDB_NAMESPACE::Status::IOError("epoll add listen fd failed",
                                               err);
    }
    completions.reserve(poller->options_.rdma.poll_cq_batch == 0
                            ? 32
                            : poller->options_.rdma.poll_cq_batch);
    RecordEval11PollerEvent(
        "owner_poller_listen",
        "route_count=" + std::to_string(poller->options_.route_owner_count) +
            " local_count=" +
            std::to_string(poller->options_.local_owner_count) +
            " core=" + std::to_string(poller->options_.core_id));
    return ROCKSDB_NAMESPACE::Status::OK();
  }

  void AcceptReady() {
    for (;;) {
      sockaddr_in peer;
      socklen_t peer_len = sizeof(peer);
      const int fd = accept4(listen_fd, reinterpret_cast<sockaddr*>(&peer),
                             &peer_len, SOCK_CLOEXEC);
      if (fd < 0) {
        if (errno == EAGAIN || errno == EWOULDBLOCK) {
          return;
        }
        if (errno == EINTR) {
          continue;
        }
        return;
      }
      auto conn = std::unique_ptr<Connection>(new Connection);
      conn->id = next_connection_id++;
      ++eval11_accept_total;
      ROCKSDB_NAMESPACE::Status status =
          conn->endpoint.InitServerAccepted(fd, poller->options_.rdma);
      if (!status.ok()) {
        std::cerr << "NoFDB RDMA owner accept failed: "
                  << status.ToString() << std::endl;
        continue;
      }
      const int control_fd = conn->endpoint.control_fd();
      if (eval11_accept_events < 16) {
        char peer_ip[INET_ADDRSTRLEN] = {0};
        inet_ntop(AF_INET, &peer.sin_addr, peer_ip, sizeof(peer_ip));
        RecordEval11PollerEvent(
            "owner_poller_accept",
            "conn=" + std::to_string(conn->id) +
                " peer=" + std::string(peer_ip) + ":" +
                std::to_string(ntohs(peer.sin_port)));
        ++eval11_accept_events;
      }
      if (SetNonBlocking(control_fd) != 0) {
        std::cerr << "NoFDB RDMA owner set nonblocking failed: "
                  << std::strerror(errno) << std::endl;
        conn->endpoint.Shutdown();
        continue;
      }
      epoll_event ev;
      std::memset(&ev, 0, sizeof(ev));
      ev.events = EPOLLRDHUP | EPOLLHUP | EPOLLERR;
      ev.data.fd = control_fd;
      if (epoll_ctl(epoll_fd, EPOLL_CTL_ADD, control_fd, &ev) != 0) {
        std::cerr << "NoFDB RDMA owner epoll add control fd failed: "
                  << std::strerror(errno) << std::endl;
        conn->endpoint.Shutdown();
        continue;
      }
      connections.emplace(control_fd, std::move(conn));
    }
  }

  ResponseSendResult SendNativeResponse(
      Connection* conn, uint64_t correlation_id,
      const ROCKSDB_NAMESPACE::Status& status,
      const ROCKSDB_NAMESPACE::Slice& value, uint64_t server_receive_ns,
      uint64_t server_reply_ns) {
    if (conn == nullptr || conn->closing) {
      return ResponseSendResult::kClosed;
    }
    NoFDBNativeRdmaBuffer* send = conn->endpoint.AcquireSendBuffer();
    if (send == nullptr) {
      ++eval11_send_no_buffer_total;
      if (eval11_send_events < kMaxEval11ResponseSendEvents) {
        RecordEval11PollerEvent(
            "owner_poller_response_send_no_buffer",
            "conn=" + std::to_string(conn->id) +
                " corr=" + std::to_string(correlation_id) +
                " pending_sends=" + std::to_string(conn->pending_sends));
        ++eval11_send_events;
      }
      return ResponseSendResult::kNoBuffer;
    }
    size_t encoded = 0;
    ROCKSDB_NAMESPACE::Status encode_status = EncodeNoFDBNativeResponseToBuffer(
        correlation_id, status, value, send->char_data(), send->capacity(),
        &encoded, server_receive_ns, server_reply_ns);
    if (!encode_status.ok()) {
      conn->endpoint.ReleaseSendBuffer(send);
      ++eval11_send_encode_error_total;
      if (eval11_send_events < kMaxEval11ResponseSendEvents) {
        RecordEval11PollerEvent(
            "owner_poller_response_encode_error",
            "conn=" + std::to_string(conn->id) +
                " corr=" + std::to_string(correlation_id) +
                " status=" + encode_status.ToString());
        ++eval11_send_events;
      }
      return ResponseSendResult::kEncodeError;
    }
    ROCKSDB_NAMESPACE::Status post_status =
        conn->endpoint.PostSend(send, static_cast<uint32_t>(encoded));
    if (!post_status.ok()) {
      conn->endpoint.ReleaseSendBuffer(send);
      conn->closing = true;
      ++eval11_send_post_error_total;
      if (eval11_send_events < kMaxEval11ResponseSendEvents) {
        RecordEval11PollerEvent(
            "owner_poller_response_post_error",
            "conn=" + std::to_string(conn->id) +
                " corr=" + std::to_string(correlation_id) +
                " status=" + post_status.ToString());
        ++eval11_send_events;
      }
      return ResponseSendResult::kPostError;
    }
    ++conn->pending_sends;
    return ResponseSendResult::kOk;
  }

  void RecordResponse(NoFDBOwnerRequestContext* ctx,
                      const ROCKSDB_NAMESPACE::Status& status) {
    if (ctx == nullptr) {
      return;
    }
    latency.RecordComplete(ctx->latency_trace, ctx->correlation_id, ctx->op,
                           ctx->key, ctx->value, status);
  }

  bool RpcReplicationEnabled() const {
    return poller->options_.rpc_replication_enabled;
  }

  ROCKSDB_NAMESPACE::Status EnsureReplicaClientConnected() {
    if (!RpcReplicationEnabled() || replica_client_connected) {
      return ROCKSDB_NAMESPACE::Status::OK();
    }
    if (poller->options_.rpc_replica_endpoints.empty()) {
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "rpc_replication has no secondary endpoints");
    }
    NoFDBHighPerformanceClientOptions options;
    options.owners = poller->options_.rpc_replica_endpoints;
    options.transport = poller->options_.rpc_replica_transport;
    options.tcp = poller->options_.rpc_replica_tcp;
    options.rdma = poller->options_.rpc_replica_rdma;
    replica_client.reset(new NoFDBHighPerformanceClient(options));
    ROCKSDB_NAMESPACE::Status status = replica_client->Connect();
    if (!status.ok()) {
      replica_client.reset();
      replica_client_connected = false;
      return status;
    }
    replica_client_connected = true;
    return ROCKSDB_NAMESPACE::Status::OK();
  }

  bool IsWriteLike(const NoFDBOwnerRequestContext& ctx) const {
    return ctx.op == nofdb::PUT || ctx.op == nofdb::DELETE;
  }

  bool SubmitPendingReplicaFanout(NoFDBOwnerRequestContext* ctx) {
    if (ctx == nullptr || !ctx->rpc_replication_required ||
        ctx->rpc_replication_fanout_complete ||
        !ctx->rpc_replication_status.ok()) {
      return false;
    }
    ROCKSDB_NAMESPACE::Status status = EnsureReplicaClientConnected();
    if (!status.ok()) {
      ctx->rpc_replication_status = status;
      ctx->rpc_replication_fanout_complete = true;
      return true;
    }
    bool progress = false;
    while (ctx->rpc_replication_next_endpoint <
           poller->options_.rpc_replica_endpoints.size()) {
      NoFDBHighPerformanceClientTicket* ticket = nullptr;
      const size_t endpoint = ctx->rpc_replication_next_endpoint;
      if (ctx->op == nofdb::PUT) {
        status = replica_client->SubmitPutToEndpoint(
            endpoint, ctx->key, ctx->value, &ticket, true);
      } else if (ctx->op == nofdb::DELETE) {
        status = replica_client->SubmitDeleteToEndpoint(endpoint, ctx->key,
                                                        &ticket, true);
      } else {
        status = ROCKSDB_NAMESPACE::Status::InvalidArgument(
            "rpc_replication fanout supports only PUT/DELETE");
      }
      if (status.IsBusy()) {
        return progress;
      }
      if (!status.ok()) {
        ctx->rpc_replication_status = status;
        ctx->rpc_replication_fanout_complete = true;
        return true;
      }
      ctx->rpc_replication_tickets.push_back(ticket);
      ++ctx->rpc_replication_next_endpoint;
      progress = true;
    }
    ctx->rpc_replication_fanout_complete = true;
    return progress;
  }

  bool SubmitPendingReplicaFanouts() {
    bool progress = false;
    for (auto& request : outstanding) {
      if (SubmitPendingReplicaFanout(request.get())) {
        progress = true;
      }
    }
    return progress;
  }

  bool ReplicaFanoutReady(NoFDBOwnerRequestContext* ctx,
                          ROCKSDB_NAMESPACE::Status* status) {
    if (status != nullptr) {
      *status = ROCKSDB_NAMESPACE::Status::OK();
    }
    if (ctx == nullptr || !ctx->rpc_replication_required) {
      return true;
    }
    if (!ctx->rpc_replication_status.ok()) {
      if (status != nullptr) {
        *status = ctx->rpc_replication_status;
      }
      return true;
    }
    if (!ctx->rpc_replication_fanout_complete) {
      return false;
    }
    for (NoFDBHighPerformanceClientTicket* ticket :
         ctx->rpc_replication_tickets) {
      if (ticket == nullptr || !ticket->completed() || !ticket->reapable()) {
        return false;
      }
    }
    for (NoFDBHighPerformanceClientTicket* ticket :
         ctx->rpc_replication_tickets) {
      if (!ticket->status().ok() && status != nullptr) {
        *status = ticket->status();
      }
    }
    if (replica_client != nullptr) {
      for (NoFDBHighPerformanceClientTicket* ticket :
           ctx->rpc_replication_tickets) {
        replica_client->Reap(ticket);
      }
    }
    ctx->rpc_replication_tickets.clear();
    return true;
  }

  void RejectAndRepost(Connection* conn, NoFDBNativeRdmaBuffer* buffer,
                       uint64_t correlation_id,
                       const ROCKSDB_NAMESPACE::Status& status,
                       uint64_t server_receive_ns) {
    ++eval11_reject_total;
    if (eval11_reject_events < 16) {
      RecordEval11PollerEvent(
          "owner_poller_reject",
          "corr=" + std::to_string(correlation_id) +
              " status=" + status.ToString());
      ++eval11_reject_events;
    }
    const uint64_t server_reply_ns =
        latency.enabled() ? NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs()
                          : 0;
    const ResponseSendResult send_result =
        SendNativeResponse(conn, correlation_id, status,
                           ROCKSDB_NAMESPACE::Slice(), server_receive_ns,
                           server_reply_ns);
    if (send_result != ResponseSendResult::kOk) {
      if (conn != nullptr) {
        conn->closing = true;
      }
      return;
    }
    if (conn != nullptr && buffer != nullptr) {
      ROCKSDB_NAMESPACE::Status repost = conn->endpoint.RepostRecv(buffer);
      if (!repost.ok()) {
        conn->closing = true;
      }
    }
  }

  void StageOrReject(NoFDBOwnerRequestPtr ctx, Connection* conn,
                     NoFDBNativeRdmaBuffer* buffer) {
    if (!ctx) {
      RejectAndRepost(conn, buffer, 0,
                      ROCKSDB_NAMESPACE::Status::InvalidArgument(
                          "invalid NoFDB RDMA request context"),
                      0);
      return;
    }
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.enqueue_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    if (!admission.CanAccept(*ctx)) {
      ROCKSDB_NAMESPACE::Status status =
          ROCKSDB_NAMESPACE::Status::Busy("NoFDB owner admission queue is full");
      if (ctx->latency_trace.sampled) {
        ctx->latency_trace.complete_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
        ctx->latency_trace.response_begin_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
        ctx->latency_trace.response_epoch_ns =
            NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
      }
      const ResponseSendResult send_result =
          SendNativeResponse(conn, ctx->correlation_id, status,
                             ROCKSDB_NAMESPACE::Slice(),
                             ctx->latency_trace.ingress_epoch_ns,
                             ctx->latency_trace.response_epoch_ns);
      if (send_result != ResponseSendResult::kOk) {
        if (conn != nullptr) {
          conn->closing = true;
        }
      }
      if (conn != nullptr && buffer != nullptr && !conn->closing) {
        ROCKSDB_NAMESPACE::Status repost = conn->endpoint.RepostRecv(buffer);
        if (!repost.ok()) {
          conn->closing = true;
        }
      }
      if (ctx->latency_trace.sampled) {
        ctx->latency_trace.response_end_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      }
      RecordResponse(ctx.get(), status);
      return;
    }
    admission.Enqueue(std::move(ctx));
  }

  NoFDBOwnerSubmitResult TrySubmit(NoFDBOwnerRequestContext* ctx) {
    if (ctx == nullptr) {
      return NoFDBOwnerSubmitResult::kCompletedWithError;
    }
    ROCKSDB_NAMESPACE::Status status;
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.submit_begin_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    switch (ctx->op) {
      case nofdb::GET:
        if (ctx->rpc_replica_forwarded) {
          status = ROCKSDB_NAMESPACE::Status::InvalidArgument(
              "rpc_replication forwarded GET is not supported");
          break;
        }
        ctx->ticket.EnableReadTrace(ctx->latency_trace.sampled);
        status = poller->db_->SubmitOwnerRuntimeGet(
            ROCKSDB_NAMESPACE::ReadOptions(), ctx->key,
            poller->options_.local_owner_id, &ctx->read_value, &ctx->ticket);
        break;
      case nofdb::PUT: {
        ROCKSDB_NAMESPACE::WriteOptions options;
        options.sync = false;
        ctx->ticket.EnableWriteTrace(ctx->latency_trace.sampled);
        status = poller->db_->SubmitOwnerRuntimePut(
            options, ctx->key, ctx->value, poller->options_.local_owner_id,
            &ctx->ticket);
        break;
      }
      case nofdb::DELETE: {
        ROCKSDB_NAMESPACE::WriteOptions options;
        options.sync = false;
        ctx->ticket.EnableWriteTrace(ctx->latency_trace.sampled);
        status = poller->db_->SubmitOwnerRuntimeDelete(
            options, ctx->key, poller->options_.local_owner_id, &ctx->ticket);
        break;
      }
      default:
        status = ROCKSDB_NAMESPACE::Status::NotSupported(
            "unsupported NoFDB native operation");
        break;
    }
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.submit_end_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    if (status.ok()) {
      ++eval11_submit_total;
      if (eval11_submit_events < 32) {
        RecordEval11PollerEvent(
            "owner_poller_submit",
            "corr=" + std::to_string(ctx->correlation_id) +
                " op=" + std::to_string(static_cast<int>(ctx->op)) +
                " outstanding=" + std::to_string(outstanding.size()));
        ++eval11_submit_events;
      }
      ctx->rpc_replication_required =
          RpcReplicationEnabled() && !ctx->rpc_replica_forwarded &&
          IsWriteLike(*ctx);
      ctx->rpc_replication_fanout_complete =
          !ctx->rpc_replication_required;
      return NoFDBOwnerSubmitResult::kSubmitted;
    }
    if (status.IsBusy()) {
      if (eval11_submit_events < 32) {
        RecordEval11PollerEvent(
            "owner_poller_submit_busy",
            "corr=" + std::to_string(ctx->correlation_id) +
                " op=" + std::to_string(static_cast<int>(ctx->op)));
        ++eval11_submit_events;
      }
      return NoFDBOwnerSubmitResult::kRetryLater;
    }
    if (eval11_submit_events < 32) {
      RecordEval11PollerEvent(
          "owner_poller_submit_error",
          "corr=" + std::to_string(ctx->correlation_id) +
              " op=" + std::to_string(static_cast<int>(ctx->op)) +
              " status=" + status.ToString());
      ++eval11_submit_events;
    }
    auto* conn = static_cast<Connection*>(ctx->transport_connection);
    auto* buffer = static_cast<NoFDBNativeRdmaBuffer*>(ctx->transport_buffer);
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.complete_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      ctx->latency_trace.response_begin_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      ctx->latency_trace.response_epoch_ns =
          NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
    }
    const ResponseSendResult send_result =
        SendNativeResponse(conn, ctx->correlation_id, status,
                           ROCKSDB_NAMESPACE::Slice(),
                           ctx->latency_trace.ingress_epoch_ns,
                           ctx->latency_trace.response_epoch_ns);
    if (send_result != ResponseSendResult::kOk) {
      if (conn != nullptr) {
        conn->closing = true;
      }
    }
    if (conn != nullptr && buffer != nullptr && !conn->closing) {
      ROCKSDB_NAMESPACE::Status repost = conn->endpoint.RepostRecv(buffer);
      if (!repost.ok()) {
        conn->closing = true;
      }
    }
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.response_end_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    RecordResponse(ctx, status);
    ctx->transport_connection = nullptr;
    ctx->transport_buffer = nullptr;
    return NoFDBOwnerSubmitResult::kCompletedWithError;
  }

  bool DrainAdmissionToStorage() {
    return admission.DrainToStorage(
        [this](NoFDBOwnerRequestContext* request) {
          return TrySubmit(request);
        },
        &outstanding);
  }

  void HandleRecv(Connection* conn, NoFDBNativeRdmaBuffer* buffer,
                  uint32_t byte_len) {
    if (conn == nullptr || buffer == nullptr) {
      return;
    }
    uint64_t request_start_ns = 0;
    uint64_t request_start_epoch_ns = 0;
    if (latency.enabled()) {
      request_start_ns = NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      request_start_epoch_ns =
          NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
    }
    NoFDBNativeRequestView request;
    size_t consumed = 0;
    std::string error;
    const NoFDBNativeDecodeResult result = TryDecodeNoFDBNativeRequest(
        buffer->char_data(), byte_len, poller->options_.max_body_size,
        &request, &consumed, &error);
    if (result != NoFDBNativeDecodeResult::kFrame || consumed != byte_len) {
      RejectAndRepost(conn, buffer, request.correlation_id,
                      ROCKSDB_NAMESPACE::Status::InvalidArgument(error),
                      request_start_epoch_ns);
      return;
    }

    if (request.op == kNoFDBNativeControl) {
      std::string response;
      ROCKSDB_NAMESPACE::Status status;
      const std::string command(request.key.data(), request.key.size());
      if (command == "CLEAR_READ_CACHE" ||
          command == "CLEAR_READ_CACHE_AND_RESET_STATS") {
        poller->db_->ClearReadKVCacheForOwner(poller->options_.local_owner_id,
                                              true);
        status = ROCKSDB_NAMESPACE::Status::OK();
      } else if (command == "SNAPSHOT_READ_CACHE_STATS") {
        response = FormatReadCacheStatsRow(
            poller->options_.local_owner_id,
            poller->db_->GetReadKVCacheStatsForOwner(
                poller->options_.local_owner_id));
        status = ROCKSDB_NAMESPACE::Status::OK();
      } else if (command == "SNAPSHOT_WAL_BUFFER_STATS") {
        response = FormatWALBufferStatsRow(
            poller->options_.local_owner_id,
            poller->db_->GetWALBufferStatsForOwner(
                poller->options_.local_owner_id));
        status = ROCKSDB_NAMESPACE::Status::OK();
      } else if (command.find("SET_READ_CACHE_ENABLED=") == 0) {
        bool enabled = false;
        if (ParseControlBoolValue(command, &enabled)) {
          poller->db_->SetReadKVCacheRuntimeEnabled(enabled);
          status = ROCKSDB_NAMESPACE::Status::OK();
        } else {
          status = ROCKSDB_NAMESPACE::Status::InvalidArgument(
              "invalid SET_READ_CACHE_ENABLED value");
        }
      } else {
        status = ROCKSDB_NAMESPACE::Status::InvalidArgument(
            "unsupported NoFDB native control command: " + command);
      }
      const uint64_t server_reply_ns =
          latency.enabled()
              ? NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs()
              : 0;
      const ResponseSendResult send_result =
          SendNativeResponse(conn, request.correlation_id, status,
                             ROCKSDB_NAMESPACE::Slice(response),
                             request_start_epoch_ns, server_reply_ns);
      if (send_result != ResponseSendResult::kOk) {
        if (conn != nullptr) {
          conn->closing = true;
        }
        return;
      }
      ROCKSDB_NAMESPACE::Status repost = conn->endpoint.RepostRecv(buffer);
      if (!repost.ok()) {
        conn->closing = true;
      }
      return;
    }

    const uint32_t owner = static_cast<uint32_t>(
        StableNoFDBOwnerHashBytes(request.key.data(), request.key.size()) %
        poller->options_.route_owner_count);
    ++eval11_recv_total;
    if (eval11_recv_events < 32) {
      RecordEval11PollerEvent(
          "owner_poller_recv",
          "conn=" + std::to_string(conn->id) +
              " corr=" + std::to_string(request.correlation_id) +
              " op=" + std::to_string(static_cast<int>(request.op)) +
              " hashed_owner=" + std::to_string(owner) +
              " bytes=" + std::to_string(byte_len));
      ++eval11_recv_events;
    }
    if (request.rpc_replica_forwarded && !RpcReplicationEnabled()) {
      RejectAndRepost(conn, buffer, request.correlation_id,
                      ROCKSDB_NAMESPACE::Status::InvalidArgument(
                          "forwarded replica request requires "
                          "rpc_replication mode"),
                      request_start_epoch_ns);
      return;
    }
    if (!request.rpc_replica_forwarded &&
        owner != poller->options_.route_owner_id) {
      RejectAndRepost(conn, buffer, request.correlation_id,
                      ROCKSDB_NAMESPACE::Status::InvalidArgument(
                          "NoFDB owner route mismatch"),
                      request_start_epoch_ns);
      return;
    }

    NoFDBOwnerRequestPtr ctx(new NoFDBOwnerRequestContext);
    ctx->fd = conn->endpoint.control_fd();
    ctx->connection_id = conn->id;
    ctx->correlation_id = static_cast<int64_t>(request.correlation_id);
    ctx->op = ToDbOp(request.op);
    ctx->rpc_replica_forwarded = request.rpc_replica_forwarded;
    ctx->key = request.key;
    ctx->value = request.value;
    ctx->transport_connection = conn;
    ctx->transport_buffer = buffer;
    latency.MaybeStartTrace(&ctx->latency_trace, ctx->key,
                            request.trace_id);
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.ingress_epoch_ns = request_start_epoch_ns;
      ctx->latency_trace.ingress_ns = request_start_ns;
      ctx->latency_trace.request_done_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    StageOrReject(std::move(ctx), conn, buffer);
  }

  bool PollRdmaCompletions() {
    bool progress = false;
    for (auto& entry : connections) {
      Connection* conn = entry.second.get();
      if (conn == nullptr) {
        continue;
      }
      completions.clear();
      const uint32_t n =
          conn->endpoint.Poll(&completions, poller->options_.rdma.poll_cq_batch);
      if (n == 0) {
        continue;
      }
      progress = true;
      for (const NoFDBNativeRdmaCompletion& completion : completions) {
        if (completion.type == NoFDBNativeRdmaCompletion::Type::kRecv) {
          ++eval11_wc_recv_total;
          if (!conn->closing) {
            HandleRecv(conn, completion.buffer, completion.byte_len);
          }
        } else if (completion.type == NoFDBNativeRdmaCompletion::Type::kSend) {
          ++eval11_wc_send_total;
          conn->endpoint.ReleaseSendBuffer(completion.buffer);
          if (conn->pending_sends > 0) {
            --conn->pending_sends;
          }
        } else {
          ++eval11_wc_error_total;
          if (eval11_wc_error_events < kMaxEval11ResponseSendEvents) {
            RecordEval11PollerEvent(
                "owner_poller_rdma_completion_error",
                "conn=" + std::to_string(conn->id) +
                    " status=" + completion.status.ToString());
            ++eval11_wc_error_events;
          }
          if (completion.buffer != nullptr &&
              completion.buffer->is_send_buffer() && conn->pending_sends > 0) {
            --conn->pending_sends;
          }
          conn->endpoint.ReleaseSendBuffer(completion.buffer);
          conn->closing = true;
        }
      }
    }
    return progress;
  }

  bool CompleteOutstandingRequests() {
    bool progress = false;
    for (auto it = outstanding.begin(); it != outstanding.end();) {
      NoFDBOwnerRequestContext* ctx = it->get();
      bool ready = false;
      ROCKSDB_NAMESPACE::Status status =
          poller->db_->CheckOwnerRuntime(&ctx->ticket, &ready);
      if (!ready && status.ok()) {
        ++it;
        continue;
      }
      ROCKSDB_NAMESPACE::Status replica_status;
      if (!ReplicaFanoutReady(ctx, &replica_status)) {
        ++it;
        continue;
      }
      if (status.ok() && !replica_status.ok()) {
        status = replica_status;
      }

      auto* conn = static_cast<Connection*>(ctx->transport_connection);
      auto* buffer = static_cast<NoFDBNativeRdmaBuffer*>(ctx->transport_buffer);
      ROCKSDB_NAMESPACE::Slice value;
      if (ctx->op == nofdb::GET && status.ok()) {
        value = ROCKSDB_NAMESPACE::Slice(ctx->read_value);
      }
      if (ctx->latency_trace.sampled) {
        ctx->latency_trace.complete_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
        ctx->latency_trace.nof_replica_latency =
            ctx->ticket.nof_replica_latency();
        if (ctx->op == nofdb::GET) {
          CopyReadTraceToRpc(ctx->ticket.read_trace(),
                             &ctx->latency_trace.read_trace);
        } else {
          CopyWriteTraceToRpc(ctx->ticket.write_trace(),
                              &ctx->latency_trace.write_trace);
        }
        ctx->latency_trace.response_begin_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
        ctx->latency_trace.response_epoch_ns =
            NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
      }
      ResponseSendResult send_result = ResponseSendResult::kClosed;
      if (conn != nullptr && !conn->closing) {
        send_result =
            SendNativeResponse(conn, ctx->correlation_id, status, value,
                               ctx->latency_trace.ingress_epoch_ns,
                               ctx->latency_trace.response_epoch_ns);
      }
      if (conn != nullptr && !conn->closing &&
          send_result != ResponseSendResult::kOk) {
        if (send_result == ResponseSendResult::kNoBuffer &&
            ctx->response_send_retry_count < kMaxResponseNoBufferRetries) {
          ++ctx->response_send_retry_count;
          ++it;
          continue;
        }
        ++eval11_response_drop_total;
        if (eval11_drop_events < kMaxEval11ResponseSendEvents) {
          RecordEval11PollerEvent(
              "owner_poller_response_drop",
              "conn=" + std::to_string(conn->id) +
                  " corr=" + std::to_string(ctx->correlation_id) +
                  " reason=" + ResponseSendResultName(send_result) +
                  " retry_count=" +
                  std::to_string(ctx->response_send_retry_count));
          ++eval11_drop_events;
        }
        conn->closing = true;
      }
      if (send_result == ResponseSendResult::kOk) {
        ctx->response_send_retry_count = 0;
      }
      if (eval11_complete_events < 32) {
        RecordEval11PollerEvent(
            "owner_poller_complete",
            "corr=" + std::to_string(ctx->correlation_id) +
                " op=" + std::to_string(static_cast<int>(ctx->op)) +
                " status=" + status.ToString() +
                " send_result=" + ResponseSendResultName(send_result) +
                " outstanding=" + std::to_string(outstanding.size()));
        ++eval11_complete_events;
      }
      ++eval11_complete_total;
      if (ctx->latency_trace.sampled) {
        ctx->latency_trace.response_end_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      }
      RecordResponse(ctx, status);

      poller->db_->ReapOwnerRuntime(&ctx->ticket);
      if (conn != nullptr && buffer != nullptr && !conn->closing) {
        ROCKSDB_NAMESPACE::Status repost = conn->endpoint.RepostRecv(buffer);
        if (!repost.ok()) {
          conn->closing = true;
        }
      }
      ctx->transport_connection = nullptr;
      ctx->transport_buffer = nullptr;
      it = outstanding.erase(it);
      progress = true;
    }
    return progress;
  }

  bool HasOutstanding(Connection* conn) const {
    for (const auto& request : outstanding) {
      if (request != nullptr && request->transport_connection == conn) {
        return true;
      }
    }
    return admission.HasTransportConnection(conn);
  }

  void CleanupClosingConnections() {
    std::vector<int> to_close;
    for (const auto& entry : connections) {
      Connection* conn = entry.second.get();
      if (conn != nullptr && conn->closing && conn->pending_sends == 0 &&
          !HasOutstanding(conn)) {
        to_close.push_back(entry.first);
      }
    }
    for (int fd : to_close) {
      epoll_ctl(epoll_fd, EPOLL_CTL_DEL, fd, nullptr);
      connections.erase(fd);
    }
  }

  void Shutdown() {
    RecordEval11PollerSummary("shutdown");
    connections.clear();
    CloseFd(&listen_fd);
    CloseFd(&epoll_fd);
  }

  void RunLoop() {
    epoll_event events[kMaxEpollEvents];
    while (!poller->stop_.load(std::memory_order_acquire)) {
      bool progress = false;
      const int n = epoll_wait(epoll_fd, events, kMaxEpollEvents, 0);
      if (n > 0) {
        progress = true;
        for (int i = 0; i < n; ++i) {
          const int fd = events[i].data.fd;
          if (fd == listen_fd) {
            AcceptReady();
            continue;
          }
          auto it = connections.find(fd);
          if (it != connections.end()) {
            it->second->closing = true;
          }
        }
      } else if (n < 0 && errno != EINTR) {
        break;
      }

      if (PollRdmaCompletions()) {
        progress = true;
      }
      if (DrainAdmissionToStorage()) {
        progress = true;
      }
      if (replica_client != nullptr && replica_client->Poll(0) > 0) {
        progress = true;
      }
      if (SubmitPendingReplicaFanouts()) {
        progress = true;
      }
      if (poller->db_->PollOwnerRuntime(
              poller->options_.local_owner_id, 0) > 0) {
        progress = true;
      }
      if (CompleteOutstandingRequests()) {
        progress = true;
      }
      CleanupClosingConnections();
      if (!progress) {
        CpuRelax();
      }
    }
  }
};

NoFDBOwnerRdmaPoller::NoFDBOwnerRdmaPoller(
    const NoFDBOwnerRdmaPollerOptions& options,
    ROCKSDB_NAMESPACE::NoFDBImpl* db)
    : options_(options), db_(db), impl_(new Impl(this)) {}

NoFDBOwnerRdmaPoller::~NoFDBOwnerRdmaPoller() {
  Stop();
  Join();
  if (impl_ != nullptr) {
    impl_->Shutdown();
  }
}

ROCKSDB_NAMESPACE::Status NoFDBOwnerRdmaPoller::Start() {
  if (db_ == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB owner RDMA poller requires db");
  }
  if (options_.local_owner_count == 0 ||
      options_.local_owner_id >= options_.local_owner_count ||
      options_.route_owner_count == 0 ||
      options_.route_owner_id >= options_.route_owner_count) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB owner RDMA poller owner id/count");
  }
  if (!NoFDBNativeRdmaIsBuilt()) {
    return ROCKSDB_NAMESPACE::Status::NotSupported(
        "NoFDB native RDMA owner data backend is not built; enable "
        "NOFDB_WITH_NATIVE_RDMA on CloudLab");
  }
  ROCKSDB_NAMESPACE::Status status = impl_->OpenListenSocket();
  if (!status.ok()) {
    return status;
  }
  stop_.store(false, std::memory_order_release);
  thread_ = std::thread([this] { impl_->RunLoop(); });
  SetPollerThreadName(&thread_);
  status = SetPollerThreadAffinity(&thread_, options_.core_id,
                                   options_.require_affinity);
  if (!status.ok()) {
    Stop();
    Join();
    return status;
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

void NoFDBOwnerRdmaPoller::Stop() {
  stop_.store(true, std::memory_order_release);
}

void NoFDBOwnerRdmaPoller::Join() {
  if (thread_.joinable()) {
    thread_.join();
  }
  if (impl_ != nullptr) {
    impl_->RecordEval11PollerSummary("join");
  }
  FlushLatencyBreakdown();
}

void NoFDBOwnerRdmaPoller::FlushLatencyBreakdown() {
  if (impl_ != nullptr) {
    impl_->latency.Flush();
  }
}

}  // namespace nofdb_rpc
