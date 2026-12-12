# Eval09 Paper Current Source Manifest

- Updated: 2026-07-10
- Source full table: `plot/evaluation/09_single_node_lsm_tree/tables/paper_current/eval09_summary.tsv`
- Source figure: `plot/evaluation/09_single_node_lsm_tree/figures/paper_current/single_node_lsm_tree.pdf`
- Base formal run for unchanged RocksDB variants: `20260630_eval09_formal_r17`
- RocksDB ext4/SPDK replacement run (threads 1/2/4/8): `20260710_eval09_ext4_t1_t8_r01`
- RocksDB ext4/SPDK prewrite run: `20260710_eval09_ext4_t1_t8_r01_prewrite`
- NoFDB replacement run: `20260705_eval09_nofdb_storage_fix_r01`
- Local SPDK bdev replacement run: `20260705_eval09_spdk_bdev_4k_r01`
- NoFDB prewrite run: `20260705_eval09_nofdb_storage_spdk_r01_node3_prewrite`
- Local SPDK bdev prewrite run: `20260705_eval09_nofdb_storage_spdk_r01_node4_prewrite`
- Runtime repository commit for this retest: `7f1db1e`
- Final paper-current parser/plot commit: `731731c`
- rocksdb-nofdb commit for this retest: `b2707dc`
- ycsb-nofdb commit for this retest: `fbd9805`

## Included Figure

- `single_node_lsm_tree.pdf`

## Notes

- Panel (a) uses 1 KiB thread-1 random write/read latency rows. KV methods are split into LSM-tree and storage-interface time; `local_spdk_bdev` is storage-only.
- Panel (b) uses 1 KiB random write rows for KV methods and 4 KiB random write rows for `local_spdk_bdev`, because raw SPDK bdev 1 KiB writes can exercise device RMW behavior.
- Panel (c) uses 1 KiB random read rows for all methods.
- Rows for `nofdb_local_owner` were replaced to include foreground storage attribution in the latency breakdown.
- Rows for `local_spdk_bdev` were replaced from the 2026-07-05 raw bdev retest and parsed directly from `spdk_nvme_perf.out`.
- Rows for `rocksdb_ext4_spdk` at threads 1/2/4/8 were replaced from the 2026-07-10 formal retest; its historical thread-16 rows remain in the full table but are not used by the current figure.
