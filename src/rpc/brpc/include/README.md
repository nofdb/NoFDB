# brpc RPC Headers

This directory contains public headers for the NoFDB brpc RPC layer.

| File | Purpose |
| --- | --- |
| `nofdb_client.h` | Client wrapper interface. |
| `nofdb_connection.h` | brpc channel and stub management. |
| `nofdb_kvcache.h` | Client-side key/value cache helpers. |
| `nofdb_full_server.h` | Full owner-poller server interface. |
| `nofdb_owner_socket_poller.h` | Owner-local socket poller interface. |
| `nofdb_owner_batch_admission.h` | Owner-local request admission and storage backpressure state machine. |
| `nofdb_owner_routing.h` | Shared stable key-to-owner routing helpers. |
| `nofdb_baidu_std_minimal_codec.h` | Minimal baidu_std wire-format codec interface. |
| `nofdb_native_rpc_wire.h` | Native fixed-header request/response codec for future high-performance TCP/RDMA clients. |
| `rpc_utils.h` | Shared RPC utility helpers. |
