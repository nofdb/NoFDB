#ifndef NOFDB_NATIVE_RPC_WIRE_H
#define NOFDB_NATIVE_RPC_WIRE_H

#include <cstddef>
#include <cstdint>
#include <string>

#include "rocksdb/slice.h"
#include "rocksdb/status.h"

namespace nofdb_rpc {

constexpr uint32_t kNoFDBNativeRequestHeaderSize = 48;
constexpr uint32_t kNoFDBNativeResponseHeaderSize = 48;

// Single-record WAL layout: WAL record header + one point-op entry header.
// A native request with key/value placed at this offset can be encoded into
// WAL by filling only metadata and CRC around the payload.
constexpr uint32_t kNoFDBNativePreparedWALPayloadOffset = 57;

enum NoFDBNativeRequestFlags : uint8_t {
  kNoFDBNativeFlagPreparedWALPayload = 1u << 0,
  kNoFDBNativeFlagRpcReplicaForwarded = 1u << 1,
};

enum NoFDBNativeOp : uint8_t {
  kNoFDBNativeGet = 0,
  kNoFDBNativePut = 1,
  kNoFDBNativeDelete = 2,
  kNoFDBNativeControl = 3,
};

struct NoFDBNativeRequestView {
  uint64_t correlation_id = 0;
  uint64_t trace_id = 0;
  NoFDBNativeOp op = kNoFDBNativeGet;
  ROCKSDB_NAMESPACE::Slice key;
  ROCKSDB_NAMESPACE::Slice value;
  uint32_t total_length = 0;
  uint32_t payload_offset = 0;
  bool prepared_wal_payload = false;
  bool rpc_replica_forwarded = false;
};

struct NoFDBNativeResponseView {
  uint64_t correlation_id = 0;
  uint32_t status_code = 0;
  ROCKSDB_NAMESPACE::Slice value;
  ROCKSDB_NAMESPACE::Slice status_text;
  uint32_t total_length = 0;
  uint64_t server_receive_ns = 0;
  uint64_t server_reply_ns = 0;
};

enum class NoFDBNativeDecodeResult {
  kNeedMore = 0,
  kFrame = 1,
  kProtocolError = 2,
};

NoFDBNativeDecodeResult TryDecodeNoFDBNativeRequest(
    char* data, size_t available, size_t max_body_size,
    NoFDBNativeRequestView* request, size_t* consumed, std::string* error);

NoFDBNativeDecodeResult TryDecodeNoFDBNativeResponse(
    char* data, size_t available, size_t max_body_size,
    NoFDBNativeResponseView* response, size_t* consumed, std::string* error);

ROCKSDB_NAMESPACE::Status EncodeNoFDBNativeRequestToBuffer(
    NoFDBNativeOp op, uint64_t correlation_id, uint64_t trace_id,
    const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value, bool prepared_wal_payload,
    char* out, size_t capacity, size_t* encoded_size);

ROCKSDB_NAMESPACE::Status EncodeNoFDBNativeRequestToBuffer(
    NoFDBNativeOp op, uint64_t correlation_id, uint64_t trace_id,
    const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value, bool prepared_wal_payload,
    bool rpc_replica_forwarded, char* out, size_t capacity,
    size_t* encoded_size);

ROCKSDB_NAMESPACE::Status EncodeNoFDBNativeResponseToBuffer(
    uint64_t correlation_id, const ROCKSDB_NAMESPACE::Status& status,
    const ROCKSDB_NAMESPACE::Slice& value, char* out, size_t capacity,
    size_t* encoded_size, uint64_t server_receive_ns = 0,
    uint64_t server_reply_ns = 0);

ROCKSDB_NAMESPACE::Status EncodeNoFDBNativeResponse(
    uint64_t correlation_id, const ROCKSDB_NAMESPACE::Status& status,
    const ROCKSDB_NAMESPACE::Slice& value, std::string* out,
    uint64_t server_receive_ns = 0, uint64_t server_reply_ns = 0);

}  // namespace nofdb_rpc

#endif  // NOFDB_NATIVE_RPC_WIRE_H
