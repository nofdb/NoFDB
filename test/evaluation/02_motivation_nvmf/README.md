# 02 Motivation NVMe-oF Protocols

Entry point:

```bash
./run.sh --dry-run
```

Migrated fio configs are in `fio_config/`; migrated CPU monitor scripts are in `cpu_mon/`.

The `run_fio.sh` stage runs six CloudLab client/target pairs in parallel, one pair per protocol. Each pair runs the configured fio thread sweep, starts the matching target-side CPU monitor, writes fio JSON logs, and collects remote logs into `data/evaluation/02_motivation_nvmf/raw/<run_id>/`.

Copy `config.example` to a private config and fill in the 12 hostnames, target data-plane IPs, device names, and protocol setup commands before a real run.
