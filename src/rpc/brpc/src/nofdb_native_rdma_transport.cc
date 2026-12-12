#include "nofdb_native_rdma_transport.h"

#include <cstring>
#include <utility>

#include "rocksdb/status.h"

#include <unistd.h>

#if defined(NOFDB_WITH_NATIVE_RDMA) && NOFDB_WITH_NATIVE_RDMA

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <algorithm>
#include <cstdlib>
#include <deque>

#include <infiniband/verbs.h>

#endif

namespace nofdb_rpc {

bool NoFDBNativeRdmaIsBuilt() {
#if defined(NOFDB_WITH_NATIVE_RDMA) && NOFDB_WITH_NATIVE_RDMA
  return true;
#else
  return false;
#endif
}

namespace {

ROCKSDB_NAMESPACE::Status RdmaNotSupported() {
  return ROCKSDB_NAMESPACE::Status::NotSupported(
      "NoFDB native RDMA transport is not built; enable "
      "NOFDB_WITH_NATIVE_RDMA on CloudLab");
}

}  // namespace

class NoFDBNativeRdmaEndpoint::Impl {
 public:
  ROCKSDB_NAMESPACE::Status InitServerAccepted(
      int accepted_fd, const NoFDBNativeRdmaOptions& options);
  ROCKSDB_NAMESPACE::Status InitClientConnected(
      const std::string& host, uint16_t port,
      const NoFDBNativeRdmaOptions& options);
  void Shutdown();
  NoFDBNativeRdmaBuffer* AcquireSendBuffer();
  void ReleaseSendBuffer(NoFDBNativeRdmaBuffer* buffer);
  ROCKSDB_NAMESPACE::Status PostSend(NoFDBNativeRdmaBuffer* buffer,
                                     uint32_t size);
  ROCKSDB_NAMESPACE::Status RepostRecv(NoFDBNativeRdmaBuffer* buffer);
  uint32_t Poll(std::vector<NoFDBNativeRdmaCompletion>* completions,
                uint32_t budget);
  bool ok() const { return initialized_; }
  int control_fd() const { return control_fd_; }

 private:
  bool initialized_ = false;
  int control_fd_ = -1;
  NoFDBNativeRdmaOptions options_;

#if defined(NOFDB_WITH_NATIVE_RDMA) && NOFDB_WITH_NATIVE_RDMA
  struct __attribute__((packed)) WireHandshake {
    char magic[4];
    uint16_t version;
    uint16_t role;
    uint32_t qp_num;
    uint32_t psn;
    uint16_t lid;
    uint8_t ib_port;
    uint8_t gid_index;
    uint8_t mtu;
    uint8_t reserved[3];
    uint32_t recv_buffer_size;
    uint32_t recv_queue_depth;
    uint8_t gid[16];
  };

  struct Pool {
    void* memory = nullptr;
    size_t bytes = 0;
    ibv_mr* mr = nullptr;
    std::vector<NoFDBNativeRdmaBuffer> buffers;
    std::deque<uint32_t> free_indices;
  };

  static constexpr uint16_t kHandshakeVersion = 1;
  static constexpr uint16_t kRoleClient = 1;
  static constexpr uint16_t kRoleServer = 2;
  static constexpr char kHandshakeMagic[4] = {'N', 'F', 'R', 'H'};

  ibv_context* context_ = nullptr;
  ibv_pd* pd_ = nullptr;
  ibv_cq* cq_ = nullptr;
  ibv_qp* qp_ = nullptr;
  ibv_port_attr port_attr_;
  ibv_gid gid_;
  uint8_t gid_index_ = 0;
  uint32_t local_psn_ = 0;
  Pool send_pool_;
  Pool recv_pool_;
  std::vector<ibv_wc> wc_batch_;

  ROCKSDB_NAMESPACE::Status InitCommon(const NoFDBNativeRdmaOptions& options);
  ROCKSDB_NAMESPACE::Status AllocatePool(Pool* pool,
                                         NoFDBNativeRdmaBuffer::Kind kind,
                                         uint32_t count);
  void DestroyPool(Pool* pool);
  ROCKSDB_NAMESPACE::Status ModifyQpToInit();
  ROCKSDB_NAMESPACE::Status ModifyQpToRtr(const WireHandshake& remote);
  ROCKSDB_NAMESPACE::Status ModifyQpToRts();
  ROCKSDB_NAMESPACE::Status ExchangeHandshake(bool server);
  ROCKSDB_NAMESPACE::Status PostInitialRecvs();
  ROCKSDB_NAMESPACE::Status SendAll(const void* data, size_t size);
  ROCKSDB_NAMESPACE::Status RecvAll(void* data, size_t size);
  ROCKSDB_NAMESPACE::Status ConnectTcp(const std::string& host, uint16_t port);
  WireHandshake BuildHandshake(uint16_t role) const;
  ROCKSDB_NAMESPACE::Status ValidateRemoteHandshake(
      const WireHandshake& remote, uint16_t expected_role) const;
#endif
};

NoFDBNativeRdmaEndpoint::NoFDBNativeRdmaEndpoint()
    : impl_(new Impl()) {}

NoFDBNativeRdmaEndpoint::~NoFDBNativeRdmaEndpoint() { Shutdown(); }

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::InitServerAccepted(
    int accepted_fd, const NoFDBNativeRdmaOptions& options) {
  return impl_->InitServerAccepted(accepted_fd, options);
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::InitClientConnected(
    const std::string& host, uint16_t port,
    const NoFDBNativeRdmaOptions& options) {
  return impl_->InitClientConnected(host, port, options);
}

void NoFDBNativeRdmaEndpoint::Shutdown() { impl_->Shutdown(); }

NoFDBNativeRdmaBuffer* NoFDBNativeRdmaEndpoint::AcquireSendBuffer() {
  return impl_->AcquireSendBuffer();
}

void NoFDBNativeRdmaEndpoint::ReleaseSendBuffer(
    NoFDBNativeRdmaBuffer* buffer) {
  impl_->ReleaseSendBuffer(buffer);
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::PostSend(
    NoFDBNativeRdmaBuffer* buffer, uint32_t size) {
  return impl_->PostSend(buffer, size);
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::RepostRecv(
    NoFDBNativeRdmaBuffer* buffer) {
  return impl_->RepostRecv(buffer);
}

uint32_t NoFDBNativeRdmaEndpoint::Poll(
    std::vector<NoFDBNativeRdmaCompletion>* completions, uint32_t budget) {
  return impl_->Poll(completions, budget);
}

bool NoFDBNativeRdmaEndpoint::ok() const { return impl_->ok(); }

int NoFDBNativeRdmaEndpoint::control_fd() const {
  return impl_->control_fd();
}

#if defined(NOFDB_WITH_NATIVE_RDMA) && NOFDB_WITH_NATIVE_RDMA

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::InitCommon(
    const NoFDBNativeRdmaOptions& options) {
  options_ = options;
  if (options_.buffer_size == 0 || options_.send_buffer_count == 0 ||
      options_.recv_buffer_count == 0 || options_.send_queue_depth == 0 ||
      options_.recv_queue_depth == 0 || options_.cq_depth == 0) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB native RDMA options");
  }

  int device_count = 0;
  ibv_device** devices = ibv_get_device_list(&device_count);
  if (devices == nullptr || device_count == 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("no RDMA devices found");
  }
  ibv_device* selected = nullptr;
  for (int i = 0; i < device_count; ++i) {
    const char* name = ibv_get_device_name(devices[i]);
    if (options_.device_name.empty() ||
        (name != nullptr && options_.device_name == name)) {
      selected = devices[i];
      break;
    }
  }
  if (selected == nullptr) {
    ibv_free_device_list(devices);
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "requested RDMA device not found");
  }
  context_ = ibv_open_device(selected);
  ibv_free_device_list(devices);
  if (context_ == nullptr) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_open_device failed",
                                             std::strerror(errno));
  }

  pd_ = ibv_alloc_pd(context_);
  if (pd_ == nullptr) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_alloc_pd failed",
                                             std::strerror(errno));
  }
  if (ibv_query_port(context_, options_.ib_port, &port_attr_) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_query_port failed",
                                             std::strerror(errno));
  }
  gid_index_ = options_.gid_index >= 0
                   ? static_cast<uint8_t>(options_.gid_index)
                   : static_cast<uint8_t>(0);
  std::memset(&gid_, 0, sizeof(gid_));
  if (ibv_query_gid(context_, options_.ib_port, gid_index_, &gid_) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_query_gid failed",
                                             std::strerror(errno));
  }

  cq_ = ibv_create_cq(context_, static_cast<int>(options_.cq_depth), nullptr,
                      nullptr, 0);
  if (cq_ == nullptr) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_create_cq failed",
                                             std::strerror(errno));
  }

  ibv_qp_init_attr qp_attr;
  std::memset(&qp_attr, 0, sizeof(qp_attr));
  qp_attr.send_cq = cq_;
  qp_attr.recv_cq = cq_;
  qp_attr.qp_type = IBV_QPT_RC;
  qp_attr.cap.max_send_wr = options_.send_queue_depth;
  qp_attr.cap.max_recv_wr = options_.recv_queue_depth;
  qp_attr.cap.max_send_sge = 1;
  qp_attr.cap.max_recv_sge = 1;
  qp_attr.cap.max_inline_data = 0;
  qp_ = ibv_create_qp(pd_, &qp_attr);
  if (qp_ == nullptr) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_create_qp failed",
                                             std::strerror(errno));
  }

  ROCKSDB_NAMESPACE::Status status =
      AllocatePool(&send_pool_, NoFDBNativeRdmaBuffer::Kind::kSend,
                   options_.send_buffer_count);
  if (!status.ok()) {
    return status;
  }
  status = AllocatePool(&recv_pool_, NoFDBNativeRdmaBuffer::Kind::kRecv,
                        options_.recv_buffer_count);
  if (!status.ok()) {
    return status;
  }
  wc_batch_.resize(std::max<uint32_t>(1, options_.poll_cq_batch));
  local_psn_ = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(this)) &
               0x00ffffffu;
  return ModifyQpToInit();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::AllocatePool(
    Pool* pool, NoFDBNativeRdmaBuffer::Kind kind, uint32_t count) {
  if (pool == nullptr || count == 0) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid RDMA pool allocation");
  }
  pool->bytes = static_cast<size_t>(options_.buffer_size) * count;
  if (posix_memalign(&pool->memory, 4096, pool->bytes) != 0 ||
      pool->memory == nullptr) {
    return ROCKSDB_NAMESPACE::Status::MemoryLimit(
        "allocate RDMA registered buffer pool failed");
  }
  std::memset(pool->memory, 0, pool->bytes);
  pool->mr = ibv_reg_mr(pd_, pool->memory, pool->bytes, IBV_ACCESS_LOCAL_WRITE);
  if (pool->mr == nullptr) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_reg_mr failed",
                                             std::strerror(errno));
  }
  pool->buffers.resize(count);
  for (uint32_t i = 0; i < count; ++i) {
    NoFDBNativeRdmaBuffer& buffer = pool->buffers[i];
    buffer.data_ =
        static_cast<char*>(pool->memory) + static_cast<size_t>(i) * options_.buffer_size;
    buffer.capacity_ = options_.buffer_size;
    buffer.size_ = 0;
    buffer.id_ = reinterpret_cast<uint64_t>(&buffer);
    buffer.kind_ = kind;
    buffer.in_use_ = false;
    pool->free_indices.push_back(i);
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

void NoFDBNativeRdmaEndpoint::Impl::DestroyPool(Pool* pool) {
  if (pool == nullptr) {
    return;
  }
  if (pool->mr != nullptr) {
    ibv_dereg_mr(pool->mr);
    pool->mr = nullptr;
  }
  if (pool->memory != nullptr) {
    free(pool->memory);
    pool->memory = nullptr;
  }
  pool->buffers.clear();
  pool->free_indices.clear();
  pool->bytes = 0;
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::ModifyQpToInit() {
  ibv_qp_attr attr;
  std::memset(&attr, 0, sizeof(attr));
  attr.qp_state = IBV_QPS_INIT;
  attr.port_num = options_.ib_port;
  attr.pkey_index = 0;
  attr.qp_access_flags = IBV_ACCESS_LOCAL_WRITE;
  const int flags =
      IBV_QP_STATE | IBV_QP_PKEY_INDEX | IBV_QP_PORT | IBV_QP_ACCESS_FLAGS;
  if (ibv_modify_qp(qp_, &attr, flags) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("QP INIT failed",
                                             std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::ModifyQpToRtr(
    const WireHandshake& remote) {
  ibv_qp_attr attr;
  std::memset(&attr, 0, sizeof(attr));
  attr.qp_state = IBV_QPS_RTR;
  attr.path_mtu = static_cast<ibv_mtu>(
      remote.mtu == 0 ? static_cast<uint8_t>(IBV_MTU_1024) : remote.mtu);
  attr.dest_qp_num = remote.qp_num;
  attr.rq_psn = remote.psn;
  attr.max_dest_rd_atomic = 1;
  attr.min_rnr_timer = 12;
  attr.ah_attr.is_global = 1;
  std::memcpy(&attr.ah_attr.grh.dgid, remote.gid, sizeof(remote.gid));
  attr.ah_attr.grh.sgid_index = gid_index_;
  attr.ah_attr.grh.hop_limit = 1;
  if (options_.traffic_class_set) {
    attr.ah_attr.grh.traffic_class = options_.traffic_class;
  }
  attr.ah_attr.dlid = remote.lid;
  attr.ah_attr.sl = 0;
  attr.ah_attr.src_path_bits = 0;
  attr.ah_attr.port_num = options_.ib_port;
  const int flags = IBV_QP_STATE | IBV_QP_AV | IBV_QP_PATH_MTU |
                    IBV_QP_DEST_QPN | IBV_QP_RQ_PSN |
                    IBV_QP_MAX_DEST_RD_ATOMIC | IBV_QP_MIN_RNR_TIMER;
  if (ibv_modify_qp(qp_, &attr, flags) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("QP RTR failed",
                                             std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::ModifyQpToRts() {
  ibv_qp_attr attr;
  std::memset(&attr, 0, sizeof(attr));
  attr.qp_state = IBV_QPS_RTS;
  attr.timeout = 14;
  attr.retry_cnt = 7;
  attr.rnr_retry = 7;
  attr.sq_psn = local_psn_;
  attr.max_rd_atomic = 1;
  const int flags = IBV_QP_STATE | IBV_QP_TIMEOUT | IBV_QP_RETRY_CNT |
                    IBV_QP_RNR_RETRY | IBV_QP_SQ_PSN |
                    IBV_QP_MAX_QP_RD_ATOMIC;
  if (ibv_modify_qp(qp_, &attr, flags) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("QP RTS failed",
                                             std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

NoFDBNativeRdmaEndpoint::Impl::WireHandshake
NoFDBNativeRdmaEndpoint::Impl::BuildHandshake(uint16_t role) const {
  WireHandshake h;
  std::memset(&h, 0, sizeof(h));
  std::memcpy(h.magic, kHandshakeMagic, sizeof(kHandshakeMagic));
  h.version = kHandshakeVersion;
  h.role = role;
  h.qp_num = qp_->qp_num;
  h.psn = local_psn_;
  h.lid = port_attr_.lid;
  h.ib_port = options_.ib_port;
  h.gid_index = gid_index_;
  h.mtu = static_cast<uint8_t>(port_attr_.active_mtu == 0
                                   ? IBV_MTU_1024
                                   : port_attr_.active_mtu);
  h.recv_buffer_size = options_.buffer_size;
  h.recv_queue_depth = options_.recv_queue_depth;
  std::memcpy(h.gid, &gid_, sizeof(h.gid));
  return h;
}

ROCKSDB_NAMESPACE::Status
NoFDBNativeRdmaEndpoint::Impl::ValidateRemoteHandshake(
    const WireHandshake& remote, uint16_t expected_role) const {
  if (std::memcmp(remote.magic, kHandshakeMagic, sizeof(kHandshakeMagic)) != 0 ||
      remote.version != kHandshakeVersion || remote.role != expected_role ||
      remote.qp_num == 0 || remote.recv_buffer_size == 0 ||
      remote.recv_queue_depth == 0) {
    return ROCKSDB_NAMESPACE::Status::Corruption(
        "invalid NoFDB RDMA handshake");
  }
  if (remote.recv_buffer_size < options_.buffer_size) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "remote NoFDB RDMA recv buffer is smaller than local buffer");
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::SendAll(
    const void* data, size_t size) {
  const char* cursor = static_cast<const char*>(data);
  while (size != 0) {
    const ssize_t n = send(control_fd_, cursor, size, MSG_NOSIGNAL);
    if (n > 0) {
      cursor += n;
      size -= static_cast<size_t>(n);
      continue;
    }
    if (n < 0 && errno == EINTR) {
      continue;
    }
    return ROCKSDB_NAMESPACE::Status::IOError("RDMA handshake send failed",
                                             std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::RecvAll(
    void* data, size_t size) {
  char* cursor = static_cast<char*>(data);
  while (size != 0) {
    const ssize_t n = recv(control_fd_, cursor, size, MSG_WAITALL);
    if (n > 0) {
      cursor += n;
      size -= static_cast<size_t>(n);
      continue;
    }
    if (n < 0 && errno == EINTR) {
      continue;
    }
    return ROCKSDB_NAMESPACE::Status::IOError("RDMA handshake recv failed",
                                             n == 0 ? "peer closed"
                                                    : std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::ExchangeHandshake(
    bool server) {
  WireHandshake local = BuildHandshake(server ? kRoleServer : kRoleClient);
  WireHandshake remote;
  std::memset(&remote, 0, sizeof(remote));
  ROCKSDB_NAMESPACE::Status status;
  if (server) {
    status = RecvAll(&remote, sizeof(remote));
    if (!status.ok()) {
      return status;
    }
    status = ValidateRemoteHandshake(remote, kRoleClient);
    if (!status.ok()) {
      return status;
    }
    status = SendAll(&local, sizeof(local));
    if (!status.ok()) {
      return status;
    }
  } else {
    status = SendAll(&local, sizeof(local));
    if (!status.ok()) {
      return status;
    }
    status = RecvAll(&remote, sizeof(remote));
    if (!status.ok()) {
      return status;
    }
    status = ValidateRemoteHandshake(remote, kRoleServer);
    if (!status.ok()) {
      return status;
    }
  }

  status = PostInitialRecvs();
  if (!status.ok()) {
    return status;
  }
  status = ModifyQpToRtr(remote);
  if (!status.ok()) {
    return status;
  }
  return ModifyQpToRts();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::PostInitialRecvs() {
  for (auto& buffer : recv_pool_.buffers) {
    ROCKSDB_NAMESPACE::Status status = RepostRecv(&buffer);
    if (!status.ok()) {
      return status;
    }
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::ConnectTcp(
    const std::string& host, uint16_t port) {
  addrinfo hints;
  std::memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* result = nullptr;
  const std::string service = std::to_string(port);
  const int rc = getaddrinfo(host.c_str(), service.c_str(), &hints, &result);
  if (rc != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("getaddrinfo failed",
                                             gai_strerror(rc));
  }
  int fd = -1;
  for (addrinfo* ai = result; ai != nullptr; ai = ai->ai_next) {
    fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
    if (fd < 0) {
      continue;
    }
    if (connect(fd, ai->ai_addr, ai->ai_addrlen) == 0) {
      break;
    }
    close(fd);
    fd = -1;
  }
  freeaddrinfo(result);
  if (fd < 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("connect RDMA control fd failed",
                                             std::strerror(errno));
  }
  control_fd_ = fd;
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::InitServerAccepted(
    int accepted_fd, const NoFDBNativeRdmaOptions& options) {
  control_fd_ = accepted_fd;
  ROCKSDB_NAMESPACE::Status status = InitCommon(options);
  if (!status.ok()) {
    Shutdown();
    return status;
  }
  status = ExchangeHandshake(true);
  if (!status.ok()) {
    Shutdown();
    return status;
  }
  initialized_ = true;
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::InitClientConnected(
    const std::string& host, uint16_t port,
    const NoFDBNativeRdmaOptions& options) {
  ROCKSDB_NAMESPACE::Status status = ConnectTcp(host, port);
  if (!status.ok()) {
    return status;
  }
  status = InitCommon(options);
  if (!status.ok()) {
    Shutdown();
    return status;
  }
  status = ExchangeHandshake(false);
  if (!status.ok()) {
    Shutdown();
    return status;
  }
  initialized_ = true;
  return ROCKSDB_NAMESPACE::Status::OK();
}

void NoFDBNativeRdmaEndpoint::Impl::Shutdown() {
  initialized_ = false;
  if (qp_ != nullptr) {
    ibv_destroy_qp(qp_);
    qp_ = nullptr;
  }
  DestroyPool(&send_pool_);
  DestroyPool(&recv_pool_);
  if (cq_ != nullptr) {
    ibv_destroy_cq(cq_);
    cq_ = nullptr;
  }
  if (pd_ != nullptr) {
    ibv_dealloc_pd(pd_);
    pd_ = nullptr;
  }
  if (context_ != nullptr) {
    ibv_close_device(context_);
    context_ = nullptr;
  }
  if (control_fd_ >= 0) {
    close(control_fd_);
    control_fd_ = -1;
  }
}

NoFDBNativeRdmaBuffer*
NoFDBNativeRdmaEndpoint::Impl::AcquireSendBuffer() {
  if (send_pool_.free_indices.empty()) {
    return nullptr;
  }
  const uint32_t index = send_pool_.free_indices.front();
  send_pool_.free_indices.pop_front();
  NoFDBNativeRdmaBuffer* buffer = &send_pool_.buffers[index];
  buffer->in_use_ = true;
  buffer->size_ = 0;
  return buffer;
}

void NoFDBNativeRdmaEndpoint::Impl::ReleaseSendBuffer(
    NoFDBNativeRdmaBuffer* buffer) {
  if (buffer == nullptr || buffer->kind_ != NoFDBNativeRdmaBuffer::Kind::kSend ||
      !buffer->in_use_) {
    return;
  }
  buffer->in_use_ = false;
  buffer->size_ = 0;
  const uint32_t index =
      static_cast<uint32_t>((static_cast<char*>(buffer->data_) -
                             static_cast<char*>(send_pool_.memory)) /
                            options_.buffer_size);
  send_pool_.free_indices.push_back(index);
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::PostSend(
    NoFDBNativeRdmaBuffer* buffer, uint32_t size) {
  if (!initialized_ || buffer == nullptr ||
      buffer->kind_ != NoFDBNativeRdmaBuffer::Kind::kSend || size == 0 ||
      size > buffer->capacity_) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument("invalid RDMA send");
  }
  buffer->size_ = size;
  ibv_sge sge;
  std::memset(&sge, 0, sizeof(sge));
  sge.addr = reinterpret_cast<uint64_t>(buffer->data_);
  sge.length = size;
  sge.lkey = send_pool_.mr->lkey;

  ibv_send_wr wr;
  std::memset(&wr, 0, sizeof(wr));
  wr.wr_id = buffer->id_;
  wr.sg_list = &sge;
  wr.num_sge = 1;
  wr.opcode = IBV_WR_SEND;
  wr.send_flags = IBV_SEND_SIGNALED;
  ibv_send_wr* bad = nullptr;
  if (ibv_post_send(qp_, &wr, &bad) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_post_send failed",
                                             std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::RepostRecv(
    NoFDBNativeRdmaBuffer* buffer) {
  if (buffer == nullptr || buffer->kind_ != NoFDBNativeRdmaBuffer::Kind::kRecv) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument("invalid RDMA recv");
  }
  buffer->in_use_ = true;
  buffer->size_ = 0;
  ibv_sge sge;
  std::memset(&sge, 0, sizeof(sge));
  sge.addr = reinterpret_cast<uint64_t>(buffer->data_);
  sge.length = buffer->capacity_;
  sge.lkey = recv_pool_.mr->lkey;

  ibv_recv_wr wr;
  std::memset(&wr, 0, sizeof(wr));
  wr.wr_id = buffer->id_;
  wr.sg_list = &sge;
  wr.num_sge = 1;
  ibv_recv_wr* bad = nullptr;
  if (ibv_post_recv(qp_, &wr, &bad) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("ibv_post_recv failed",
                                             std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

uint32_t NoFDBNativeRdmaEndpoint::Impl::Poll(
    std::vector<NoFDBNativeRdmaCompletion>* completions, uint32_t budget) {
  if (!initialized_ || completions == nullptr || cq_ == nullptr) {
    return 0;
  }
  uint32_t total = 0;
  const uint32_t wc_capacity = static_cast<uint32_t>(wc_batch_.size());
  const uint32_t requested = budget == 0 ? wc_capacity : budget;
  const uint32_t max_batch =
      std::max<uint32_t>(1, std::min<uint32_t>(wc_capacity, requested));
  while (budget == 0 || total < budget) {
    const uint32_t want =
        budget == 0 ? max_batch : std::min<uint32_t>(max_batch, budget - total);
    const int n = ibv_poll_cq(cq_, static_cast<int>(want), wc_batch_.data());
    if (n <= 0) {
      break;
    }
    for (int i = 0; i < n; ++i) {
      ibv_wc& wc = wc_batch_[i];
      auto* buffer =
          reinterpret_cast<NoFDBNativeRdmaBuffer*>(static_cast<uintptr_t>(wc.wr_id));
      NoFDBNativeRdmaCompletion completion;
      completion.buffer = buffer;
      completion.byte_len = wc.byte_len;
      if (wc.status != IBV_WC_SUCCESS) {
        completion.type = NoFDBNativeRdmaCompletion::Type::kError;
        completion.status = ROCKSDB_NAMESPACE::Status::IOError(
            "RDMA work completion failed", ibv_wc_status_str(wc.status));
      } else if (wc.opcode == IBV_WC_RECV) {
        completion.type = NoFDBNativeRdmaCompletion::Type::kRecv;
        if (buffer != nullptr) {
          buffer->size_ = wc.byte_len;
        }
      } else {
        completion.type = NoFDBNativeRdmaCompletion::Type::kSend;
      }
      completions->push_back(completion);
      ++total;
    }
  }
  return total;
}

#else

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::InitServerAccepted(
    int accepted_fd, const NoFDBNativeRdmaOptions& options) {
  (void)options;
  if (accepted_fd >= 0) {
    close(accepted_fd);
  }
  return RdmaNotSupported();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::InitClientConnected(
    const std::string& host, uint16_t port,
    const NoFDBNativeRdmaOptions& options) {
  (void)host;
  (void)port;
  (void)options;
  return RdmaNotSupported();
}

void NoFDBNativeRdmaEndpoint::Impl::Shutdown() {}

NoFDBNativeRdmaBuffer*
NoFDBNativeRdmaEndpoint::Impl::AcquireSendBuffer() {
  return nullptr;
}

void NoFDBNativeRdmaEndpoint::Impl::ReleaseSendBuffer(
    NoFDBNativeRdmaBuffer* buffer) {
  (void)buffer;
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::PostSend(
    NoFDBNativeRdmaBuffer* buffer, uint32_t size) {
  (void)buffer;
  (void)size;
  return RdmaNotSupported();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeRdmaEndpoint::Impl::RepostRecv(
    NoFDBNativeRdmaBuffer* buffer) {
  (void)buffer;
  return RdmaNotSupported();
}

uint32_t NoFDBNativeRdmaEndpoint::Impl::Poll(
    std::vector<NoFDBNativeRdmaCompletion>* completions, uint32_t budget) {
  (void)completions;
  (void)budget;
  return 0;
}

#endif

}  // namespace nofdb_rpc
