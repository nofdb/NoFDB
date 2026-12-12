# NoF I/O Implementations

| Path | Purpose |
| --- | --- |
| `operation/` | Operation completion aggregation. |
| `client/` | Client read/write fan-out and local completion polling. |
| `connection/` | SPDK connection, qpair, poll group, and submission logic. |
| `initiator/` | Initiator polling loop, SPDK env lifecycle, and target config parsing. |
