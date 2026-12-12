SPDK bdev module registration lives here.

The module exposes the SPDK 24.05 function table and driver context size used by
the replicated bdev. Request handling is delegated to the `io/` layer and
lifecycle work is delegated to `device/`.
