# 06 YCSB Twitter Workloads Test Harness

Current runnable entry points:

```text
./run_ycsb.sh --config config.smoke_10k_tcp_pool.cloudlab --run-id <id>
./run_ycsb.sh --config config.smoke_10k_rdma_pool.cloudlab --run-id <id>
./smoke_ycsb.sh <run-prefix>
```

The Experiment 06 plan is documented under:

```text
doc/evaluation/06_ycsb_twitter_workloads/
```

Do not add a generic `run.sh`. Evaluation 06 uses separate YCSB and Twitter
entry points.

YCSB loads once and then runs A/B/C/D/F sequentially against the loaded dataset.
The Twitter entry point is still intentionally blocked until trace staging is
implemented.
