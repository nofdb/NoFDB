# NoFDB Engine Source

This directory contains the migrated NoF replication engine code only.

## Layout

| Path | Purpose |
| --- | --- |
| `include/nofdb_engine/io/` | Public/internal headers for the NoF replication path. |
| `src/io/` | Implementations for NoF operation, client, connection, and initiator code. |

This directory must not contain WAL, SSTable, manifest, space allocation,
version, or compaction code.
