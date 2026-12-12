# 02 RocksDB Replicated Block Motivation Tests

本目录保存 revision 动机实验的测试脚本。

## 目录

| 目录 | 作用 |
| --- | --- |
| `stages/` | 稳定阶段脚本 |
| `tools/` | normalizer、采集辅助工具 |
| `iterations/` | 每轮临时脚本 |

## 规则

1. 必须 source `setup/revision/config.cloudlab`。
2. 只使用 revision 环境指定节点和内网。
3. 正式数据必须使用 NVMe-oF RDMA。
4. 正式数据必须使用 `sync=true`。
5. 输出必须写到 `data/revision/02_rocksdb_replicated_block_motivation/iterations/<iteration_id>/`。
