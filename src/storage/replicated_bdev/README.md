# Replicated Bdev Baseline Source

This directory contains baseline-only code for the final asynchronous SPDK
replicated bdev.

It must not depend on NoFDB or the migrated NoF engine.

## Layout

| Path | Purpose |
| --- | --- |
| `include/replicated_bdev/` | Public headers for shared helpers and SPDK baseline creation/deletion APIs. |
| `src/common/`, `src/config/`, `src/stats/` | Small shared helper implementations. |
| `src/spdk/` | Final asynchronous SPDK 24.05 virtual bdev implementation. |

The synchronous `BlockDevice` and `ReplicatedBlockDevice` abstractions were
removed because the final baseline must follow SPDK's asynchronous bdev I/O
model. The SPDK frontend now implements asynchronous read retry, write fan-out,
flush fan-out, completion aggregation, and latency/byte accounting directly.
