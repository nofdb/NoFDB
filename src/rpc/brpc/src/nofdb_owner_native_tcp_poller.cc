#include "nofdb_owner_native_tcp_poller.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <pthread.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <cctype>
#include <cstring>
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

constexpr int kMaxEpollEvents = 64;

void CpuRelax() {
#if defined(__x86_64__) || defined(__i386__)
  __asm__ __volatile__("pause");
#else
  std::this_thread::yield();
#endif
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
          "NoFDB native TCP owner poller requires an explicit core id");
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
        "NoFDB native TCP owner poller affinity is only implemented on Linux");
  }
  return ROCKSDB_NAMESPACE::Status::OK();
#endif
}

void SetPollerThreadName(std::thread* thread) {
#if defined(__linux__)
  if (thread != nullptr && thread->joinable()) {
    pthread_setname_np(thread->native_handle(), "nof_owner_ntcp");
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

struct NoFDBOwnerNativeTcpPoller::Impl {
  struct Connection {
    uint64_t id = 0;
    NoFDBNativeTcpConnection tcp;
  };

  explicit Impl(NoFDBOwnerNativeTcpPoller* poller)
      : poller(poller),
        admission(NoFDBOwnerBatchAdmission::Options{
            poller->options_.max_staged_requests,
            poller->options_.max_staged_bytes}),
        latency(poller->options_.latency_breakdown,
                poller->options_.local_owner_id,
                poller->options_.route_owner_id, "tcp_native") {}

  NoFDBOwnerNativeTcpPoller* poller = nullptr;
  int listen_fd = -1;
  int epoll_fd = -1;
  uint64_t next_connection_id = 1;
  std::unordered_map<int, std::unique_ptr<Connection>> connections;
  NoFDBOwnerBatchAdmission admission;
  std::list<NoFDBOwnerRequestPtr> outstanding;
  std::unique_ptr<NoFDBHighPerformanceClient> replica_client;
  bool replica_client_connected = false;
  NoFDBFullRpcLatencyBreakdownCollector latency;

  ROCKSDB_NAMESPACE::Status OpenListenSocket() {
    listen_fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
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
          "invalid native TCP owner listen ip");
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
    return ROCKSDB_NAMESPACE::Status::OK();
  }

  void UpdateConnectionEvents(Connection* conn) {
    if (conn == nullptr || conn->tcp.fd() < 0) {
      return;
    }
    epoll_event ev;
    std::memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN | EPOLLRDHUP;
    if (conn->tcp.has_pending_output()) {
      ev.events |= EPOLLOUT;
    }
    ev.data.fd = conn->tcp.fd();
    epoll_ctl(epoll_fd, EPOLL_CTL_MOD, conn->tcp.fd(), &ev);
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
      ROCKSDB_NAMESPACE::Status status =
          conn->tcp.InitAccepted(fd, poller->options_.tcp);
      if (!status.ok()) {
        std::cerr << "NoFDB native TCP owner accept failed: "
                  << status.ToString() << std::endl;
        continue;
      }
      epoll_event ev;
      std::memset(&ev, 0, sizeof(ev));
      ev.events = EPOLLIN | EPOLLRDHUP;
      ev.data.fd = conn->tcp.fd();
      if (epoll_ctl(epoll_fd, EPOLL_CTL_ADD, conn->tcp.fd(), &ev) != 0) {
        std::cerr << "NoFDB native TCP epoll add fd failed: "
                  << std::strerror(errno) << std::endl;
        continue;
      }
      connections.emplace(conn->tcp.fd(), std::move(conn));
    }
  }

  bool SendNativeResponse(Connection* conn, uint64_t correlation_id,
                          const ROCKSDB_NAMESPACE::Status& status,
                          const ROCKSDB_NAMESPACE::Slice& value,
                          uint64_t server_receive_ns,
                          uint64_t server_reply_ns) {
    if (conn == nullptr || conn->tcp.closing()) {
      return false;
    }
    const std::string status_text =
        status.ok() ? std::string() : status.ToString();
    std::string* response = nullptr;
    ROCKSDB_NAMESPACE::Status encode_status =
        conn->tcp.PrepareOutputFrame(kNoFDBNativeResponseHeaderSize +
                                         value.size() + status_text.size(),
                                     &response);
    if (!encode_status.ok()) {
      conn->tcp.MarkClosing();
      return false;
    }
    size_t encoded = 0;
    encode_status = EncodeNoFDBNativeResponseToBuffer(
        correlation_id, status, value, &(*response)[0], response->size(),
        &encoded, server_receive_ns, server_reply_ns);
    if (!encode_status.ok()) {
      conn->tcp.AbortOutputFrame(response);
      conn->tcp.MarkClosing();
      return false;
    }
    conn->tcp.CommitOutputFrame(response, encoded);
    ROCKSDB_NAMESPACE::Status io_status;
    conn->tcp.DrainWrite(&io_status);
    if (!io_status.ok()) {
      conn->tcp.MarkClosing();
      return false;
    }
    UpdateConnectionEvents(conn);
    return true;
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

  void StageOrReject(NoFDBOwnerRequestPtr ctx, Connection* conn) {
    if (!ctx) {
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
      SendNativeResponse(conn, ctx->correlation_id, status,
                         ROCKSDB_NAMESPACE::Slice(),
                         ctx->latency_trace.ingress_epoch_ns,
                         ctx->latency_trace.response_epoch_ns);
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
            "unsupported NoFDB native TCP operation");
        break;
    }
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.submit_end_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    if (status.ok()) {
      ctx->rpc_replication_required =
          RpcReplicationEnabled() && !ctx->rpc_replica_forwarded &&
          IsWriteLike(*ctx);
      ctx->rpc_replication_fanout_complete =
          !ctx->rpc_replication_required;
      return NoFDBOwnerSubmitResult::kSubmitted;
    }
    if (status.IsBusy()) {
      return NoFDBOwnerSubmitResult::kRetryLater;
    }
    auto* conn = static_cast<Connection*>(ctx->transport_connection);
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.complete_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      ctx->latency_trace.response_begin_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      ctx->latency_trace.response_epoch_ns =
          NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
    }
    SendNativeResponse(conn, ctx->correlation_id, status,
                       ROCKSDB_NAMESPACE::Slice(),
                       ctx->latency_trace.ingress_epoch_ns,
                       ctx->latency_trace.response_epoch_ns);
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.response_end_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    RecordResponse(ctx, status);
    ctx->transport_connection = nullptr;
    return NoFDBOwnerSubmitResult::kCompletedWithError;
  }

  bool DrainAdmissionToStorage() {
    return admission.DrainToStorage(
        [this](NoFDBOwnerRequestContext* request) {
          return TrySubmit(request);
        },
        &outstanding);
  }

  void RejectNativeRequest(Connection* conn, uint64_t correlation_id,
                           const ROCKSDB_NAMESPACE::Status& status,
                           uint64_t server_receive_ns) {
    const uint64_t server_reply_ns =
        latency.enabled() ? NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs()
                          : 0;
    SendNativeResponse(conn, correlation_id, status,
                       ROCKSDB_NAMESPACE::Slice(), server_receive_ns,
                       server_reply_ns);
  }

  ROCKSDB_NAMESPACE::Status HandleControlCommand(
      const std::string& command, std::string* response) {
    if (response != nullptr) {
      response->clear();
    }
    if (command == "CLEAR_READ_CACHE" ||
        command == "CLEAR_READ_CACHE_AND_RESET_STATS") {
      poller->db_->ClearReadKVCacheForOwner(poller->options_.local_owner_id,
                                            true);
      return ROCKSDB_NAMESPACE::Status::OK();
    }
    if (command == "SNAPSHOT_READ_CACHE_STATS") {
      if (response != nullptr) {
        *response = FormatReadCacheStatsRow(
            poller->options_.local_owner_id,
            poller->db_->GetReadKVCacheStatsForOwner(
                poller->options_.local_owner_id));
      }
      return ROCKSDB_NAMESPACE::Status::OK();
    }
    if (command == "SNAPSHOT_WAL_BUFFER_STATS") {
      if (response != nullptr) {
        *response = FormatWALBufferStatsRow(
            poller->options_.local_owner_id,
            poller->db_->GetWALBufferStatsForOwner(
                poller->options_.local_owner_id));
      }
      return ROCKSDB_NAMESPACE::Status::OK();
    }
    if (command.find("SET_READ_CACHE_ENABLED=") == 0) {
      bool enabled = false;
      if (!ParseControlBoolValue(command, &enabled)) {
        return ROCKSDB_NAMESPACE::Status::InvalidArgument(
            "invalid SET_READ_CACHE_ENABLED value");
      }
      poller->db_->SetReadKVCacheRuntimeEnabled(enabled);
      return ROCKSDB_NAMESPACE::Status::OK();
    }
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "unsupported NoFDB native control command: " + command);
  }

  void HandleControlRequest(Connection* conn,
                            const NoFDBNativeRequestView& request,
                            uint64_t request_start_epoch_ns) {
    std::string response;
    ROCKSDB_NAMESPACE::Status status = HandleControlCommand(
        std::string(request.key.data(), request.key.size()), &response);
    const uint64_t server_reply_ns =
        latency.enabled() ? NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs()
                          : 0;
    SendNativeResponse(conn, request.correlation_id, status,
                       ROCKSDB_NAMESPACE::Slice(response),
                       request_start_epoch_ns, server_reply_ns);
  }

  void HandleDecodedRequest(Connection* conn,
                            const NoFDBNativeRequestView& request,
                            uint64_t request_start_ns,
                            uint64_t request_start_epoch_ns) {
    if (conn == nullptr) {
      return;
    }
    if (request.op == kNoFDBNativeControl) {
      HandleControlRequest(conn, request, request_start_epoch_ns);
      return;
    }
    const uint32_t owner = static_cast<uint32_t>(
        StableNoFDBOwnerHashBytes(request.key.data(), request.key.size()) %
        poller->options_.route_owner_count);
    if (request.rpc_replica_forwarded && !RpcReplicationEnabled()) {
      RejectNativeRequest(conn, request.correlation_id,
                          ROCKSDB_NAMESPACE::Status::InvalidArgument(
                              "forwarded replica request requires "
                              "rpc_replication mode"),
                          request_start_epoch_ns);
      return;
    }
    if (!request.rpc_replica_forwarded &&
        owner != poller->options_.route_owner_id) {
      RejectNativeRequest(conn, request.correlation_id,
                          ROCKSDB_NAMESPACE::Status::InvalidArgument(
                              "NoFDB owner route mismatch"),
                          request_start_epoch_ns);
      return;
    }

    NoFDBOwnerRequestPtr ctx(new NoFDBOwnerRequestContext);
    ctx->fd = conn->tcp.fd();
    ctx->connection_id = conn->id;
    ctx->correlation_id = static_cast<int64_t>(request.correlation_id);
    ctx->op = ToDbOp(request.op);
    ctx->rpc_replica_forwarded = request.rpc_replica_forwarded;
    if (request.op == kNoFDBNativePut) {
      ctx->SetOwnedKeyValue(
          std::string(request.key.data(), request.key.size()),
          std::string(request.value.data(), request.value.size()));
    } else {
      ctx->SetOwnedKeyOnly(
          std::string(request.key.data(), request.key.size()));
    }
    ctx->transport_connection = conn;
    ctx->transport_buffer = nullptr;
    latency.MaybeStartTrace(&ctx->latency_trace, ctx->key,
                            request.trace_id);
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.ingress_epoch_ns = request_start_epoch_ns;
      ctx->latency_trace.ingress_ns = request_start_ns;
      ctx->latency_trace.request_done_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    StageOrReject(std::move(ctx), conn);
  }

  bool ParseConnectionFrames(Connection* conn) {
    if (conn == nullptr) {
      return false;
    }
    bool progress = false;
    for (;;) {
      if (conn->tcp.input_size() == 0) {
        break;
      }
      NoFDBNativeRequestView request;
      size_t consumed = 0;
      std::string error;
      const NoFDBNativeDecodeResult result = TryDecodeNoFDBNativeRequest(
          conn->tcp.input_data(), conn->tcp.input_size(),
          poller->options_.max_body_size, &request, &consumed, &error);
      if (result == NoFDBNativeDecodeResult::kNeedMore) {
        break;
      }
      uint64_t request_start_ns = 0;
      uint64_t request_start_epoch_ns = 0;
      if (latency.enabled()) {
        request_start_ns = NoFDBFullRpcLatencyBreakdownCollector::NowNs();
        request_start_epoch_ns =
            NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
      }
      if (result == NoFDBNativeDecodeResult::kProtocolError) {
        RejectNativeRequest(conn, request.correlation_id,
                            ROCKSDB_NAMESPACE::Status::InvalidArgument(error),
                            request_start_epoch_ns);
        conn->tcp.MarkClosing();
        break;
      }
      HandleDecodedRequest(conn, request, request_start_ns,
                           request_start_epoch_ns);
      conn->tcp.ConsumeInput(consumed);
      progress = true;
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
      if (conn != nullptr && !conn->tcp.closing() &&
          !SendNativeResponse(conn, ctx->correlation_id, status, value,
                              ctx->latency_trace.ingress_epoch_ns,
                              ctx->latency_trace.response_epoch_ns)) {
        ++it;
        continue;
      }
      if (ctx->latency_trace.sampled) {
        ctx->latency_trace.response_end_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      }
      RecordResponse(ctx, status);
      poller->db_->ReapOwnerRuntime(&ctx->ticket);
      ctx->transport_connection = nullptr;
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
      if (conn != nullptr && conn->tcp.closing() &&
          !conn->tcp.has_pending_output() && !HasOutstanding(conn)) {
        to_close.push_back(entry.first);
      }
    }
    for (int fd : to_close) {
      epoll_ctl(epoll_fd, EPOLL_CTL_DEL, fd, nullptr);
      connections.erase(fd);
    }
  }

  void Shutdown() {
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
          if (it == connections.end()) {
            continue;
          }
          Connection* conn = it->second.get();
          const uint32_t ev = events[i].events;
          if ((ev & (EPOLLERR | EPOLLHUP | EPOLLRDHUP)) != 0) {
            conn->tcp.MarkClosing();
          }
          ROCKSDB_NAMESPACE::Status io_status;
          if ((ev & EPOLLIN) != 0) {
            if (conn->tcp.DrainRead(&io_status)) {
              progress = true;
            }
            if (!io_status.ok()) {
              conn->tcp.MarkClosing();
            } else if (ParseConnectionFrames(conn)) {
              progress = true;
            }
          }
          if ((ev & EPOLLOUT) != 0) {
            if (conn->tcp.DrainWrite(&io_status)) {
              progress = true;
            }
            if (!io_status.ok()) {
              conn->tcp.MarkClosing();
            }
          }
          UpdateConnectionEvents(conn);
        }
      } else if (n < 0 && errno != EINTR) {
        break;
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

NoFDBOwnerNativeTcpPoller::NoFDBOwnerNativeTcpPoller(
    const NoFDBOwnerNativeTcpPollerOptions& options,
    ROCKSDB_NAMESPACE::NoFDBImpl* db)
    : options_(options), db_(db), impl_(new Impl(this)) {}

NoFDBOwnerNativeTcpPoller::~NoFDBOwnerNativeTcpPoller() {
  Stop();
  Join();
  if (impl_ != nullptr) {
    impl_->Shutdown();
  }
}

ROCKSDB_NAMESPACE::Status NoFDBOwnerNativeTcpPoller::Start() {
  if (db_ == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB native TCP owner poller requires db");
  }
  if (options_.local_owner_count == 0 ||
      options_.local_owner_id >= options_.local_owner_count ||
      options_.route_owner_count == 0 ||
      options_.route_owner_id >= options_.route_owner_count) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB native TCP owner poller owner id/count");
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

void NoFDBOwnerNativeTcpPoller::Stop() {
  stop_.store(true, std::memory_order_release);
}

void NoFDBOwnerNativeTcpPoller::Join() {
  if (thread_.joinable()) {
    thread_.join();
  }
  FlushLatencyBreakdown();
}

void NoFDBOwnerNativeTcpPoller::FlushLatencyBreakdown() {
  if (impl_ != nullptr) {
    impl_->latency.Flush();
  }
}

}  // namespace nofdb_rpc
