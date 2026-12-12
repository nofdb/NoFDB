# Revision Plots

This directory contains plotting scripts and figure outputs for the TACO
revision task.

It is intentionally separate from `plot/evaluation/`. Revision plots should be
generated only from revision experiment outputs and evidence records.

## Planned Layout

| Directory | Purpose |
| --- | --- |
| `common/` | Shared plotting helpers. |
| `01_replicated_bdev_feasibility_validation/` | Plots for replicated bdev feasibility validation. |
| `02_rocksdb_replicated_block_motivation/` | Plots for the RocksDB replicated block motivation experiment. |

## Rules

1. Follow `doc/revision/plot_policy.md`.
2. Read only from `data/revision/<experiment_id>/paper_current/`.
3. Generate final paper-facing figures as PDF.
4. Temporary SVG files are allowed only under each experiment's `paper_current/scratch_svg/`.
5. Do not read per-iteration raw/metrics data directly from plot scripts.
6. Track plotting source code and Markdown documentation, but keep generated
   CSV, TSV, PDF, PNG, and SVG files out of Git.
