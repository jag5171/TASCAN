# Reproducibility guide

## Environment

The reported experiment used Dockerized PostgreSQL 16, MongoDB 8.0 (3-node replica set), Cassandra 5.0 (3-node cluster), and a TASCAN runner on a Google Cloud Ubuntu VM.

## Dataset

Download the Olist public dataset from Kaggle. Required files include:

- `olist_orders_dataset.csv`
- `olist_customers_dataset.csv`
- `olist_order_items_dataset.csv`
- `olist_order_payments_dataset.csv`
- `olist_products_dataset.csv`
- `olist_sellers_dataset.csv`

Place them in `data/raw/` or use `scripts/download_olist.py`.

## Core workflow

```bash
make build
make up-core
make up-cassandra
make load-pg
make load-mongo
make load-cassandra
make test
make equivalence
make acid
make cap
```

## Corrected CAP workflow

Use `scripts/run_cap_experiment_corrected.sh` for the validated CAP orchestration.

## Replicated performance and durability

The pre-submission helpers are under `scripts/presubmission/`. The final CSV evidence is included under `results/presubmission/`.

## Integrity

Do not edit raw CSVs when reproducing published statistics. Store each independent replicate separately and compute summaries from those run-level files.
