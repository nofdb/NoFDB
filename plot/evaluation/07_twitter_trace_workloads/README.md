# Evaluation 07 Twitter Trace Workloads Plotting

This directory will contain the Twitter trace plotting scripts and tables.

The plot style should be inherited from
`plot/evaluation/06_ycsb_twitter_workloads/`:

1. same method names and order;
2. same colors and hatches;
3. same compact PDF-only figure layout;
4. same summary-first input pattern.

Runnable tools:

- `tools/summarize_eval07_twitter.py` parses NoFDB, Cassandra, DEPART,
  RubbleDB, and bRPC/RocksDB variant raw outputs into one TSV.
- `scripts/plot_twitter_throughput.py` draws the paper-facing throughput PDF
  from the TSV and writes the normalized plotted data.
