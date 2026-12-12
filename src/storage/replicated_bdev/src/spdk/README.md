This directory contains the SPDK 24.05 virtual bdev implementation for the
baseline-only replicated bdev.

Layer map:

- `module/`: SPDK bdev module registration and function table.
- `device/`: replicated bdev lifecycle, child bdev ownership, and registry.
- `replica/`: child bdev descriptors and geometry validation.
- `channel/`: per-thread child I/O channels.
- `io/`: asynchronous fan-out/fan-in request state machines.
- `metrics/`: SPDK I/O result accounting into common latency metrics.
- `config/`: SPDK-specific option validation.

This code must not depend on the NoFDB engine. It is an isolated baseline
implementation used by the paper revision experiments.
