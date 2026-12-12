#include "replicated_bdev/common/status.h"

#include <utility>

namespace replicated_bdev {

Status::Status(StatusCode code, std::string message)
    : code_(code), message_(std::move(message)) {}

Status Status::Ok() { return Status(); }

Status Status::InvalidArgument(std::string message) {
  return Status(StatusCode::kInvalidArgument, std::move(message));
}

Status Status::NoReplica(std::string message) {
  return Status(StatusCode::kNoReplica, std::move(message));
}

Status Status::IoError(std::string message) {
  return Status(StatusCode::kIoError, std::move(message));
}

Status Status::Unsupported(std::string message) {
  return Status(StatusCode::kUnsupported, std::move(message));
}

}  // namespace replicated_bdev
