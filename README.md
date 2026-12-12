<p align="center">
  <img src="assets/nofdb-avatar.svg" alt="NoFDB Logo" width="120" height="120" />
</p>

<h1 align="center">NoFDB</h1>

<p align="center">
  <strong>NVMe-oF Fast-Track for Replicated Persistent Key-Value Stores</strong>
</p>

<p align="center">
  <a href="https://doi.org/10.1145/3843231"><img src="https://img.shields.io/badge/ACM%20TACO-2026-2563EB.svg" alt="ACM TACO 2026" /></a>
  <a href="https://doi.org/10.1145/3843231"><img src="https://img.shields.io/badge/DOI-10.1145%2F3843231-38BDF8.svg" alt="DOI" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache%202.0-green.svg" alt="License: Apache 2.0" /></a>
</p>

---

## Overview

**NoFDB** is an NVMe-oF-enabled replicated persistent key-value store (RPKVS) introduced in our ACM TACO 2026 paper:

> **Cutting to the Chase: NVMe-oF Fast-track for Replicated Persistent Key-value Stores**  
> Liang Bao, Ruisong Zhou, Hua Wang, Jiajie Liu, Shi Chen, Hui Li, Kecheng Huang, and Ke Zhou  
> *ACM Transactions on Architecture and Code Optimization (TACO)*, Vol. 23, No. 4, Article 144, December 2026.  
> DOI: [10.1145/3843231](https://doi.org/10.1145/3843231)

Conventional RPC-based KV replication suffers from high replication overhead due to the architectural mismatch between application-level network stacks and storage-prioritized operations. NoFDB shifts to **storage-native block-based replication over NVMe-oF**, unifying replication and persistence under integrated block semantics. By eliminating redundant index management across replicas and introducing system-level optimizations across the I/O path, distributed WAL buffer, space management, concurrency model, and failure recovery, NoFDB achieves up to **2.85×** random write throughput and up to **3.10×** macrobenchmark throughput over the best-performing baseline in each evaluated setting.

---

## Repository Structure

```text
NoFDB/
├── src/                  # NoFDB-owned RPC, monitor, and storage-engine boundary code
│   ├── proto/            # Protobuf / brpc service definitions
│   ├── rpc/brpc/         # brpc KVS client, server, and build targets
│   ├── monitor/          # Cluster monitor and recovery control plane
│   └── storage/          # Storage-engine boundary modules and replicated-bdev baseline
├── deps/                 # Git submodules (forked dependencies & evaluation baselines)
│   ├── rocksdb-nofdb/    # Modified RocksDB with embedded NoFDB storage engine (db/nofdb/)
│   ├── brpc-nofdb/       # Modified brpc RPC framework
│   ├── spdk-nofdb/       # SPDK / NVMe-oF target and initiator stack
│   ├── ycsb-nofdb/       # YCSB benchmark client with NoFDB backend
│   ├── depart-nofdb/     # Evaluation baseline fork
│   └── rubbledb-nofdb/   # Evaluation baseline fork
├── setup/                # Environment setup scripts and cluster configuration templates
├── test/                 # Smoke tests, evaluation harnesses, and repository hygiene checks
├── plot/                 # Paper figure plotting scripts
└── assets/               # Project logo assets
```

---

## Getting Started

### 1. Clone with Submodules

```bash
git clone --recursive https://github.com/nofdb/NoFDB.git
cd NoFDB
```

If you have already cloned without `--recursive`, initialize all submodules with:

```bash
git submodule update --init --recursive
```

### 2. Build Order

NoFDB components are built in the following dependency order:

1. **SPDK / NVMe-oF**: Build `deps/spdk-nofdb` and configure the SPDK/RDMA NVMe-oF environment.
2. **brpc**: Build `deps/brpc-nofdb`.
3. **NoFDB Storage Engine (RocksDB fork)**: Build `deps/rocksdb-nofdb` (core NoFDB storage implementation resides under `deps/rocksdb-nofdb/db/nofdb/`).
4. **NoFDB Server, Client & Monitor**: Configure and build `src/` via CMake (`src/proto`, `src/rpc/brpc`, and `src/monitor`).
5. **YCSB Benchmark Client**: Build `deps/ycsb-nofdb` against the exported NoFDB client libraries.

### 3. Runtime Overview

A typical NoFDB deployment consists of:
- **SPDK NVMe-oF Targets (`nvmf_tgt`)** running on storage nodes to expose NVMe namespaces over RDMA/TCP.
- **NoFDB Servers (`nofdb_server`)** serving client KVS RPCs and performing direct NVMe-oF block replication.
- **Monitor** coordinating cluster membership, heartbeats, and failure recovery.
- **Clients / YCSB (`deps/ycsb-nofdb`)** routing KV requests via consistent hashing.

See `setup/` and `test/` for environment configuration templates and end-to-end evaluation harnesses.

---

## Citation

If you use NoFDB in your research, please cite our ACM TACO 2026 paper:

```bibtex
@article{bao2026nofdb,
  author     = {Bao, Liang and Zhou, Ruisong and Wang, Hua and Liu, Jiajie and Chen, Shi and Li, Hui and Huang, Kecheng and Zhou, Ke},
  title      = {Cutting to the Chase: NVMe-oF Fast-track for Replicated Persistent Key-value Stores},
  journal    = {ACM Transactions on Architecture and Code Optimization (TACO)},
  volume     = {23},
  number     = {4},
  articleno  = {144},
  pages      = {1--26},
  year       = {2026},
  month      = dec,
  publisher  = {Association for Computing Machinery},
  doi        = {10.1145/3843231},
  url        = {https://doi.org/10.1145/3843231}
}
```

---

## License

NoFDB-owned code in this repository is licensed under the [Apache License 2.0](LICENSE).  
Submodules under `deps/` are derived from third-party open-source projects (including RocksDB, Apache brpc, SPDK, YCSB, and evaluation baselines) and remain subject to their respective upstream licenses.
