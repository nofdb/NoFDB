# Plot Scripts

Plot scripts for this experiment belong here.

Rules:

1. Paper-facing scripts read only from `data/revision/01_replicated_bdev_feasibility_validation/paper_current/`.
2. Diagnostic smoke scripts may read from `data/revision/01_replicated_bdev_feasibility_validation/iterations/<iteration_id>/`, but their outputs must stay under matching `plot/revision/.../iterations/<iteration_id>/`.
3. Generate final paper-facing figures as PDF.
4. Generate temporary SVG only under matching `scratch_svg/`.
5. Run locally after CloudLab data has been downloaded to `data/revision/`.

Current scripts:

| Script | Purpose | Formal data |
| --- | --- | --- |
| `plot_preflight_pipeline.py` | Verify local paper_current-to-PDF/SVG plotting pipeline | No |
| `plot_ext4_rocksdb_latency_distribution.py` | Draw r46 ext4/RocksDB smoke latency CDF from RocksDB stdout and SPDK histogram raw data | No |
| `plot_replicated_bdev_attribution_monitor.py` | Draw replicated_bdev parent/critical-child/overhead/fanout CDF from monitor JSON | No |
