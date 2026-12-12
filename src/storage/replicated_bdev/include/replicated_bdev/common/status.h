#ifndef REPLICATED_BDEV_COMMON_STATUS_H
#define REPLICATED_BDEV_COMMON_STATUS_H

#include <string>

namespace replicated_bdev {

enum class StatusCode {
  kOk = 0,
  kInvalidArgument,
  kNoReplica,
  kIoError,
  kUnsupported,
};

class Status {
 public:
  Status() = default;
  Status(StatusCode code, std::string message);

  static Status Ok();
  static Status InvalidArgument(std::string message);
  static Status NoReplica(std::string message);
  static Status IoError(std::string message);
  static Status Unsupported(std::string message);

  bool ok() const { return code_ == StatusCode::kOk; }
  StatusCode code() const { return code_; }
  const std::string& message() const { return message_; }

 private:
  StatusCode code_ = StatusCode::kOk;
  std::string message_;
};

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_COMMON_STATUS_H
