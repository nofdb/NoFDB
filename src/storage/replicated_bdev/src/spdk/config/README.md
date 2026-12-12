SPDK-specific option validation lives here.

This layer validates bdev names, replica selection, and the replication policy
before any SPDK child bdev is opened or claimed.
