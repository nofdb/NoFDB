# Stages

Stable stage scripts for this experiment belong here.

Planned stages:

1. `01_bdev_gate_preflight_pipeline.sh`
2. `02_nvmf_rdma_smoke.sh`
3. `03_bdev_performance_gate.sh`
4. `04_ext4_rocksdb_smoke.sh`
5. `05_blobfs_rocksdb_direct_smoke.sh`
6. `06_replica_filesystem_recovery_gate.sh`

Implemented stages:

| Stage | Purpose | Formal data |
| --- | --- | --- |
| `01_bdev_gate_preflight_pipeline.sh` | Collect read-only CloudLab preflight metadata, download it locally, normalize locally, and trigger local plotting | No |
| `02_nvmf_rdma_smoke.sh` | Bootstrap RDMA-enabled SPDK, start three SPDK NVMe-oF/RDMA targets with per-node data BDFs, run node8 read-only bdevperf attach smoke, collect logs locally | No |
| `02_nvmf_tcp_smoke.sh` | Historical TCP-only debug smoke; disabled by default and not accepted as a revision gate | No |
| `03_bdev_performance_gate.sh` | Run the bdev gate baseline phase. It supports `baseline-pilot`, `baseline-full`, and `nvmf-remote-pilot`: NVMe lane on node11 can run in parallel with NVMe-oF/RDMA lane on node8-node10; replicated_bdev is intentionally not run in these modes | Pilot: No; Full: candidate only after manifest review |
| `04_ext4_rocksdb_smoke.sh` | Build/check native RocksDB 7.0.1 `db_bench`, expose `ReplicatedBdev0` through SPDK NBD, run 1 KiB RocksDB fill/read smoke, archive RocksDB config, and collect performance-breakdown raw metrics | No |
| `05_blobfs_rocksdb_direct_smoke.sh` | Build/check native RocksDB 7.0.1 YCSB BlobFS backend, run direct BlobFS Env on AIO or `ReplicatedBdev0`, and support `NOFDB_REVISION_BLOBFS_RUN_KIND=formal` with target window collectors | Formal mode: candidate only after manifest review |
| `06_replica_filesystem_recovery_gate.sh` | Run replica filesystem recovery by reusing the ext4/BlobFS source workload, then checking one selected replica disk with device safety checks, filesystem activation, RocksDB open timing, and open-only recovery metrics. Full key/value validation and YCSB recovery read are disabled for scale runs. | No |

## Hard Rules

1. NVMe-oF stages must use RDMA transport.
2. TCP is not allowed for formal smoke, performance gate, ext4, BlobFS, or paper data.
3. Real-device stages must use the per-node data BDF map from `setup/revision/config.cloudlab`.
4. RDMA stages must use the per-node internal RDMA device/netdev map from `setup/revision/config.cloudlab`; do not hardcode `mlx5_0`.
5. A fio bdev point passes only when the target direction has nonzero I/O, elapsed time is nonzero, and stderr has no SPDK/RDMA error.
6. The bdev performance gate must run the NVMe lane and NVMe-oF lane in parallel only when they use disjoint nodes/BDFs.
7. The replicated_bdev phase must start only after both baseline lanes finish, and it must not overlap with any other benchmark.
8. `04_ext4_rocksdb_smoke.sh` uses native RocksDB `v7.0.1` with the `evaluation03_rocksdb_options_1k_kv` config profile, builds SPDK 24.05 `spdk_tgt` through `make -C app/spdk_tgt`, and safely wipes only the configured data disk's stale filesystem signature before SPDK binding.
9. Every RocksDB run must archive its effective config under `raw/client/<path>/rocksdb_config/`, including common flags, workload args, `rocksdb_config_freeze.meta`, `OPTIONS-*`, and `LOG*`.
10. Every ext4/RocksDB smoke must archive raw performance-breakdown collectors under client and target `performance_breakdown/` directories.
11. `04_ext4_rocksdb_smoke.sh` must export `performance_breakdown/replicated_bdev_monitor/replicated_bdev_monitor_after.json` and `monitor_summary.tsv`.
12. Target-side after collectors may retry public SSH return code 255, but RPC/iostat/histogram failures remain hard collector failures.
13. `05_blobfs_rocksdb_direct_smoke.sh` formal mode is enabled only with `NOFDB_REVISION_BLOBFS_RUN_KIND=formal` and replicated mode; it writes client raw data under `raw/client/blobfs_direct_formal/`.
14. `06_replica_filesystem_recovery_gate.sh` must not wipe the selected recovery replica after the source workload; it may only reset the BDF to the kernel driver, probe signatures, optionally run diagnostic/repair `e2fsck`, mount, and validate the recovered RocksDB image.
15. Recovery timing for ext4 must report `fs_mount_ms`, `db_open_ms`, `recovery_open_ms`, and normalized `recovery_open_attribution.csv` with only `fs_open` and `db_open` segments. Full validation scan and YCSB recovery read are disabled for scale runs.
16. BlobFS record-scale recovery uses separate cache sizes: source prefill uses `NOFDB_REVISION_BLOBFS_CACHE_SIZE_MB=2048` for stability, while recovery open uses `NOFDB_REVISION_BLOBFS_RECOVERY_CACHE_SIZE_MB=256` so large cache-pool initialization is not folded into the plotted recovery-open cost.
17. Ext4 clean-stop recovery must use `NOFDB_REVISION_EXT4_PRE_MOUNT_FSCK=none` by default. `e2fsck` is only a diagnostic or repair path; timed mount must first run `sync`, `blockdev --flushbufs`, and `drop_caches=3`.
18. Recovery result collection excludes BlobFS checker binaries and supports `NOFDB_REVISION_RECOVERY_GATE_COLLECT_ONLY=true` / `NOFDB_REVISION_RECOVERY_GATE_NORMALIZE_ONLY=true` for recovering local metrics when remote execution has already completed.
