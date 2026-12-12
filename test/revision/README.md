# Revision Tests

This directory contains test and experiment runners for the TACO revision task.

It is intentionally separate from `test/evaluation/`. Revision runners must
source `setup/revision/config.cloudlab` and must not source evaluation configs.

## Planned Subprojects

| Directory | Purpose | Status |
| --- | --- | --- |
| `common/` | Shared revision runner helpers. | Initialized |
| `01_replicated_bdev_feasibility_validation/` | Compile/runtime/ext4/BlobFS/recovery validation for replicated bdev feasibility. | Has existing validation stages |
| `02_rocksdb_replicated_block_motivation/` | YCSB/RocksDB latency and throughput scaling experiment for the paper motivation. | Initialized |

## Rules

1. Source `setup/revision/config.cloudlab`.
2. Use only node4-node7 for revision experiments.
3. Use only `192.168.1.5-8` for data-plane traffic.
4. Do not copy scripts from `test/evaluation/` without renaming and auditing task ownership.
5. Follow `doc/revision/data_test_plot_contract.md`.
6. Store per-iteration temporary scripts under `test/revision/<experiment_id>/iterations/<iteration_id>/`.
7. Stable scripts may be promoted to `stages/` or `tools/`.

## Data Output Rule

Runners should write experiment outputs to:

```text
data/revision/<experiment_id>/iterations/<iteration_id>/
```

Paper-facing data must be promoted separately into:

```text
data/revision/<experiment_id>/paper_current/
```
