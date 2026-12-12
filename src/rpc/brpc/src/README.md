# brpc RPC Sources

This directory contains implementations for the NoFDB brpc RPC layer.

| File | Purpose |
| --- | --- |
| `nofdb_client.cc` | Client wrapper implementation used by workloads and tests. |
| `nofdb_connection.cc` | brpc channel/stub setup and connection helpers. |
| `nofdb_full_server.cc` | Full owner-poller server orchestration and control plane. |
| `nofdb_full_server_main.cc` | Full owner-poller server binary entry point. |
| `nofdb_owner_socket_poller.cc` | Owner-local socket/epoll poller and data request lifecycle. |
| `nofdb_owner_routing.cc` | Shared stable key-to-owner routing helpers. |
| `nofdb_baidu_std_minimal_codec.cc` | Minimal baidu_std wire-format codec for NoFDB data RPC. |
