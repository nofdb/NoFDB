#include "nofdb_owner_socket_poller.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <sched.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <cstring>
#include <deque>
#include <list>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

#include "db/nofdb/nofdb_impl.h"
#include "nofdb_baidu_std_minimal_codec.h"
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

ssize_t SendNoSignal(int fd, const char* data, size_t size) {
#if defined(MSG_NOSIGNAL)
  return send(fd, data, size, MSG_NOSIGNAL);
#else
  return send(fd, data, size, 0);
#endif
}

ROCKSDB_NAMESPACE::Status SetSocketIntOption(int fd, int level, int optname,
                                             int value,
                                             const char* description) {
  if (value <= 0) {
    return ROCKSDB_NAMESPACE::Status::OK();
  }
  if (setsockopt(fd, level, optname, &value, sizeof(value)) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError(description, std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status TuneTcpSocket(
    int fd, const NoFDBOwnerSocketPollerOptions& options, bool accepted_fd) {
  ROCKSDB_NAMESPACE::Status status = SetSocketIntOption(
      fd, SOL_SOCKET, SO_RCVBUF, options.socket_rcvbuf_bytes, "SO_RCVBUF");
  if (!status.ok()) {
    return status;
  }
  status = SetSocketIntOption(fd, SOL_SOCKET, SO_SNDBUF,
                              options.socket_sndbuf_bytes, "SO_SNDBUF");
  if (!status.ok()) {
    return status;
  }
  if (accepted_fd && options.tcp_nodelay) {
    int enabled = 1;
    if (setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &enabled,
                   sizeof(enabled)) != 0) {
      return ROCKSDB_NAMESPACE::Status::IOError("TCP_NODELAY",
                                               std::strerror(errno));
    }
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status SetPollerThreadAffinity(
    std::thread* thread, int core_id, bool require_affinity) {
  if (core_id < 0) {
    if (require_affinity) {
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "NoFDB owner poller requires an explicit core id");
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
        "NoFDB owner poller affinity is only implemented on Linux");
  }
  return ROCKSDB_NAMESPACE::Status::OK();
#endif
}

void SetPollerThreadName(std::thread* thread) {
#if defined(__linux__)
  if (thread != nullptr && thread->joinable()) {
    pthread_setname_np(thread->native_handle(), "nof_owner_tcp");
  }
#else
  (void)thread;
#endif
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

}  // namespace

struct NoFDBOwnerSocketPoller::Impl {
  struct Connection {
    int fd = -1;
    uint64_t id = 0;
    std::vector<char> input;
    size_t input_offset = 0;
    std::deque<std::string> output;
    size_t output_offset = 0;
    bool closing = false;
  };

  explicit Impl(NoFDBOwnerSocketPoller* poller)
      : poller(poller),
        admission(NoFDBOwnerBatchAdmission::Options{
            poller->options_.max_staged_requests,
            poller->options_.max_staged_bytes}),
        latency(poller->options_.latency_breakdown,
                poller->options_.local_owner_id,
                poller->options_.route_owner_id, "tcp") {}

  NoFDBOwnerSocketPoller* poller = nullptr;
  int listen_fd = -1;
  int epoll_fd = -1;
  uint64_t next_connection_id = 1;
  std::unordered_map<int, std::unique_ptr<Connection>> connections;
  NoFDBOwnerBatchAdmission admission;
  std::list<NoFDBOwnerRequestPtr> outstanding;
  NoFDBFullRpcLatencyBreakdownCollector latency;

  ROCKSDB_NAMESPACE::Status OpenListenSocket() {
    listen_fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
    if (listen_fd < 0) {
      return ROCKSDB_NAMESPACE::Status::IOError("socket failed",
                                               std::strerror(errno));
    }

    int reuse = 1;
    setsockopt(listen_fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    ROCKSDB_NAMESPACE::Status status =
        TuneTcpSocket(listen_fd, poller->options_, false);
    if (!status.ok()) {
      CloseFd(&listen_fd);
      return status;
    }

    sockaddr_in addr;
    std::memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(poller->options_.port);
    if (inet_pton(AF_INET, poller->options_.listen_ip.c_str(),
                  &addr.sin_addr) != 1) {
      CloseFd(&listen_fd);
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "invalid owner poller listen ip");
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

  void CloseConnection(int fd) {
    auto it = connections.find(fd);
    if (it == connections.end()) {
      return;
    }
    epoll_ctl(epoll_fd, EPOLL_CTL_DEL, fd, nullptr);
    close(fd);
    connections.erase(it);
  }

  void UpdateConnectionEvents(Connection* conn) {
    if (conn == nullptr) {
      return;
    }
    epoll_event ev;
    std::memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN | EPOLLRDHUP;
    if (!conn->output.empty()) {
      ev.events |= EPOLLOUT;
    }
    ev.data.fd = conn->fd;
    epoll_ctl(epoll_fd, EPOLL_CTL_MOD, conn->fd, &ev);
  }

  void AcceptReady() {
    for (;;) {
      sockaddr_in peer;
      socklen_t peer_len = sizeof(peer);
      const int fd = accept4(listen_fd, reinterpret_cast<sockaddr*>(&peer),
                             &peer_len, SOCK_NONBLOCK | SOCK_CLOEXEC);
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
      conn->fd = fd;
      conn->id = next_connection_id++;
      conn->input.reserve(64 * 1024);
      ROCKSDB_NAMESPACE::Status status =
          TuneTcpSocket(fd, poller->options_, true);
      if (!status.ok()) {
        close(fd);
        continue;
      }

      epoll_event ev;
      std::memset(&ev, 0, sizeof(ev));
      ev.events = EPOLLIN | EPOLLRDHUP;
      ev.data.fd = fd;
      if (epoll_ctl(epoll_fd, EPOLL_CTL_ADD, fd, &ev) != 0) {
        close(fd);
        continue;
      }
      connections.emplace(fd, std::move(conn));
    }
  }

  void AppendResponse(int fd, uint64_t connection_id, std::string response) {
    auto it = connections.find(fd);
    if (it == connections.end() || it->second->id != connection_id) {
      return;
    }
    Connection* conn = it->second.get();
    conn->output.push_back(std::move(response));
    DrainWrite(conn);
    UpdateConnectionEvents(conn);
  }

  void AppendAppStatusResponse(NoFDBOwnerRequestContext& ctx,
                               const ROCKSDB_NAMESPACE::Status& status) {
    nofdb::DBReply reply;
    if (status.ok() || (ctx.op == nofdb::GET && status.IsNotFound())) {
      reply.set_ok(true);
      if (ctx.op == nofdb::GET && status.ok()) {
        reply.set_value(ctx.read_value);
      }
    } else {
      reply.set_ok(false);
      reply.set_status(status.ToString());
    }
    if (ctx.latency_trace.sampled) {
      ctx.latency_trace.response_begin_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      ctx.latency_trace.response_epoch_ns =
          NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
      reply.set_rpc_receive_time(ctx.latency_trace.ingress_epoch_ns);
      reply.set_rpc_reply_time(ctx.latency_trace.response_epoch_ns);
    }
    AppendResponse(ctx.fd, ctx.connection_id,
                   EncodeNoFDBDBReply(ctx.correlation_id, reply));
    if (ctx.latency_trace.sampled) {
      ctx.latency_trace.response_end_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    latency.RecordComplete(ctx.latency_trace, ctx.correlation_id, ctx.op,
                           ctx.key, ctx.value, status);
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
            "unsupported NoFDB operation");
        break;
    }
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.submit_end_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    if (status.ok()) {
      return NoFDBOwnerSubmitResult::kSubmitted;
    }
    if (status.IsBusy()) {
      return NoFDBOwnerSubmitResult::kRetryLater;
    }
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.complete_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    AppendAppStatusResponse(*ctx, status);
    return NoFDBOwnerSubmitResult::kCompletedWithError;
  }

  void StageOrReject(NoFDBOwnerRequestPtr ctx) {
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
      nofdb::DBReply reply;
      reply.set_ok(false);
      reply.set_status(status.ToString());
      if (ctx->latency_trace.sampled) {
        ctx->latency_trace.complete_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
        ctx->latency_trace.response_begin_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
        ctx->latency_trace.response_epoch_ns =
            NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
        reply.set_rpc_receive_time(ctx->latency_trace.ingress_epoch_ns);
        reply.set_rpc_reply_time(ctx->latency_trace.response_epoch_ns);
      }
      AppendResponse(ctx->fd, ctx->connection_id,
                     EncodeNoFDBDBReply(ctx->correlation_id, reply));
      if (ctx->latency_trace.sampled) {
        ctx->latency_trace.response_end_ns =
            NoFDBFullRpcLatencyBreakdownCollector::NowNs();
      }
      latency.RecordComplete(ctx->latency_trace, ctx->correlation_id, ctx->op,
                             ctx->key, ctx->value, status);
      return;
    }
    admission.Enqueue(std::move(ctx));
  }

  bool DrainAdmissionToStorage() {
    return admission.DrainToStorage(
        [this](NoFDBOwnerRequestContext* request) {
          return TrySubmit(request);
        },
        &outstanding);
  }

  void HandleDecodedRequest(Connection* conn,
                            const NoFDBBaiduStdRequestContext& decoded,
                            uint64_t request_start_ns,
                            uint64_t request_start_epoch_ns) {
    if (conn == nullptr) {
      return;
    }
    const std::string& key = decoded.request.key();
    const uint32_t owner =
        static_cast<uint32_t>(StableNoFDBOwnerHash(key) %
                              poller->options_.route_owner_count);
    if (owner != poller->options_.route_owner_id) {
      nofdb::DBReply reply;
      reply.set_ok(false);
      reply.set_status("NoFDB owner route mismatch");
      if (latency.enabled()) {
        reply.set_rpc_receive_time(request_start_epoch_ns);
        reply.set_rpc_reply_time(
            NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs());
      }
      AppendResponse(conn->fd, conn->id,
                     EncodeNoFDBDBReply(decoded.correlation_id, reply));
      return;
    }

    NoFDBOwnerRequestPtr ctx(new NoFDBOwnerRequestContext);
    ctx->fd = conn->fd;
    ctx->connection_id = conn->id;
    ctx->correlation_id = decoded.correlation_id;
    ctx->op = decoded.request.type();
    if (decoded.request.has_value()) {
      ctx->SetOwnedKeyValue(decoded.request.key(), decoded.request.value());
    } else {
      ctx->SetOwnedKeyOnly(decoded.request.key());
    }
    const uint64_t request_trace_id =
        decoded.request.has_nofdb_trace_id()
            ? decoded.request.nofdb_trace_id()
            : 0;
    latency.MaybeStartTrace(&ctx->latency_trace, ctx->key,
                            request_trace_id);
    if (ctx->latency_trace.sampled) {
      ctx->latency_trace.ingress_epoch_ns = request_start_epoch_ns;
      ctx->latency_trace.ingress_ns = request_start_ns;
      ctx->latency_trace.request_done_ns =
          NoFDBFullRpcLatencyBreakdownCollector::NowNs();
    }
    StageOrReject(std::move(ctx));
  }

  void ParseConnectionFrames(Connection* conn) {
    if (conn == nullptr) {
      return;
    }
    for (;;) {
      const char* data = conn->input.data() + conn->input_offset;
      const size_t size = conn->input.size() - conn->input_offset;
      NoFDBBaiduStdFrame frame;
      size_t consumed = 0;
      std::string error;
      const NoFDBBaiduStdDecodeResult result = TryDecodeBaiduStdFrame(
          data, size, poller->options_.max_body_size, &frame, &consumed,
          &error);
      if (result == NoFDBBaiduStdDecodeResult::kNeedMore) {
        break;
      }
      if (result == NoFDBBaiduStdDecodeResult::kProtocolError) {
        conn->closing = true;
        break;
      }

      uint64_t request_start_ns = 0;
      uint64_t request_start_epoch_ns = 0;
      if (latency.enabled()) {
        request_start_ns = NoFDBFullRpcLatencyBreakdownCollector::NowNs();
        request_start_epoch_ns =
            NoFDBFullRpcLatencyBreakdownCollector::SystemNowNs();
      }
      NoFDBBaiduStdRequestContext decoded;
      if (!DecodeNoFDBDBRequest(frame, &decoded, &error)) {
        const int64_t correlation_id =
            frame.meta.has_correlation_id() ? frame.meta.correlation_id() : 0;
        conn->output.push_back(
            EncodeNoFDBBaiduStdError(correlation_id, 1002, error));
      } else {
        HandleDecodedRequest(conn, decoded, request_start_ns,
                             request_start_epoch_ns);
      }
      conn->input_offset += consumed;
    }

    if (conn->input_offset > 0 &&
        (conn->input_offset == conn->input.size() ||
         conn->input_offset > conn->input.size() / 2)) {
      conn->input.erase(conn->input.begin(),
                        conn->input.begin() + conn->input_offset);
      conn->input_offset = 0;
    }
  }

  void DrainRead(Connection* conn) {
    if (conn == nullptr) {
      return;
    }
    char buf[64 * 1024];
    for (;;) {
      const ssize_t n = read(conn->fd, buf, sizeof(buf));
      if (n > 0) {
        conn->input.insert(conn->input.end(), buf, buf + n);
        continue;
      }
      if (n == 0) {
        conn->closing = true;
        return;
      }
      if (errno == EAGAIN || errno == EWOULDBLOCK) {
        ParseConnectionFrames(conn);
        return;
      }
      if (errno == EINTR) {
        continue;
      }
      conn->closing = true;
      return;
    }
  }

  void DrainWrite(Connection* conn) {
    if (conn == nullptr) {
      return;
    }
    while (!conn->output.empty()) {
      std::string& front = conn->output.front();
      const char* data = front.data() + conn->output_offset;
      const size_t size = front.size() - conn->output_offset;
      const ssize_t n = SendNoSignal(conn->fd, data, size);
      if (n > 0) {
        conn->output_offset += static_cast<size_t>(n);
        if (conn->output_offset == front.size()) {
          conn->output.pop_front();
          conn->output_offset = 0;
        }
        continue;
      }
      if (n < 0 && errno == EINTR) {
        continue;
      }
      if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
        return;
      }
      conn->closing = true;
      return;
    }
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
      }
      AppendAppStatusResponse(*ctx, status);
      poller->db_->ReapOwnerRuntime(&ctx->ticket);
      it = outstanding.erase(it);
      progress = true;
    }
    return progress;
  }

  void CleanupClosingConnections() {
    std::vector<int> to_close;
    for (const auto& entry : connections) {
      const Connection* conn = entry.second.get();
      if (conn->closing && conn->output.empty()) {
        to_close.push_back(entry.first);
      }
    }
    for (int fd : to_close) {
      CloseConnection(fd);
    }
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
            conn->closing = true;
          }
          if ((ev & EPOLLIN) != 0) {
            DrainRead(conn);
          }
          if ((ev & EPOLLOUT) != 0) {
            DrainWrite(conn);
          }
          UpdateConnectionEvents(conn);
        }
      } else if (n < 0 && errno != EINTR) {
        break;
      }

      if (DrainAdmissionToStorage()) {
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

NoFDBOwnerSocketPoller::NoFDBOwnerSocketPoller(
    const NoFDBOwnerSocketPollerOptions& options,
    ROCKSDB_NAMESPACE::NoFDBImpl* db)
    : options_(options), db_(db), impl_(new Impl(this)) {}

NoFDBOwnerSocketPoller::~NoFDBOwnerSocketPoller() {
  Stop();
  Join();
  if (impl_ != nullptr) {
    for (auto& entry : impl_->connections) {
      int fd = entry.first;
      CloseFd(&fd);
    }
    CloseFd(&impl_->listen_fd);
    CloseFd(&impl_->epoll_fd);
  }
}

ROCKSDB_NAMESPACE::Status NoFDBOwnerSocketPoller::Start() {
  if (db_ == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB owner socket poller requires db");
  }
  if (options_.local_owner_count == 0 ||
      options_.local_owner_id >= options_.local_owner_count ||
      options_.route_owner_count == 0 ||
      options_.route_owner_id >= options_.route_owner_count) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB owner socket poller owner id/count");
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

void NoFDBOwnerSocketPoller::Stop() {
  stop_.store(true, std::memory_order_release);
}

void NoFDBOwnerSocketPoller::Join() {
  if (thread_.joinable()) {
    thread_.join();
  }
  FlushLatencyBreakdown();
}

void NoFDBOwnerSocketPoller::FlushLatencyBreakdown() {
  if (impl_ != nullptr) {
    impl_->latency.Flush();
  }
}

}  // namespace nofdb_rpc
