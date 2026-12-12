# RocksDB Env Monitor

Baseline-only RocksDB Env latency instrumentation for revision experiments.

| Path | Purpose |
| --- | --- |
| `include/rocksdb_env_monitor/` | Public monitor and instrumented Env interfaces. |
| `src/` | Low-overhead fixed-bucket latency counters and EnvWrapper implementation. |

This code is used to measure POSIX/ext4 RocksDB Env-boundary latency in the
replicated-bdev baseline. It is not part of the NoFDB storage engine.
