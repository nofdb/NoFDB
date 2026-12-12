# NoFDB brpc Monitor

This directory contains the brpc monitor/control-plane code migrated from:

```text
monitor/include/nofdb_monitor_brpc.h
monitor/src/nofdb_monitor_brpc.cc
```

The legacy gRPC monitor files are intentionally excluded:

```text
monitor/include/nofdb_monitor.h
monitor/src/nofdb_monitor.cc
```

For now the monitor source is built together with `src/rpc/brpc` because it
depends on the brpc client interface and shared protobuf messages.
