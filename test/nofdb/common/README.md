# NoFDB Test Common Helpers

This directory owns helper code for NoFDB-specific verification and smoke
tests.

The NoFDB smoke runner must not source `test/evaluation/common/cloudlab_common.sh`.
Evaluation helpers are allowed to evolve for paper experiment harnesses without
implicitly changing NoFDB verification behavior.

Shared environment values for NoFDB smoke come from
`setup/nofdb/smoke/config.cloudlab`. Do not source
`setup/evaluation/config.cloudlab` from NoFDB smoke: paper baseline/evaluation
harnesses update that config independently.

## Enforced Helpers

The common helper currently owns these NoFDB smoke gates:

1. whitelist-based tar collection for logs and metrics;
2. sudo-aware cleanup for root-owned NoFDB server processes;
3. remote build profile checks for bRPC/YCSB;
4. server binary SHA-256 consistency checks across the active server set;
5. post-cleanup process and `/dev/nvme1n1` state checks.

Remote commands are executed with non-login `bash -c`. Do not switch this back
to `bash -lc` unless the login/logout path is explicitly tested: CloudLab
logout hooks can overwrite a successful remote command status and make a passed
gate look failed.
