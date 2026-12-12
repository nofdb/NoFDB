# Revision Setup

本目录管理 TACO revision 实验的 setup 配置。它与 `setup/evaluation/` 是两个独立任务，revision runner 只能 source 本目录下的配置。

## Files

| File | Purpose |
| --- | --- |
| `config.cloudlab` | revision CloudLab 根配置，只使用 node4-node7。 |

## Rules

1. 不得从 revision runner 中 source `setup/evaluation/` 的任何配置。
2. 数据面地址必须使用 CloudLab 实验内网。
3. active revision node set 只包含 node4-node7。
4. `config.cloudlab` 使用 bash array，必须用 bash source，不能用 zsh source。
5. 真实 SPDK/NVMe/NVMe-oF 测试默认使用 `NOFDB_REVISION_SPDK_HUGEMEM_MB=10240`，即 10G hugepage。
6. 真实 NVMe 测试只能使用 `NOFDB_REVISION_ACTIVE_NODE_DATA_BDFS` 中登记的当前节点数据盘。
7. 当前环境数据盘映射为 node4=`0000:44:00.0`、node5=`0000:44:00.0`、node6=`0000:44:00.0`、node7=`0000:43:00.0`。
8. BDF 与当前节点映射一致之后，还必须确认它不是 root/user/mounted/swap active device。
9. NVMe-oF 测试必须使用 `NOFDB_REVISION_NVMF_TRANSPORT=RDMA`，不使用 TCP。
10. RDMA 设备必须使用 `NOFDB_REVISION_ACTIVE_NODE_INTERNAL_RDMA_DEVS`、`NOFDB_REVISION_ACTIVE_NODE_INTERNAL_NETDEVS` 和 `NOFDB_REVISION_ACTIVE_NODE_INTERNAL_RDMA_BDFS` 的 per-node 映射，不能硬编码设备名；当前 internal RDMA BDF 为 `0000:c3:00.0`，当前 device 名为 `rocep195s0`。
11. `NOFDB_REVISION_MLX_DEVICE` 已废弃，只保留用于发现旧脚本污染。
12. 远端 SSH 控制面必须使用 `NOFDB_REVISION_SSH_OPTS`，避免故障节点导致 runner 长时间挂起。
13. bdev performance gate 先并行运行两个 baseline lane：`rev-node-d` 跑 local NVMe，`rev-node-a/b/c` 跑 NVMe-oF/RDMA。
14. baseline 两个 lane 完成后，单独运行 `replicated_bdev`：`NOFDB_REVISION_BDEV_GATE_NODE_ALIASES=(rev-node-a rev-node-b rev-node-c)`；node4 同时作为 client 和 target，node5/node6 作为 remote targets，node7 为 standby。
15. replicated_bdev 的三个 child bdev 必须全部通过 NVMe-oF/RDMA attach 得到，包括与 client 共址的 node4 target。
16. NVMe baseline lane 默认使用 `NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_ALIAS=rev-node-d`；它可以与 NVMe-oF baseline lane 并行。
17. replicated_bdev formal run 必须单独执行，不得与任何 RDMA/NVMe/fio/bdevperf benchmark 并发。
18. `NOFDB_REVISION_BDEV_GATE_ROTATIONS` 只用于节点偏差 spot-check；formal full gate 默认只跑一个 3 节点窗口。
19. malloc-only smoke 使用 no-pci/no-huge/VA/512MB，不绑定、不枚举、不访问真实 NVMe。
20. SPDK bdev metrics 窗口必须在 examine 完成后开始。
21. 如果 `rdma link show` 因 internal HCA stale `fw_fatal` 返回 I/O error，可先对当前节点的 `0000:c3:00.0` 尝试 `sudo devlink health recover pci/0000:c3:00.0 reporter fw_fatal`，随后重新确认 `rocep195s0` 绑定到 `ens1` 且跨节点 internal IP ping 成功；恢复失败再 reboot。
22. public SSH 控制面 timeout 只能用有限 retry 处理只读 collector，不得掩盖真实数据面或 RPC 错误。
23. 新 reload 的 revision 节点必须补齐 BlobFS/YCSB baseline 构建依赖：`cmake ninja-build build-essential pkg-config liblz4-dev zlib1g-dev libbz2-dev libsnappy-dev libprotobuf-dev protobuf-compiler libtbb-dev`。
24. 依赖安装完成后必须确认 `protoc --version` 可用、`/usr/include/google/protobuf/message.h` 存在、`/usr/include/tbb` 存在，再进入 BlobFS/YCSB smoke 或 formal。
