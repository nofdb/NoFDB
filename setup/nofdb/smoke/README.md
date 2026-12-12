# NoFDB Smoke Setup

This directory owns the CloudLab environment config for NoFDB verification
smoke tests.

It is intentionally independent from `setup/evaluation/`. Paper baseline and
evaluation harnesses can update `setup/evaluation/config.cloudlab` for their
own short-lived allocations without changing NoFDB smoke behavior.

Current pinned mapping:

| Role | Node | Internal IP | Data device | Data BDF |
| --- | --- | --- | --- | --- |
| node0 NoF control | clnode342.clemson.cloudlab.us | 192.168.1.1 | /dev/nvme1n1 | 0000:44:00.0 |
| node1 client + target0 | clnode368.clemson.cloudlab.us | 192.168.1.2 | /dev/nvme0n1 | 0000:43:00.0 |
| node2 target1 | clnode346.clemson.cloudlab.us | 192.168.1.3 | /dev/nvme1n1 | 0000:44:00.0 |
| node3 target2 | clnode379.clemson.cloudlab.us | 192.168.1.4 | /dev/nvme0n1 | 0000:43:00.0 |

NoFDB smoke uses isolated remote paths:

```text
/users/cooliang/setups/nofdb_smoke/NoFDB
/users/cooliang/outputs/nofdb_smoke
/users/cooliang/data/nofdb_smoke
```

Only update this file when the NoFDB smoke allocation itself changes.
