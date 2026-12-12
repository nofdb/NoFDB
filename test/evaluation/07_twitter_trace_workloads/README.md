# Evaluation 07 Twitter Trace Workloads

This directory will contain executable CloudLab scripts for the Twitter trace
experiment.

The harness should be derived from
`test/evaluation/06_ycsb_twitter_workloads/` and should keep the same method
set, topology, CPU accounting, cleanup, and summary-first result workflow.
Only the workload source and client runner should change.

Current state: planning guard only. Do not use this directory for formal data
until `run_twitter.sh` is replaced by a real all-method runner.
