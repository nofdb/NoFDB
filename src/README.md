# NoFDB Source

This tree contains NoFDB-owned source code.

## Layout

```text
src/
  proto/        brpc/protobuf service definitions
  rpc/brpc/     NoFDB brpc client, server, and build targets
  monitor/      brpc monitor/control-plane implementation
  storage/      storage-engine boundary work and revision baseline engines
```

The production NoFDB storage implementation still lives primarily under
`deps/rocksdb-nofdb/db/nofdb/` because it is compiled as part of the modified
RocksDB fork.

New storage-boundary work under `src/storage/` is kept separate from the fork:

- `nofdb_engine/` contains an io-only migration copy of the NoF replication
  engine for analysis and future extraction work.
- `replicated_bdev/` contains the reviewer-baseline-only replicated block
  device core and must not depend on NoFDB LSM-aware code.

gRPC source paths are intentionally excluded from this migration round.
