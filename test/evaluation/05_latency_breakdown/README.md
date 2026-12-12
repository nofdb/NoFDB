# 05 Latency Breakdown

Entry point:

```bash
./run.sh --dry-run
```

Current canary configs:

```bash
./run.sh --config ./config.cassandra_depart_latency_breakdown.cloudlab --run-id <run-id>
./run.sh --config ./config.rubbledb_latency_breakdown.cloudlab --run-id <run-id>
```

This harness writes to `data/evaluation/05_latency_breakdown/` and
`plot/evaluation/05_latency_breakdown/`. It must not be used for the experiment
04 overall performance matrix.
