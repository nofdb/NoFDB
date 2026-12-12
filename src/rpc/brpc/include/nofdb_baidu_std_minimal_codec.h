#ifndef NOFDB_BAIDU_STD_MINIMAL_CODEC_H
#define NOFDB_BAIDU_STD_MINIMAL_CODEC_H

#include <cstddef>
#include <cstdint>
#include <string>

#include "brpc/policy/baidu_rpc_meta.pb.h"
#include "db.pb.h"

namespace nofdb_rpc {

enum class NoFDBBaiduStdDecodeResult {
  kNeedMore = 0,
  kFrame = 1,
  kProtocolError = 2,
};

struct NoFDBBaiduStdFrame {
  brpc::policy::RpcMeta meta;
  std::string payload;
};

struct NoFDBBaiduStdRequestContext {
  int64_t correlation_id = 0;
  nofdb::DBRequest request;
};

NoFDBBaiduStdDecodeResult TryDecodeBaiduStdFrame(
    const char* data, size_t size, size_t max_body_size,
    NoFDBBaiduStdFrame* frame, size_t* consumed, std::string* error);

bool DecodeNoFDBDBRequest(const NoFDBBaiduStdFrame& frame,
                          NoFDBBaiduStdRequestContext* request,
                          std::string* error);

std::string EncodeNoFDBDBReply(int64_t correlation_id,
                               const nofdb::DBReply& reply);

std::string EncodeNoFDBBaiduStdError(int64_t correlation_id, int error_code,
                                     const std::string& error_text);

}  // namespace nofdb_rpc

#endif  // NOFDB_BAIDU_STD_MINIMAL_CODEC_H
