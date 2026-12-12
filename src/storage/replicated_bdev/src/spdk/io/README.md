Asynchronous SPDK I/O state machines live here.

Read requests are sent to the preferred replica first and may fall through to
other replicas on failure. Write and flush requests are fanned out to the
required replica set and complete only after the required child requests finish.
