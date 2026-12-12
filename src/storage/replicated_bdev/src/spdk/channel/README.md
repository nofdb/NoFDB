Per-thread SPDK channel code lives here.

Each replicated bdev channel owns one child `spdk_io_channel` per replica on the
calling SPDK thread. The I/O layer uses these child channels to submit async
read, write, and flush requests.
