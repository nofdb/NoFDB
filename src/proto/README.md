# NoFDB Protobuf

`db.proto` was migrated from legacy `rpc_brpc/proto/db.proto`.

It is the shared brpc/protobuf contract for:

1. client/server CRUD requests;
2. maintainer and monitor messages;
3. node, KVS, and replication configuration serialization.

The file uses `cc_generic_services = true` for brpc. No gRPC-generated files
are kept in this repository round.
