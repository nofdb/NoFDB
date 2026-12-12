#include "nofdb_native_tcp_transport.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cstring>
#include <iostream>
#include <sstream>
#include <utility>

namespace nofdb_rpc {

namespace {

void CloseFd(int* fd) {
  if (fd != nullptr && *fd >= 0) {
    close(*fd);
    *fd = -1;
  }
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

ROCKSDB_NAMESPACE::Status SetSocketIntOptionIfConfigured(
    int fd, int level, int optname, int value, const char* description) {
  if (value < 0) {
    return ROCKSDB_NAMESPACE::Status::OK();
  }
  if (setsockopt(fd, level, optname, &value, sizeof(value)) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError(description, std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ssize_t SendNoSignal(int fd, const char* data, size_t size) {
#if defined(MSG_NOSIGNAL)
  return send(fd, data, size, MSG_NOSIGNAL);
#else
  return send(fd, data, size, 0);
#endif
}

int GetSocketIntOptionOrNeg(int fd, int level, int optname) {
  int actual = -1;
  socklen_t actual_len = sizeof(actual);
  if (fd < 0 ||
      getsockopt(fd, level, optname, &actual, &actual_len) != 0) {
    return -1;
  }
  return actual;
}

}  // namespace

NoFDBNativeTcpConnection::~NoFDBNativeTcpConnection() { Close(); }

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::SetNonBlocking() {
  const int flags = fcntl(fd_, F_GETFL, 0);
  if (flags < 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("fcntl(F_GETFL)",
                                             std::strerror(errno));
  }
  if (fcntl(fd_, F_SETFL, flags | O_NONBLOCK) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("fcntl(F_SETFL O_NONBLOCK)",
                                             std::strerror(errno));
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::VerifyTcpNoDelay() const {
  if (!options_.tcp_nodelay) {
    return ROCKSDB_NAMESPACE::Status::OK();
  }
  int actual = 0;
  socklen_t actual_len = sizeof(actual);
  if (getsockopt(fd_, IPPROTO_TCP, TCP_NODELAY, &actual, &actual_len) != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("getsockopt(TCP_NODELAY)",
                                             std::strerror(errno));
  }
  if (actual == 0) {
    return ROCKSDB_NAMESPACE::Status::IOError(
        "TCP_NODELAY verification failed",
        "kernel reported TCP_NODELAY disabled");
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::ApplyTcpQuickAck() {
  if (!options_.tcp_quickack || fd_ < 0) {
    return ROCKSDB_NAMESPACE::Status::OK();
  }
#if defined(TCP_QUICKACK)
  int enabled = 1;
  if (setsockopt(fd_, IPPROTO_TCP, TCP_QUICKACK, &enabled, sizeof(enabled)) !=
      0) {
    return ROCKSDB_NAMESPACE::Status::IOError("TCP_QUICKACK",
                                             std::strerror(errno));
  }
#endif
  return ROCKSDB_NAMESPACE::Status::OK();
}

void NoFDBNativeTcpConnection::RefreshActualOptions() {
  actual_rcvbuf_bytes_ =
      GetSocketIntOptionOrNeg(fd_, SOL_SOCKET, SO_RCVBUF);
  actual_sndbuf_bytes_ =
      GetSocketIntOptionOrNeg(fd_, SOL_SOCKET, SO_SNDBUF);
  actual_socket_priority_ =
      GetSocketIntOptionOrNeg(fd_, SOL_SOCKET, SO_PRIORITY);
  actual_tcp_nodelay_ =
      GetSocketIntOptionOrNeg(fd_, IPPROTO_TCP, TCP_NODELAY);
#if defined(TCP_QUICKACK)
  actual_tcp_quickack_ =
      GetSocketIntOptionOrNeg(fd_, IPPROTO_TCP, TCP_QUICKACK);
#else
  actual_tcp_quickack_ = -1;
#endif
}

std::string NoFDBNativeTcpConnection::ActualOptionsString() const {
  std::ostringstream out;
  out << "fd=" << fd_ << " actual_rcvbuf_bytes=" << actual_rcvbuf_bytes_
      << " actual_sndbuf_bytes=" << actual_sndbuf_bytes_
      << " actual_socket_priority=" << actual_socket_priority_
      << " actual_tcp_nodelay=" << actual_tcp_nodelay_
      << " actual_tcp_quickack=" << actual_tcp_quickack_;
  return out.str();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::ApplyOptions(
    const NoFDBNativeTcpOptions& options, bool accepted_fd) {
  options_ = options;
  ROCKSDB_NAMESPACE::Status status =
      SetSocketIntOption(fd_, SOL_SOCKET, SO_RCVBUF,
                         options_.socket_rcvbuf_bytes, "SO_RCVBUF");
  if (!status.ok()) {
    return status;
  }
  status = SetSocketIntOption(fd_, SOL_SOCKET, SO_SNDBUF,
                              options_.socket_sndbuf_bytes, "SO_SNDBUF");
  if (!status.ok()) {
    return status;
  }
  status = SetSocketIntOptionIfConfigured(fd_, SOL_SOCKET, SO_PRIORITY,
                                          options_.socket_priority,
                                          "SO_PRIORITY");
  if (!status.ok()) {
    return status;
  }
  if (options_.tcp_nodelay || accepted_fd) {
    int enabled = options_.tcp_nodelay ? 1 : 0;
    if (setsockopt(fd_, IPPROTO_TCP, TCP_NODELAY, &enabled,
                   sizeof(enabled)) != 0) {
      return ROCKSDB_NAMESPACE::Status::IOError("TCP_NODELAY",
                                               std::strerror(errno));
    }
  }
  status = VerifyTcpNoDelay();
  if (!status.ok()) {
    return status;
  }
  if (options_.initial_input_capacity > 0 &&
      input_.capacity() < options_.initial_input_capacity) {
    input_.reserve(options_.initial_input_capacity);
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::Connect(
    const std::string& host, uint16_t port,
    const NoFDBNativeTcpOptions& options) {
  Close();
  if (host.empty() || port == 0) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB native TCP endpoint");
  }

  addrinfo hints;
  std::memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_protocol = IPPROTO_TCP;

  addrinfo* result = nullptr;
  const std::string port_text = std::to_string(port);
  const int gai_rc =
      getaddrinfo(host.c_str(), port_text.c_str(), &hints, &result);
  if (gai_rc != 0) {
    return ROCKSDB_NAMESPACE::Status::IOError("getaddrinfo",
                                             gai_strerror(gai_rc));
  }

  ROCKSDB_NAMESPACE::Status last_status =
      ROCKSDB_NAMESPACE::Status::IOError("no address tried");
  for (addrinfo* rp = result; rp != nullptr; rp = rp->ai_next) {
    fd_ = socket(rp->ai_family, rp->ai_socktype | SOCK_CLOEXEC,
                 rp->ai_protocol);
    if (fd_ < 0) {
      last_status = ROCKSDB_NAMESPACE::Status::IOError("socket",
                                                       std::strerror(errno));
      continue;
    }
    ROCKSDB_NAMESPACE::Status status = ApplyOptions(options, false);
    if (!status.ok()) {
      CloseFd(&fd_);
      last_status = status;
      continue;
    }
    if (connect(fd_, rp->ai_addr, rp->ai_addrlen) == 0) {
      status = SetNonBlocking();
      if (!status.ok()) {
        CloseFd(&fd_);
        last_status = status;
        continue;
      }
      status = ApplyTcpQuickAck();
      if (!status.ok()) {
        CloseFd(&fd_);
        last_status = status;
        continue;
      }
      RefreshActualOptions();
      std::cerr << "NoFDB native TCP connected: "
                << ActualOptionsString() << std::endl;
      closing_ = false;
      freeaddrinfo(result);
      return ROCKSDB_NAMESPACE::Status::OK();
    }
    last_status =
        ROCKSDB_NAMESPACE::Status::IOError("connect", std::strerror(errno));
    CloseFd(&fd_);
  }
  freeaddrinfo(result);
  return last_status;
}

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::InitAccepted(
    int fd, const NoFDBNativeTcpOptions& options) {
  Close();
  if (fd < 0) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid accepted NoFDB native TCP fd");
  }
  fd_ = fd;
  ROCKSDB_NAMESPACE::Status status = ApplyOptions(options, true);
  if (!status.ok()) {
    CloseFd(&fd_);
    return status;
  }
  status = SetNonBlocking();
  if (!status.ok()) {
    CloseFd(&fd_);
    return status;
  }
  status = ApplyTcpQuickAck();
  if (!status.ok()) {
    CloseFd(&fd_);
    return status;
  }
  RefreshActualOptions();
  std::cerr << "NoFDB native TCP accepted: " << ActualOptionsString()
            << std::endl;
  closing_ = false;
  return ROCKSDB_NAMESPACE::Status::OK();
}

void NoFDBNativeTcpConnection::Close() {
  CloseFd(&fd_);
  input_.clear();
  input_offset_ = 0;
  output_.clear();
  output_pool_.clear();
  output_offset_ = 0;
  actual_rcvbuf_bytes_ = -1;
  actual_sndbuf_bytes_ = -1;
  actual_socket_priority_ = -1;
  actual_tcp_nodelay_ = -1;
  actual_tcp_quickack_ = -1;
  closing_ = false;
}

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::EnqueueFrame(
    const char* data, size_t size) {
  if (data == nullptr && size != 0) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB native TCP frame");
  }
  output_.emplace_back(data, size);
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::EnqueueFrame(
    std::string frame) {
  output_.push_back(std::move(frame));
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBNativeTcpConnection::PrepareOutputFrame(
    size_t size, std::string** frame) {
  if (frame == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB native TCP output frame");
  }
  *frame = nullptr;
  std::string next;
  if (!output_pool_.empty()) {
    next = std::move(output_pool_.back());
    output_pool_.pop_back();
  }
  next.assign(size, '\0');
  output_.push_back(std::move(next));
  *frame = &output_.back();
  return ROCKSDB_NAMESPACE::Status::OK();
}

void NoFDBNativeTcpConnection::CommitOutputFrame(std::string* frame,
                                                 size_t encoded_size) {
  if (frame == nullptr) {
    return;
  }
  if (encoded_size <= frame->size()) {
    frame->resize(encoded_size);
  }
}

void NoFDBNativeTcpConnection::AbortOutputFrame(std::string* frame) {
  if (frame == nullptr || output_.empty() || frame != &output_.back()) {
    return;
  }
  if (output_.back().capacity() <= options_.output_pool_max_frame_size &&
      output_pool_.size() < options_.output_pool_max_frames) {
    output_.back().clear();
    output_pool_.push_back(std::move(output_.back()));
  }
  output_.pop_back();
}

bool NoFDBNativeTcpConnection::DrainRead(ROCKSDB_NAMESPACE::Status* status) {
  if (status != nullptr) {
    *status = ROCKSDB_NAMESPACE::Status::OK();
  }
  if (fd_ < 0 || closing_) {
    return false;
  }
  bool progress = false;
  char buf[64 * 1024];
  for (;;) {
    const ssize_t n = recv(fd_, buf, sizeof(buf), 0);
    if (n > 0) {
      input_.insert(input_.end(), buf, buf + n);
      progress = true;
      continue;
    }
    if (n == 0) {
      closing_ = true;
      return progress;
    }
    if (errno == EINTR) {
      continue;
    }
    if (errno == EAGAIN || errno == EWOULDBLOCK) {
      if (progress) {
        ROCKSDB_NAMESPACE::Status quickack_status = ApplyTcpQuickAck();
        if (!quickack_status.ok() && status != nullptr) {
          *status = quickack_status;
        }
      }
      return progress;
    }
    closing_ = true;
    if (status != nullptr) {
      *status = ROCKSDB_NAMESPACE::Status::IOError("recv",
                                                   std::strerror(errno));
    }
    return progress;
  }
}

bool NoFDBNativeTcpConnection::DrainWrite(ROCKSDB_NAMESPACE::Status* status) {
  if (status != nullptr) {
    *status = ROCKSDB_NAMESPACE::Status::OK();
  }
  if (fd_ < 0 || closing_) {
    return false;
  }
  bool progress = false;
  while (!output_.empty()) {
    std::string& front = output_.front();
    const char* data = front.data() + output_offset_;
    const size_t size = front.size() - output_offset_;
    const ssize_t n = SendNoSignal(fd_, data, size);
    if (n > 0) {
      output_offset_ += static_cast<size_t>(n);
      progress = true;
      if (output_offset_ == front.size()) {
        RecycleFrontOutputFrame();
        output_offset_ = 0;
      }
      continue;
    }
    if (n < 0 && errno == EINTR) {
      continue;
    }
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      return progress;
    }
    closing_ = true;
    if (status != nullptr) {
      *status = ROCKSDB_NAMESPACE::Status::IOError("send",
                                                   std::strerror(errno));
    }
    return progress;
  }
  return progress;
}

void NoFDBNativeTcpConnection::RecycleFrontOutputFrame() {
  if (output_.empty()) {
    return;
  }
  if (output_.front().capacity() <= options_.output_pool_max_frame_size &&
      output_pool_.size() < options_.output_pool_max_frames) {
    output_.front().clear();
    output_pool_.push_back(std::move(output_.front()));
  }
  output_.pop_front();
}

void NoFDBNativeTcpConnection::ConsumeInput(size_t bytes) {
  const size_t available = input_size();
  if (bytes > available) {
    bytes = available;
  }
  input_offset_ += bytes;
  CompactInput();
}

void NoFDBNativeTcpConnection::CompactInput() {
  if (input_offset_ == 0) {
    return;
  }
  if (input_offset_ == input_.size()) {
    input_.clear();
    input_offset_ = 0;
    return;
  }
  if (input_offset_ > input_.size() / 2) {
    input_.erase(input_.begin(), input_.begin() + input_offset_);
    input_offset_ = 0;
  }
}

}  // namespace nofdb_rpc
