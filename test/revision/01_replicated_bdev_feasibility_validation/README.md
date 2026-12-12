# 01 Replicated Bdev Feasibility Validation

This directory contains third-round test runners for the revision replicated
bdev feasibility-validation experiment.

Current status: SPDK malloc-bdev smoke, per-node data-disk preflight,
NVMe-oF/RDMA smoke, bdev performance gate, ext4/BlobFS access-path checks, and
recovery gates have existing iteration records. The historical NVMe-oF/TCP
smoke is not a formal revision gate. New RocksDB motivation workloads are
managed under `test/revision/02_rocksdb_replicated_block_motivation/`.

Planned scope:

1. Build and compile smoke.
2. SPDK bdev create/delete smoke.
3. read/write/flush smoke.
4. bdev gate preflight pipeline.
5. NVMe-oF/RDMA smoke.
6. bdev performance gate: run NVMe and NVMe-oF lanes in parallel on disjoint devices, then run replicated_bdev alone.
7. ext4 path smoke.
8. BlobFS path feasibility/smoke.
9. metrics correctness checks.

## Management Docs

```text
doc/revision/experiments/01_replicated_bdev_feasibility_validation/
```

## Data Paths

Iteration outputs:

```text
data/revision/01_replicated_bdev_feasibility_validation/iterations/<iteration_id>/
```

Paper-current outputs:

```text
data/revision/01_replicated_bdev_feasibility_validation/paper_current/
```

## Script Promotion Rule

Temporary scripts start in `iterations/<iteration_id>/`. Stable scripts move to
`stages/` or `tools/` after the corresponding doc iteration records the
validation result.
