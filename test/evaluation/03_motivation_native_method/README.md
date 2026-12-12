# 03 Motivation Native Method Test Harness

`run_1k_kv_rerun.sh` is a targeted rerun entry point for the 1 KiB KV update.
It intentionally reruns only the RocksDB/ext4 and RocksDB/BlobFS paths, then
promotes the resulting plot-ready CSVs into evaluation 03 `paper_current` while
retaining the direct rep-bdev block baseline.

Current revision sources:

| Component | Revision source |
| --- | --- |
| Latency/WAL sync evidence | `test/revision/02_rocksdb_replicated_block_motivation/` |
| Concurrency scaling | `test/revision/02_rocksdb_replicated_block_motivation/stages/03_concurrency_scaling_formal.sh` |

Rerun command:

```sh
test/evaluation/03_motivation_native_method/run_1k_kv_rerun.sh 20260709_eval03_1k_kv_r01
```

Default rerun policy:

- KV size is fixed to 1 KiB total (`key_size=24`, `value_size=1000`).
- Scaling is limited to `threads=1 2 3 4`.
- The direct replicated-bdev rows are retained from existing paper-current
  data because they are 4 KiB block results, not KV results.
- The wrapper sets
  `NOFDB_REVISION_NODE_POOL_OVERRIDE=eval-node0-node3` by default. This keeps
  the transport as NVMe-oF RDMA, but uses the currently stable node0-node2
  revision gate after node4-node7 repeatedly triggered mlx5 fatal recovery
  during SPDK RDMA target startup on 2026-07-09.
- The wrapper disables the legacy per-point RDMA recovery helper for scaling
  by default; explicit preflight should validate the pool before launch.

Future migration should add stages under `stages/` and wire them through the
shared `test/evaluation/common/eval_common.sh` contract.
