#ifndef REPLICATED_BDEV_OPERATION_IO_RESULT_H
#define REPLICATED_BDEV_OPERATION_IO_RESULT_H

#include <cstddef>

#include "replicated_bdev/common/status.h"
#include "replicated_bdev/common/types.h"

namespace replicated_bdev {

enum class OperationKind {
  kRead = 0,
  kWrite,
  kFlush,
  kWriteZeroes,
  kUnmap,
};

constexpr std::size_t kOperationKindCount = 5;

struct IoResult {
  OperationKind kind = OperationKind::kRead;
  Status status;
  ByteCount user_bytes = 0;
  ByteCount replicated_bytes = 0;
  std::uint64_t latency_ns = 0;
};

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_OPERATION_IO_RESULT_H
