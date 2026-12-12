# NoFDB Full-RPC Runner

This directory contains the experiment-04 copy of the NoFDB full-RPC TCP/RDMA
runner originally developed under `test/nofdb/verification/full_rpc/`.

The runner writes new results under:

```text
data/evaluation/04_overall_performance/raw/<run-id>/
```

Default config:

```text
test/evaluation/04_overall_performance/config.nofdb_full_rpc.cloudlab
```

The imported temporary preview data came from OPT-0014 with CPU monitoring
disabled. Formal experiment-04 reruns must enable process-level server CPU
monitoring so `server_cpu_utilization_percent` can be populated.
