# Evaluation Plots

This tree mirrors `doc/evaluation/`, `test/evaluation/`, and `data/evaluation/`.

Each experiment uses:

```text
scripts/
figures/paper_current/
tables/paper_current/
```

Plot scripts must read only:

```text
data/evaluation/<experiment_id>/paper_current/
```

Run-specific plot directories such as `figures/<run_id>/` and
`tables/<run_id>/` are deprecated.

## Version-control policy

- Track plotting source code and Markdown documentation under `plot/`.
- Keep generated CSV, TSV, PDF, PNG, and SVG files local; publish them through
  the experiment or paper artifact workflow instead of committing them here.
- Keep Python bytecode, cache directories, and operating-system metadata out of
  the repository.
