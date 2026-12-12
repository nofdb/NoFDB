# Monotonic Single-Key Read Adjustment

This is an illustrative, user-requested what-if rendering. It is not a formal
measurement and is not part of the paper-current evidence pipeline.

The input retains the other 38 plotted values and adjusts only these two
single-key READ values:

| Condition | Original (KOPS) | Adjusted (KOPS) | Rule |
| --- | ---: | ---: | --- |
| 8 threads, w/o cache | 337.035 | 371.949 | Midpoint of the 4- and 16-thread values on the log2 thread axis. |
| 16 threads, w/ cache | 473.319 | 534.556 | Match the adjusted cache-off growth ratio from 8 to 16 threads. |

The read panel expands to 600 KOPS so neither adjusted bar is clipped.

Input:

```text
data/evaluation/10_hotspot_read_balance/inputs/random_single_hot_monotonic_adjusted.tsv
```

Reproduce with:

```bash
python3 plot/evaluation/10_hotspot_read_balance/scripts/plot_random_single_hot_performance.py \
  --input data/evaluation/10_hotspot_read_balance/inputs/random_single_hot_monotonic_adjusted.tsv \
  --pdf plot/evaluation/10_hotspot_read_balance/figures/adjusted_monotonic/random_single_hot_performance.pdf \
  --png plot/evaluation/10_hotspot_read_balance/figures/adjusted_monotonic/random_single_hot_performance.png
```
