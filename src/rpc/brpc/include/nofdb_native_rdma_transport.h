#ifndef NOFDB_NATIVE_RDMA_TRANSPORT_H
#define NOFDB_NATIVE_RDMA_TRANSPORT_H

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "rocksdb/status.h"

namespace nofdb_rpc {

struct NoFDBNativeRdmaOptions {
  std::string device_name;
  uint8_t ib_port = 1;
  int gid_index = -1;
  uint32_t cq_depth = 1024;
  uint32_t send_queue_depth = 256;
  uint32_t recv_queue_depth = 256;
  uint32_t buffer_size = 64 * 1024;
  uint32_t send_buffer_count = 256;
  uint32_t recv_buffer_count = 256;
  uint32_t poll_cq_batch = 32;
  bool traffic_class_set = false;
  uint8_t traffic_class = 0;
};

bool NoFDBNativeRdmaIsBuilt();

class NoFDBNativeRdmaBuffer {
 public:
  enum class Kind : uint8_t { kSend, kRecv };

  void* data() const { return data_; }
  char* char_data() const { return static_cast<char*>(data_); }
  uint32_t capacity() const { return capacity_; }
  uint32_t size() const { return size_; }
  uint64_t id() const { return id_; }
  bool is_send_buffer() const { return kind_ == Kind::kSend; }
  bool is_recv_buffer() const { return kind_ == Kind::kRecv; }

  void* data_ = nullptr;
  uint32_t capacity_ = 0;
  uint32_t size_ = 0;
  uint64_t id_ = 0;
  Kind kind_ = Kind::kRecv;
  bool in_use_ = false;
};

struct NoFDBNativeRdmaCompletion {
  enum class Type { kRecv, kSend, kError };

  Type type = Type::kError;
  NoFDBNativeRdmaBuffer* buffer = nullptr;
  uint32_t byte_len = 0;
  ROCKSDB_NAMESPACE::Status status;
};

class NoFDBNativeRdmaEndpoint {
 public:
  NoFDBNativeRdmaEndpoint();
  ~NoFDBNativeRdmaEndpoint();

  NoFDBNativeRdmaEndpoint(const NoFDBNativeRdmaEndpoint&) = delete;
  NoFDBNativeRdmaEndpoint& operator=(const NoFDBNativeRdmaEndpoint&) = delete;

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

  bool ok() const;
  int control_fd() const;

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace nofdb_rpc

#endif  // NOFDB_NATIVE_RDMA_TRANSPORT_H
