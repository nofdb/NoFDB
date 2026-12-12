# Stages

本目录保存稳定阶段脚本。

计划阶段：

1. `01_preflight.sh`：环境、数据盘、RDMA、配置检查。
2. `02_smoke.sh`：四类系统的最小规模 smoke。
3. `03_formal_scaling.sh`：1/2/4/8 threads 的 formal throughput/latency 测试。
4. `04_promote_paper_current.sh`：将验收通过的数据提升到 paper_current。

实际脚本实现前必须先更新对应设计文档。
