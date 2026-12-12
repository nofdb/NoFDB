#ifndef REPLICATED_BDEV_SRC_SPDK_METRICS_REPLICATED_BDEV_METRICS_H
#define REPLICATED_BDEV_SRC_SPDK_METRICS_REPLICATED_BDEV_METRICS_H

#include <cstdint>

#include "replicated_bdev/common/types.h"
#include "replicated_bdev/operation/io_result.h"

namespace replicated_bdev {

struct ReplicatedBdevDevice;

void RecordSpdkBdevIoResult(ReplicatedBdevDevice* device,
                            OperationKind kind,
                            bool success,
                            ByteCount user_bytes,
                            ByteCount replicated_bytes,
                            std::uint64_t start_tsc);

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SRC_SPDK_METRICS_REPLICATED_BDEV_METRICS_H
