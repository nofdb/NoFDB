#include "metrics/replicated_bdev_metrics.h"

#include "device/replicated_bdev_device.h"
#include "spdk/env.h"

namespace replicated_bdev {

namespace {

std::uint64_t TicksToNs(std::uint64_t ticks) {
  const auto hz = spdk_get_ticks_hz();
  if (hz == 0) {
    return 0;
  }
  return (ticks * 1000000000ULL) / hz;
}

}  // namespace

void RecordSpdkBdevIoResult(ReplicatedBdevDevice* device,
                            OperationKind kind,
                            bool success,
                            ByteCount user_bytes,
                            ByteCount replicated_bytes,
                            std::uint64_t start_tsc) {
  if (device == nullptr || !device->options.enable_metrics) {
    return;
  }

  IoResult result;
  result.kind = kind;
  result.status = success ? Status::Ok() : Status::IoError("SPDK bdev I/O failed");
  result.user_bytes = user_bytes;
  result.replicated_bytes = replicated_bytes;
  result.latency_ns = TicksToNs(spdk_get_ticks() - start_tsc);

  device->metrics.Record(result, device->options.replication.collect_latency);
}

}  // namespace replicated_bdev
