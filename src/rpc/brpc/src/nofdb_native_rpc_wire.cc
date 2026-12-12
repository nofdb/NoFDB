#include "nofdb_native_rpc_wire.h"

#include <cstring>
#include <limits>

#include "db/nofdb/wal/nofdb_wal_record.h"

namespace nofdb_rpc {

namespace {

constexpr char kRequestMagic[4] = {'N', 'F', 'R', 'Q'};
constexpr char kResponseMagic[4] = {'N', 'F', 'R', 'P'};
constexpr uint16_t kNativeWireVersion = 1;

uint16_t Load16(const char* data) {
  return static_cast<uint16_t>(static_cast<unsigned char>(data[0])) |
         (static_cast<uint16_t>(static_cast<unsigned char>(data[1])) << 8);
}

uint32_t Load32(const char* data) {
  uint32_t value = 0;
  for (uint32_t i = 0; i < 4; ++i) {
    value |= static_cast<uint32_t>(static_cast<unsigned char>(data[i]))
             << (8 * i);
  }
  return value;
}

uint64_t Load64(const char* data) {
  uint64_t value = 0;
  for (uint32_t i = 0; i < 8; ++i) {
    value |= static_cast<uint64_t>(static_cast<unsigned char>(data[i]))
             << (8 * i);
  }
  return value;
}

void Store16(char* data, uint16_t value) {
  data[0] = static_cast<char>(value & 0xffu);
  data[1] = static_cast<char>((value >> 8) & 0xffu);
}

void Store32(char* data, uint32_t value) {
  for (uint32_t i = 0; i < 4; ++i) {
    data[i] = static_cast<char>((value >> (8 * i)) & 0xffu);
  }
}

void Store64(char* data, uint64_t value) {
  for (uint32_t i = 0; i < 8; ++i) {
    data[i] = static_cast<char>((value >> (8 * i)) & 0xffu);
  }
}

bool IsValidOp(uint8_t op) {
  return op == static_cast<uint8_t>(kNoFDBNativeGet) ||
         op == static_cast<uint8_t>(kNoFDBNativePut) ||
         op == static_cast<uint8_t>(kNoFDBNativeDelete) ||
         op == static_cast<uint8_t>(kNoFDBNativeControl);
}

uint32_t StatusCode(const ROCKSDB_NAMESPACE::Status& status) {
  if (status.ok()) {
    return 0;
  }
  if (status.IsNotFound()) {
    return 1;
  }
  if (status.IsBusy()) {
    return 2;
  }
  if (status.IsInvalidArgument()) {
    return 3;
  }
  if (status.IsNotSupported()) {
    return 4;
  }
  return 255;
}

}  // namespace

static_assert(
    kNoFDBNativePreparedWALPayloadOffset ==
        ROCKSDB_NAMESPACE::nofdb_wal_record::kPointBatchRecordHeaderSize +
            ROCKSDB_NAMESPACE::nofdb_wal_record::kPointBatchEntryHeaderSize,
    "native prepared WAL payload offset must match WAL point batch format");

NoFDBNativeDecodeResult TryDecodeNoFDBNativeRequest(
    char* data, size_t available, size_t max_body_size,
    NoFDBNativeRequestView* request, size_t* consumed, std::string* error) {
  if (consumed != nullptr) {
    *consumed = 0;
  }
  if (data == nullptr || request == nullptr || consumed == nullptr) {
    if (error != nullptr) {
      *error = "invalid native request decode output";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  const size_t prefix = available < sizeof(kRequestMagic)
                            ? available
                            : sizeof(kRequestMagic);
  if (prefix > 0 && std::memcmp(data, kRequestMagic, prefix) != 0) {
    if (error != nullptr) {
      *error = "NoFDB native request magic mismatch";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (available < kNoFDBNativeRequestHeaderSize) {
    return NoFDBNativeDecodeResult::kNeedMore;
  }

  const uint16_t version = Load16(data + 4);
  const uint8_t op = static_cast<uint8_t>(data[6]);
  const uint8_t flags = static_cast<uint8_t>(data[7]);
  const uint64_t correlation_id = Load64(data + 8);
  const uint32_t total_length = Load32(data + 16);
  const uint32_t key_length = Load32(data + 20);
  const uint32_t value_length = Load32(data + 24);
  const uint32_t payload_offset = Load32(data + 28);
  const uint32_t reserved0 = Load32(data + 32);
  const uint32_t reserved1 = Load32(data + 36);
  const uint64_t trace_id = Load64(data + 40);

  if (version != kNativeWireVersion) {
    if (error != nullptr) {
      *error = "unsupported NoFDB native request version";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (!IsValidOp(op)) {
    if (error != nullptr) {
      *error = "unsupported NoFDB native operation";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (reserved0 != 0 || reserved1 != 0) {
    if (error != nullptr) {
      *error = "NoFDB native request reserved fields must be zero";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (total_length > max_body_size ||
      total_length < kNoFDBNativeRequestHeaderSize ||
      payload_offset < kNoFDBNativeRequestHeaderSize ||
      payload_offset > total_length ||
      key_length > total_length - payload_offset ||
      value_length > total_length - payload_offset - key_length) {
    if (error != nullptr) {
      *error = "invalid NoFDB native request length";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (op == static_cast<uint8_t>(kNoFDBNativePut) && value_length == 0) {
    if (error != nullptr) {
      *error = "NoFDB native PUT request misses value";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (op != static_cast<uint8_t>(kNoFDBNativePut) && value_length != 0) {
    if (error != nullptr) {
      *error = "NoFDB native GET/DELETE/CONTROL request must not carry value";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (available < total_length) {
    return NoFDBNativeDecodeResult::kNeedMore;
  }

  request->correlation_id = correlation_id;
  request->trace_id = trace_id;
  request->op = static_cast<NoFDBNativeOp>(op);
  request->key = ROCKSDB_NAMESPACE::Slice(data + payload_offset, key_length);
  request->value = ROCKSDB_NAMESPACE::Slice(data + payload_offset + key_length,
                                            value_length);
  request->total_length = total_length;
  request->payload_offset = payload_offset;
  request->prepared_wal_payload =
      (flags & kNoFDBNativeFlagPreparedWALPayload) != 0;
  request->rpc_replica_forwarded =
      (flags & kNoFDBNativeFlagRpcReplicaForwarded) != 0;
  const uint8_t known_flags = kNoFDBNativeFlagPreparedWALPayload |
                              kNoFDBNativeFlagRpcReplicaForwarded;
  if ((flags & ~known_flags) != 0) {
    if (error != nullptr) {
      *error = "NoFDB native request contains unknown flags";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (request->prepared_wal_payload &&
      op != static_cast<uint8_t>(kNoFDBNativePut)) {
    if (error != nullptr) {
      *error = "prepared WAL native request is only valid for PUT";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (request->prepared_wal_payload &&
      payload_offset != kNoFDBNativePreparedWALPayloadOffset) {
    if (error != nullptr) {
      *error = "prepared WAL native request uses invalid payload offset";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  *consumed = total_length;
  return NoFDBNativeDecodeResult::kFrame;
}

NoFDBNativeDecodeResult TryDecodeNoFDBNativeResponse(
    char* data, size_t available, size_t max_body_size,
    NoFDBNativeResponseView* response, size_t* consumed, std::string* error) {
  if (consumed != nullptr) {
    *consumed = 0;
  }
  if (data == nullptr || response == nullptr || consumed == nullptr) {
    if (error != nullptr) {
      *error = "invalid native response decode output";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  const size_t prefix = available < sizeof(kResponseMagic)
                            ? available
                            : sizeof(kResponseMagic);
  if (prefix > 0 && std::memcmp(data, kResponseMagic, prefix) != 0) {
    if (error != nullptr) {
      *error = "NoFDB native response magic mismatch";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (available < kNoFDBNativeResponseHeaderSize) {
    return NoFDBNativeDecodeResult::kNeedMore;
  }

  const uint16_t version = Load16(data + 4);
  const uint16_t flags = Load16(data + 6);
  const uint64_t correlation_id = Load64(data + 8);
  const uint32_t total_length = Load32(data + 16);
  const uint32_t status_code = Load32(data + 20);
  const uint32_t value_length = Load32(data + 24);
  const uint32_t status_text_length = Load32(data + 28);
  const uint64_t server_receive_ns = Load64(data + 32);
  const uint64_t server_reply_ns = Load64(data + 40);

  if (version != kNativeWireVersion || flags != 0) {
    if (error != nullptr) {
      *error = "invalid NoFDB native response header";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (total_length > max_body_size ||
      total_length < kNoFDBNativeResponseHeaderSize ||
      value_length > total_length - kNoFDBNativeResponseHeaderSize ||
      status_text_length >
          total_length - kNoFDBNativeResponseHeaderSize - value_length) {
    if (error != nullptr) {
      *error = "invalid NoFDB native response length";
    }
    return NoFDBNativeDecodeResult::kProtocolError;
  }
  if (available < total_length) {
    return NoFDBNativeDecodeResult::kNeedMore;
  }

  response->correlation_id = correlation_id;
  response->status_code = status_code;
  response->value =
      ROCKSDB_NAMESPACE::Slice(data + kNoFDBNativeResponseHeaderSize,
                               value_length);
  response->status_text = ROCKSDB_NAMESPACE::Slice(
      data + kNoFDBNativeResponseHeaderSize + value_length,
      status_text_length);
  response->total_length = total_length;
  response->server_receive_ns = server_receive_ns;
  response->server_reply_ns = server_reply_ns;
  *consumed = total_length;
  return NoFDBNativeDecodeResult::kFrame;
}

ROCKSDB_NAMESPACE::Status EncodeNoFDBNativeRequestToBuffer(
    NoFDBNativeOp op, uint64_t correlation_id, uint64_t trace_id,
    const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value, bool prepared_wal_payload,
    char* out, size_t capacity, size_t* encoded_size) {
  return EncodeNoFDBNativeRequestToBuffer(
      op, correlation_id, trace_id, key, value, prepared_wal_payload, false,
      out, capacity, encoded_size);
}

ROCKSDB_NAMESPACE::Status EncodeNoFDBNativeRequestToBuffer(
    NoFDBNativeOp op, uint64_t correlation_id, uint64_t trace_id,
    const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value, bool prepared_wal_payload,
    bool rpc_replica_forwarded, char* out, size_t capacity,
    size_t* encoded_size) {
  if (out == nullptr || encoded_size == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid native request output");
  }
  *encoded_size = 0;
  if (!IsValidOp(static_cast<uint8_t>(op))) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid native request op");
  }
  if (op == kNoFDBNativePut && value.empty()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "native PUT request requires value");
  }
  if (op != kNoFDBNativePut && !value.empty()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "native GET/DELETE/CONTROL request must not include value");
  }
  if (key.size() > std::numeric_limits<uint32_t>::max() ||
      value.size() > std::numeric_limits<uint32_t>::max()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "native request key/value exceeds uint32");
  }

  const uint32_t payload_offset =
      prepared_wal_payload ? kNoFDBNativePreparedWALPayloadOffset
                           : kNoFDBNativeRequestHeaderSize;
  const uint64_t total64 =
      static_cast<uint64_t>(payload_offset) + key.size() + value.size();
  if (total64 > capacity || total64 > std::numeric_limits<uint32_t>::max()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "native request exceeds output capacity");
  }

  const uint32_t total_length = static_cast<uint32_t>(total64);
  uint8_t flags = 0;
  if (prepared_wal_payload) {
    flags |= kNoFDBNativeFlagPreparedWALPayload;
  }
  if (rpc_replica_forwarded) {
    flags |= kNoFDBNativeFlagRpcReplicaForwarded;
  }
  std::memset(out, 0, total_length);
  std::memcpy(out, kRequestMagic, sizeof(kRequestMagic));
  Store16(out + 4, kNativeWireVersion);
  out[6] = static_cast<char>(static_cast<uint8_t>(op));
  out[7] = static_cast<char>(flags);
  Store64(out + 8, correlation_id);
  Store32(out + 16, total_length);
  Store32(out + 20, static_cast<uint32_t>(key.size()));
  Store32(out + 24, static_cast<uint32_t>(value.size()));
  Store32(out + 28, payload_offset);
  Store32(out + 32, 0);
  Store32(out + 36, 0);
  Store64(out + 40, trace_id);
  if (!key.empty()) {
    std::memcpy(out + payload_offset, key.data(), key.size());
  }
  if (!value.empty()) {
    std::memcpy(out + payload_offset + key.size(), value.data(),
                value.size());
  }
  *encoded_size = total_length;
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status EncodeNoFDBNativeResponseToBuffer(
    uint64_t correlation_id, const ROCKSDB_NAMESPACE::Status& status,
    const ROCKSDB_NAMESPACE::Slice& value, char* out, size_t capacity,
    size_t* encoded_size, uint64_t server_receive_ns,
    uint64_t server_reply_ns) {
  if (out == nullptr || encoded_size == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid native response output");
  }
  *encoded_size = 0;
  const std::string status_text = status.ok() ? std::string() : status.ToString();
  if (value.size() > std::numeric_limits<uint32_t>::max() ||
      status_text.size() > std::numeric_limits<uint32_t>::max()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "native response payload exceeds uint32");
  }
  const uint32_t value_length = static_cast<uint32_t>(value.size());
  const uint32_t status_length = static_cast<uint32_t>(status_text.size());
  const uint32_t total_length =
      kNoFDBNativeResponseHeaderSize + value_length + status_length;
  if (total_length > capacity) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "native response exceeds output capacity");
  }

  std::memcpy(out, kResponseMagic, sizeof(kResponseMagic));
  Store16(out + 4, kNativeWireVersion);
  Store16(out + 6, 0);
  Store64(out + 8, correlation_id);
  Store32(out + 16, total_length);
  Store32(out + 20, StatusCode(status));
  Store32(out + 24, value_length);
  Store32(out + 28, status_length);
  Store64(out + 32, server_receive_ns);
  Store64(out + 40, server_reply_ns);
  if (value_length != 0) {
    std::memcpy(out + kNoFDBNativeResponseHeaderSize, value.data(),
                value_length);
  }
  if (status_length != 0) {
    std::memcpy(out + kNoFDBNativeResponseHeaderSize + value_length,
                status_text.data(), status_length);
  }
  *encoded_size = total_length;
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status EncodeNoFDBNativeResponse(
    uint64_t correlation_id, const ROCKSDB_NAMESPACE::Status& status,
    const ROCKSDB_NAMESPACE::Slice& value, std::string* out,
    uint64_t server_receive_ns, uint64_t server_reply_ns) {
  if (out == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid native response output");
  }
  const std::string status_text = status.ok() ? std::string() : status.ToString();
  if (value.size() > std::numeric_limits<uint32_t>::max() ||
      status_text.size() > std::numeric_limits<uint32_t>::max()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "native response payload exceeds uint32");
  }
  const uint32_t total_length =
      kNoFDBNativeResponseHeaderSize +
      static_cast<uint32_t>(value.size() + status_text.size());
  out->assign(total_length, '\0');
  size_t encoded = 0;
  ROCKSDB_NAMESPACE::Status encode_status = EncodeNoFDBNativeResponseToBuffer(
      correlation_id, status, value, &(*out)[0], out->size(), &encoded,
      server_receive_ns, server_reply_ns);
  if (!encode_status.ok()) {
    out->clear();
    return encode_status;
  }
  out->resize(encoded);
  return ROCKSDB_NAMESPACE::Status::OK();
}

}  // namespace nofdb_rpc
