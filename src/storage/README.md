# NoFDB Storage Boundary

This directory contains storage-boundary code that is separated from the
modified RocksDB fork.

## Layout

```text
src/storage/
  nofdb_engine/      io-only migration copy of the NoF replication engine
  replicated_bdev/   reviewer-baseline-only replicated block-device core
  rocksdb_env_monitor/ baseline-only RocksDB Env latency instrumentation
```

The production NoFDB storage implementation still lives primarily inside the
modified RocksDB fork:

```text
deps/rocksdb-nofdb/db/nofdb/
```

`nofdb_engine/` is for analyzing and eventually extracting the NoF replication
path. It must not include WAL, SSTable, manifest, space allocation, version, or
compaction management code.

`replicated_bdev/` is a separate generic block-level replication baseline for
the TACO revision experiments. It must not depend on `nofdb_engine/` or the
NoFDB LSM-aware implementation in `deps/rocksdb-nofdb/db/nofdb/`.

`rocksdb_env_monitor/` is a baseline-only measurement helper for revision
experiments. It instruments RocksDB Env calls in the POSIX/ext4 baseline and is
not part of the NoFDB storage engine.
