# NoFDB brpc RPC

This directory was migrated from legacy `rpc_brpc/`.

## Contents

```text
include/                  public headers for the NoFDB brpc client/server layer
src/nofdb_client.cc       client wrapper used by YCSB and tests
src/nofdb_connection.cc   brpc channel/stub management
src/nofdb_full_server*.cc full owner-poller server and minimal baidu_std data path
CMakeLists.txt            brpc-only build entry
```

The build exports `nofdb_brpc_client` so `deps/ycsb-nofdb` can link NoFDB
instead of compiling these sources directly.
