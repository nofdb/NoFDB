#ifndef NOFDB_NATIVE_TCP_TRANSPORT_H
#define NOFDB_NATIVE_TCP_TRANSPORT_H

#include <cstddef>
#include <cstdint>
#include <deque>
#include <string>
#include <vector>

#include "rocksdb/status.h"

namespace nofdb_rpc {

struct NoFDBNativeTcpOptions {
  int socket_rcvbuf_bytes = 0;
  int socket_sndbuf_bytes = 0;
  int socket_priority = -1;
  bool tcp_nodelay = true;
  bool tcp_quickack = true;
  size_t initial_input_capacity = 64 * 1024;
  size_t output_pool_max_frames = 64;
  size_t output_pool_max_frame_size = 64 * 1024;
};

class NoFDBNativeTcpConnection {
 public:
  NoFDBNativeTcpConnection() = default;
  ~NoFDBNativeTcpConnection();

  NoFDBNativeTcpConnection(const NoFDBNativeTcpConnection&) = delete;
  NoFDBNativeTcpConnection& operator=(const NoFDBNativeTcpConnection&) =
      delete;

  ROCKSDB_NAMESPACE::Status Connect(const std::string& host, uint16_t port,
                                    const NoFDBNativeTcpOptions& options);
  ROCKSDB_NAMESPACE::Status InitAccepted(int fd,
                                         const NoFDBNativeTcpOptions& options);
  void Close();

  int fd() const { return fd_; }
  bool ok() const { return fd_ >= 0 && !closing_; }
  bool closing() const { return closing_; }
  void MarkClosing() { closing_ = true; }

  bool has_pending_output() const { return !output_.empty(); }
  bool has_buffered_input() const {
    return input_offset_ < input_.size();
  }

  ROCKSDB_NAMESPACE::Status EnqueueFrame(const char* data, size_t size);
  ROCKSDB_NAMESPACE::Status EnqueueFrame(std::string frame);
  ROCKSDB_NAMESPACE::Status PrepareOutputFrame(size_t size,
                                               std::string** frame);
  void CommitOutputFrame(std::string* frame, size_t encoded_size);
  void AbortOutputFrame(std::string* frame);

  bool DrainRead(ROCKSDB_NAMESPACE::Status* status);
  bool DrainWrite(ROCKSDB_NAMESPACE::Status* status);
  std::string ActualOptionsString() const;

  char* input_data() {
    return input_.empty() ? nullptr : input_.data() + input_offset_;
  }
  const char* input_data() const {
    return input_.empty() ? nullptr : input_.data() + input_offset_;
  }
  size_t input_size() const { return input_.size() - input_offset_; }
  void ConsumeInput(size_t bytes);
  void CompactInput();

 private:
  ROCKSDB_NAMESPACE::Status ApplyOptions(
      const NoFDBNativeTcpOptions& options, bool accepted_fd);
  ROCKSDB_NAMESPACE::Status ApplyTcpQuickAck();
  ROCKSDB_NAMESPACE::Status VerifyTcpNoDelay() const;
  ROCKSDB_NAMESPACE::Status SetNonBlocking();
  void RefreshActualOptions();
  void RecycleFrontOutputFrame();

  int fd_ = -1;
  NoFDBNativeTcpOptions options_;
  std::vector<char> input_;
  size_t input_offset_ = 0;
  std::deque<std::string> output_;
  std::vector<std::string> output_pool_;
  size_t output_offset_ = 0;
  int actual_rcvbuf_bytes_ = -1;
  int actual_sndbuf_bytes_ = -1;
  int actual_socket_priority_ = -1;
  int actual_tcp_nodelay_ = -1;
  int actual_tcp_quickack_ = -1;
  bool closing_ = false;
};

}  // namespace nofdb_rpc

#endif  // NOFDB_NATIVE_TCP_TRANSPORT_H
