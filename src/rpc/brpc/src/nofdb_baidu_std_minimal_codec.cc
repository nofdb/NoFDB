#include "nofdb_baidu_std_minimal_codec.h"

#include <arpa/inet.h>

#include <cstring>

namespace nofdb_rpc {

namespace {

constexpr char kBaiduStdMagic[] = {'P', 'R', 'P', 'C'};
constexpr size_t kBaiduStdHeaderSize = 12;
constexpr int kCompressTypeNone = 0;
constexpr int kProtocolErrorCode = 1002;

uint32_t LoadNet32(const char* data) {
  uint32_t value = 0;
  std::memcpy(&value, data, sizeof(value));
  return ntohl(value);
}

void StoreNet32(char* data, uint32_t value) {
  value = htonl(value);
  std::memcpy(data, &value, sizeof(value));
}

void AppendHeaderAndMeta(std::string* out, const brpc::policy::RpcMeta& meta,
                         size_t payload_size) {
  const uint32_t meta_size = static_cast<uint32_t>(meta.ByteSizeLong());
  const uint32_t body_size =
      static_cast<uint32_t>(meta_size + payload_size);
  char header[kBaiduStdHeaderSize];
  std::memcpy(header, kBaiduStdMagic, sizeof(kBaiduStdMagic));
  StoreNet32(header + 4, body_size);
  StoreNet32(header + 8, meta_size);

  out->append(header, sizeof(header));
  const size_t meta_offset = out->size();
  out->resize(meta_offset + meta_size);
  meta.SerializeToArray(&(*out)[meta_offset], meta_size);
}

bool ServiceNameSupported(const std::string& service_name) {
  return service_name == "nofdb.DBService" || service_name == "DBService";
}

}  // namespace

NoFDBBaiduStdDecodeResult TryDecodeBaiduStdFrame(
    const char* data, size_t size, size_t max_body_size,
    NoFDBBaiduStdFrame* frame, size_t* consumed, std::string* error) {
  if (consumed != nullptr) {
    *consumed = 0;
  }
  if (frame == nullptr || consumed == nullptr) {
    if (error != nullptr) {
      *error = "invalid baidu_std decode output";
    }
    return NoFDBBaiduStdDecodeResult::kProtocolError;
  }
  const size_t prefix = size < sizeof(kBaiduStdMagic)
                            ? size
                            : sizeof(kBaiduStdMagic);
  if (prefix > 0 && std::memcmp(data, kBaiduStdMagic, prefix) != 0) {
    if (error != nullptr) {
      *error = "baidu_std PRPC magic mismatch";
    }
    return NoFDBBaiduStdDecodeResult::kProtocolError;
  }
  if (size < kBaiduStdHeaderSize) {
    return NoFDBBaiduStdDecodeResult::kNeedMore;
  }

  const uint32_t body_size = LoadNet32(data + 4);
  const uint32_t meta_size = LoadNet32(data + 8);
  if (body_size > max_body_size) {
    if (error != nullptr) {
      *error = "baidu_std body is larger than NoFDB owner limit";
    }
    return NoFDBBaiduStdDecodeResult::kProtocolError;
  }
  if (meta_size > body_size) {
    if (error != nullptr) {
      *error = "baidu_std meta_size is larger than body_size";
    }
    return NoFDBBaiduStdDecodeResult::kProtocolError;
  }
  const size_t total_size = kBaiduStdHeaderSize + body_size;
  if (size < total_size) {
    return NoFDBBaiduStdDecodeResult::kNeedMore;
  }

  frame->meta.Clear();
  frame->payload.clear();
  if (!frame->meta.ParseFromArray(data + kBaiduStdHeaderSize, meta_size)) {
    if (error != nullptr) {
      *error = "failed to parse baidu_std RpcMeta";
    }
    return NoFDBBaiduStdDecodeResult::kProtocolError;
  }
  frame->payload.assign(data + kBaiduStdHeaderSize + meta_size,
                        body_size - meta_size);
  *consumed = total_size;
  return NoFDBBaiduStdDecodeResult::kFrame;
}

bool DecodeNoFDBDBRequest(const NoFDBBaiduStdFrame& frame,
                          NoFDBBaiduStdRequestContext* request,
                          std::string* error) {
  if (request == nullptr) {
    if (error != nullptr) {
      *error = "invalid NoFDB DBRequest output";
    }
    return false;
  }
  const brpc::policy::RpcMeta& meta = frame.meta;
  if (!meta.has_request()) {
    if (error != nullptr) {
      *error = "baidu_std frame has no request meta";
    }
    return false;
  }
  const brpc::policy::RpcRequestMeta& request_meta = meta.request();
  if (!ServiceNameSupported(request_meta.service_name()) ||
      request_meta.method_name() != "SendRequest") {
    if (error != nullptr) {
      *error = "unsupported NoFDB baidu_std service or method";
    }
    return false;
  }
  if (meta.has_compress_type() &&
      meta.compress_type() != kCompressTypeNone) {
    if (error != nullptr) {
      *error = "compressed baidu_std request is unsupported";
    }
    return false;
  }
  if (meta.has_attachment_size() && meta.attachment_size() != 0) {
    if (error != nullptr) {
      *error = "baidu_std attachment is unsupported";
    }
    return false;
  }
  if (meta.has_stream_settings()) {
    if (error != nullptr) {
      *error = "baidu_std streaming is unsupported";
    }
    return false;
  }
  if (!meta.authentication_data().empty()) {
    if (error != nullptr) {
      *error = "baidu_std authentication data is unsupported";
    }
    return false;
  }
  if (!meta.user_fields().empty()) {
    if (error != nullptr) {
      *error = "baidu_std user fields are unsupported";
    }
    return false;
  }

  request->correlation_id =
      meta.has_correlation_id() ? meta.correlation_id() : 0;
  request->request.Clear();
  if (!request->request.ParseFromString(frame.payload)) {
    if (error != nullptr) {
      *error = "failed to parse NoFDB DBRequest payload";
    }
    return false;
  }
  if (!request->request.has_key() || !request->request.has_type()) {
    if (error != nullptr) {
      *error = "NoFDB DBRequest misses required key/type";
    }
    return false;
  }
  switch (request->request.type()) {
    case nofdb::GET:
    case nofdb::DELETE:
      return true;
    case nofdb::PUT:
      if (request->request.has_value()) {
        return true;
      }
      if (error != nullptr) {
        *error = "NoFDB PUT request misses value";
      }
      return false;
    default:
      if (error != nullptr) {
        *error = "unsupported NoFDB DBRequest operation";
      }
      return false;
  }
}

std::string EncodeNoFDBDBReply(int64_t correlation_id,
                               const nofdb::DBReply& reply) {
  std::string payload;
  reply.SerializeToString(&payload);

  brpc::policy::RpcMeta meta;
  meta.mutable_response()->set_error_code(0);
  meta.set_correlation_id(correlation_id);
  meta.set_compress_type(kCompressTypeNone);

  std::string out;
  out.reserve(kBaiduStdHeaderSize + meta.ByteSizeLong() + payload.size());
  AppendHeaderAndMeta(&out, meta, payload.size());
  out.append(payload);
  return out;
}

std::string EncodeNoFDBBaiduStdError(int64_t correlation_id, int error_code,
                                     const std::string& error_text) {
  brpc::policy::RpcMeta meta;
  meta.mutable_response()->set_error_code(
      error_code == 0 ? kProtocolErrorCode : error_code);
  meta.mutable_response()->set_error_text(error_text);
  meta.set_correlation_id(correlation_id);
  meta.set_compress_type(kCompressTypeNone);

  std::string out;
  out.reserve(kBaiduStdHeaderSize + meta.ByteSizeLong());
  AppendHeaderAndMeta(&out, meta, 0);
  return out;
}

}  // namespace nofdb_rpc
