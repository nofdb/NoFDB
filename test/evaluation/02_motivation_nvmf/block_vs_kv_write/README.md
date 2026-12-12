# 03 Motivation Block vs KV Write

Entry point:

```bash
./run.sh --dry-run
```

This experiment combines SPDK block-write fio scripts with the bRPC+RocksDB motivation path.
The bRPC+RocksDB stage is a CloudLab command adapter configured through `NOFDB_EVAL_BRPC_ROCKSDB_WRITE_COMMANDS`.
