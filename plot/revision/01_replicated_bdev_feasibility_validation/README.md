# 01 Replicated Bdev Feasibility Validation Plots

This directory contains local plot scripts and outputs for the replicated bdev
feasibility-validation experiment.

Current status: preflight pipeline, r46 latency smoke/debug plots, and r48
sampled per-request trace debug plots generated. Only
`paper_current/figures/bdev_method_iops_comparison.pdf` is currently a
paper-current candidate; r46/r48 debug outputs are not formal paper data.

## Input

```text
data/revision/01_replicated_bdev_feasibility_validation/paper_current/
```

## Output

Final PDF figures:

```text
plot/revision/01_replicated_bdev_feasibility_validation/paper_current/figures/
```

Generated tables:

```text
plot/revision/01_replicated_bdev_feasibility_validation/paper_current/tables/
```

## Preflight Output

The following files verify the local plotting pipeline only:

```text
paper_current/figures/preflight_pipeline_check.pdf
paper_current/scratch_svg/preflight_pipeline_check.svg
```

They are not formal paper figures.

Temporary SVG:

```text
plot/revision/01_replicated_bdev_feasibility_validation/paper_current/scratch_svg/
```

## Iteration Debug Output

r46 latency distribution smoke/debug output:

```text
plot/revision/01_replicated_bdev_feasibility_validation/iterations/20260611_r46_ext4_rocksdb_1k_breakdown_readcheck/figures/ext4_rocksdb_latency_distribution.pdf
plot/revision/01_replicated_bdev_feasibility_validation/iterations/20260611_r46_ext4_rocksdb_1k_breakdown_readcheck/scratch_svg/ext4_rocksdb_latency_distribution.svg
plot/revision/01_replicated_bdev_feasibility_validation/iterations/20260611_r46_ext4_rocksdb_1k_breakdown_readcheck/tables/ext4_rocksdb_latency_distribution_summary.csv
```

r48 sampled per-request trace debug output:

```text
plot/revision/01_replicated_bdev_feasibility_validation/iterations/20260611_r48_ext4_rocksdb_per_request_trace_sampled/figures/per_request_latency_breakdown.pdf
plot/revision/01_replicated_bdev_feasibility_validation/iterations/20260611_r48_ext4_rocksdb_per_request_trace_sampled/scratch_svg/per_request_latency_breakdown.svg
plot/revision/01_replicated_bdev_feasibility_validation/iterations/20260611_r48_ext4_rocksdb_per_request_trace_sampled/tables/per_request_latency_breakdown_requests.csv
plot/revision/01_replicated_bdev_feasibility_validation/iterations/20260611_r48_ext4_rocksdb_per_request_trace_sampled/tables/per_request_latency_breakdown_percentiles.csv
```
