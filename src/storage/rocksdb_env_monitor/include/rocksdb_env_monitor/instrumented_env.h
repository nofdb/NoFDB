#ifndef NOFDB_STORAGE_ROCKSDB_ENV_MONITOR_INSTRUMENTED_ENV_H
#define NOFDB_STORAGE_ROCKSDB_ENV_MONITOR_INSTRUMENTED_ENV_H

#include "rocksdb_env_monitor/env_latency_monitor.h"

#include <memory>

#include <rocksdb/env.h>

namespace rocksdb_env_monitor {

std::unique_ptr<rocksdb::Env> NewInstrumentedEnv(
    rocksdb::Env* target, std::shared_ptr<EnvLatencyMonitor> monitor);

std::unique_ptr<rocksdb::Env> NewInstrumentedEnv(
    std::unique_ptr<rocksdb::Env> target,
    std::shared_ptr<EnvLatencyMonitor> monitor);

}  // namespace rocksdb_env_monitor

#endif  // NOFDB_STORAGE_ROCKSDB_ENV_MONITOR_INSTRUMENTED_ENV_H
