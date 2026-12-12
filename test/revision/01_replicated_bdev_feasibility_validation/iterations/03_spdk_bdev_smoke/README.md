# 03 SPDK Bdev Smoke

This iteration directory stores the temporary smoke app used in round 3 to
validate `src/storage/replicated_bdev/` against SPDK 24.05.

The smoke app creates three SPDK malloc bdevs, wraps them in one
`replicated_bdev`, then runs create/destruct/read/write/flush checks.
