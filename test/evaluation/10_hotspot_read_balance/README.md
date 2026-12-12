# Evaluation 10 Camera-Ready Harness

This harness compares NoFDB RDMA throughput under uniform-random and exact
single-hot access for 100% READ and 100% UPDATE workloads.

The final matrix has 40 points: two workloads, two distributions, two cache
modes, and 1/2/4/8/16 client threads. Each cache mode is a separate complete
20-point campaign. Every point starts fresh servers and a fresh 1M-record load,
waits 30 seconds, then runs one 1M-operation measurement.

## Before The Testbed

```bash
./test/evaluation/10_hotspot_read_balance/run.sh --list-points
./test/evaluation/10_hotspot_read_balance/run.sh --local-checks
./test/evaluation/10_hotspot_read_balance/run.sh \
  --dry-run \
  --config ./test/evaluation/10_hotspot_read_balance/config.formal_rdma.cloudlab \
  --run-id 20260818_eval10_dryrun
```

## When The Testbed Is Ready

Run the 10K four-profile canary first:

```bash
./test/evaluation/10_hotspot_read_balance/run.sh \
  --config ./test/evaluation/10_hotspot_read_balance/config.canary_rdma.cloudlab \
  --run-id YYYYMMDD_eval10_random_single_hot_rdma_canary_rNN
```

Then run the formal campaign:

```bash
./test/evaluation/10_hotspot_read_balance/run.sh \
  --config ./test/evaluation/10_hotspot_read_balance/config.formal_rdma.cloudlab \
  --run-id YYYYMMDD_eval10_random_single_hot_rdma_formal_rNN
```

For the cache-off supplement, use:

```bash
./test/evaluation/10_hotspot_read_balance/run.sh \
  --config ./test/evaluation/10_hotspot_read_balance/config.canary_rdma_cacheoff.cloudlab \
  --run-id YYYYMMDD_eval10_random_single_hot_cacheoff_rdma_canary_rNN

./test/evaluation/10_hotspot_read_balance/run.sh \
  --config ./test/evaluation/10_hotspot_read_balance/config.formal_rdma_cacheoff.cloudlab \
  --run-id YYYYMMDD_eval10_random_single_hot_cacheoff_rdma_formal_rNN
```

Each formal pipeline normalizes exactly 20 valid points and produces a
run-local PDF and PNG. Promotion combines one complete cache-on input and one
complete cache-off input into the 40-point paper table. The exact command is
documented in `doc/evaluation/10_hotspot_read_balance/outputs.md`.

The old TCP configuration and R1 normalizer/plot scripts are retained only for
the frozen R1 experiment. They are not part of the camera-ready command path.
