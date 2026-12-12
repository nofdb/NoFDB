#ifndef REPLICATED_BDEV_COMMON_TYPES_H
#define REPLICATED_BDEV_COMMON_TYPES_H

#include <cstddef>
#include <cstdint>

namespace replicated_bdev {

using DeviceOffset = std::uint64_t;
using DeviceSize = std::uint64_t;
using ReplicaId = std::uint32_t;
using ByteCount = std::uint64_t;

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_COMMON_TYPES_H
