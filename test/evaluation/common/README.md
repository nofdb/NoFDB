# Common Evaluation Helpers

`eval_common.sh` provides shared argument parsing, run id handling, and canonical data/plot path setup for numbered evaluation experiments.

`cloudlab_common.sh` provides CloudLab SSH/scp helpers, remote path defaults, NoFDB/YCSB/FIO runners, and command-array adapters for baselines that still need experiment-specific remote commands.

New experiment code should use the SSH/SCP wrappers in `cloudlab_common.sh`
instead of raw `ssh` or `scp`. Use `cloudlab_ssh_root_bash` and
`cloudlab_scp_root_from` for root-only operations. Run
`setup/evaluation/check_harness_policy.sh --strict` before promoting a new
runner.

Round-level SSD prewrite is managed under `setup/evaluation/prewrite_devices.sh`
because it is a destructive environment setup step, not a per-experiment stage.

Run `setup/evaluation/check_global_policy.sh` before production runs. Shared
cleanup helpers for iSCSI, kernel NVMe-oF, SPDK, and NVMe client state live in
`setup/evaluation/common_cleanup.sh`.
