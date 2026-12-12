This directory contains the public SPDK-facing API for the baseline-only
replicated bdev.

The API is intentionally separated from the NoFDB storage engine. It creates a
virtual SPDK bdev by opening and claiming existing child bdevs, then replicates
write and flush requests through SPDK's asynchronous bdev I/O model.
