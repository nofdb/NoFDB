Replica ownership helpers live here.

This layer opens child SPDK bdevs, claims them for the replicated virtual bdev,
validates geometry consistency, and releases claims/descriptors during teardown.
