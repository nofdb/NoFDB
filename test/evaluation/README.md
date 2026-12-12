# Evaluation Test Scripts

This directory stores executable CloudLab evaluation harness scripts. It mirrors:

```text
doc/evaluation/<experiment_id>/
data/evaluation/<experiment_id>/
plot/evaluation/<experiment_id>/
```

Each numbered experiment exposes `run.sh` and stores stage entry points under `stages/`.
Runtime outputs are copied into `data/evaluation/<experiment_id>/raw/<run_id>/`;
derived metrics and figures belong under `data/` and `plot/`, not under `test/`.

Use a private config file copied from `config.example`:

```bash
./run.sh --config ./config.cloudlab --run-id 20260608_r01
```

Do not put CloudLab credentials, private node names, or generated result files in this tree.
