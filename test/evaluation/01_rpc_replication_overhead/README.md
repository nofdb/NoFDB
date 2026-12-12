# 01 RPC Replication Overhead

Canonical experiment id:

```text
01_rpc_replication_overhead
```

Entry point:

```bash
./run.sh --dry-run
```

Stages:

1. `stages/run_cassandra_breakdown.sh`
2. `stages/run_brpc_rocksdb_breakdown.sh`
3. `stages/plot_breakdown.sh`

The stages run the sync-enabled Cassandra and bRPC+RocksDB latency-breakdown
paths directly. The old command-array adapters were removed from this
experiment.

Use a private config derived from `config.example` when running on CloudLab.
