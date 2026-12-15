from __future__ import annotations

import argparse
import csv
import os
from pathlib import Path
from time import perf_counter
import yaml
import pandas as pd

from ..adapters.postgres import PostgresAdapter
from ..adapters.mongo import MongoAdapter
from ..adapters.cassandra import CassandraAdapter
from ..normalize import normalize_rows

ROOT = Path(__file__).resolve().parents[3]
DATA = Path(os.getenv("DATA_DIR", ROOT / "data" / "raw"))
RESULTS = Path(os.getenv("RESULTS_DIR", ROOT / "results"))


def sample_context():
    orders = pd.read_csv(DATA / "olist_orders_dataset.csv", nrows=1)
    return {
        "order_id": str(orders.iloc[0]["order_id"]),
        "customer_id": str(orders.iloc[0]["customer_id"]),
    }


def timed(fn):
    t0 = perf_counter()
    value = fn()
    return value, (perf_counter() - t0) * 1000


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--queries", default=str(ROOT / "config" / "queries.yaml"))
    args = parser.parse_args()
    cfg = yaml.safe_load(Path(args.queries).read_text())
    ctx = sample_context()
    RESULTS.mkdir(parents=True, exist_ok=True)

    pg = PostgresAdapter()
    mongo = MongoAdapter()
    cass = CassandraAdapter()
    adapters = {"postgres": pg, "mongo": mongo, "cassandra": cass}
    out = []
    try:
        for q in cfg["queries"]:
            sql = q["sql"].format(**ctx)
            ref_rows, ref_ms = timed(lambda: pg.query(sql))
            ref_norm = normalize_rows(ref_rows)
            for backend in q["backends"]:
                adapter = adapters[backend]
                try:
                    rows, ms = timed(lambda a=adapter: a.query(sql))
                    ok = normalize_rows(rows) == ref_norm
                    err = ""
                except Exception as e:
                    rows, ms, ok, err = [], 0.0, False, f"{type(e).__name__}: {e}"
                out.append({
                    "query_id": q["id"],
                    "backend": backend,
                    "equivalent_to_postgres": ok,
                    "latency_ms": round(ms, 3),
                    "reference_latency_ms": round(ref_ms, 3),
                    "rows": len(rows),
                    "error": err,
                    "sql": sql,
                })
                print(q["id"], backend, "PASS" if ok else "FAIL", f"{ms:.2f} ms", err)
    finally:
        cass.close()
        pg.close()

    path = RESULTS / "query_equivalence.csv"
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=out[0].keys())
        w.writeheader()
        w.writerows(out)
    print(f"wrote {path}")


if __name__ == "__main__":
    main()
