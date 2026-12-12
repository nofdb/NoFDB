Replicated bdev lifecycle code lives here.

This layer owns the virtual `spdk_bdev`, child replica descriptors, registration
state, hot-remove handling, and metrics lookup/reset helpers.
