# 04 Overall Performance

Entry point:

```bash
./run.sh --dry-run
```

`stages/run_nofdb.sh` runs the NoFDB YCSB matrix through the shared CloudLab helper.
`stages/run_baselines.sh` is configured through `NOFDB_EVAL_BASELINE_COMMANDS` for Cassandra, DEPART, RubbleDB, or other baseline runners.

Current baseline thread sweep:

```text
1, 2, 4, 8, 16
```

Use the fixed-total anchor config for the current paper matrix:

```bash
./run.sh --config ./config.baselines_fixed1m_anchor5.cloudlab --run-id <run-id>
```

Run three independent top-level run ids, then average them with:

```bash
python3 ../../../plot/evaluation/04_overall_performance/scripts/prepare_paper_current.py \
  --baseline-run-id <run-id-r01> \
  --baseline-run-id <run-id-r02> \
  --baseline-run-id <run-id-r03>
```

The top-level `run.sh` is synchronous. For a long matrix run, start it from
`tmux` or with `nohup`, redirect stdout/stderr to a driver log, and inspect
summaries periodically instead of streaming the full run through an interactive
AI session.

CPU note: new paper-current runs enable exact phase CPU accounting by default
through `test/evaluation/common/process_cpu_accounting.sh`. The raw output
should contain `*_cpu_accounting.tsv` files with user/system/total core-seconds;
legacy `*_process_cpu.csv` files are diagnostic fallback data.

Disk-mode note: Cassandra and DEPART use the configured filesystem data root
under `NOFDB_EVAL_PREWRITE_MOUNT_ROOT`, while RubbleDB repartitions the
approved data NVMe namespace for `/mnt/data` and SST partitions. The formal
baseline config enables `NOFDB_EVAL_BASELINE_REPAIR_DATA_ROOT=1`, so each
Cassandra/DEPART deploy first restores the approved data device to filesystem
mode and makes the data root writable by the experiment user. This is a fast
mode repair, not a full-disk prewrite.
