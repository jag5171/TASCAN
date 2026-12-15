from __future__ import annotations

import argparse
import csv
import os
import random
import statistics
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from time import perf_counter
import pandas as pd
import yaml

from ..adapters.postgres import PostgresAdapter
from ..adapters.mongo import MongoAdapter
from ..adapters.cassandra import CassandraAdapter

ROOT = Path(__file__).resolve().parents[3]
DATA = Path(os.getenv("DATA_DIR", ROOT / "data" / "raw"))
RESULTS = Path(os.getenv("RESULTS_DIR", ROOT / "results"))


def percentile(xs, p):
    if not xs:
        return float("nan")
    ys = sorted(xs)
    k = (len(ys)-1) * p
    lo, hi = int(k), min(int(k)+1, len(ys)-1)
    frac = k-lo
    return ys[lo]*(1-frac)+ys[hi]*frac


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--backend", choices=["postgres","mongo","cassandra"], required=True)
    ap.add_argument("--clients", type=int, nargs="+", default=[1,5,10,25])
    ap.add_argument("--operations", type=int, default=500)
    ap.add_argument("--queries", default=str(ROOT / "config" / "queries.yaml"))
    args = ap.parse_args()

    order_df = pd.read_csv(DATA / "olist_orders_dataset.csv", usecols=["order_id","customer_id"])
    qcfg = yaml.safe_load(Path(args.queries).read_text())["queries"]
    supported = [q for q in qcfg if args.backend in q["backends"] and q["id"] in {"Q1_order_by_id","Q2_customer_by_id","Q3_item_count","Q4_payment_sum"}]
    if args.backend == "postgres":
        adapter = PostgresAdapter()
    elif args.backend == "mongo":
        adapter = MongoAdapter()
    else:
        adapter = CassandraAdapter()

    RESULTS.mkdir(parents=True, exist_ok=True)
    rows=[]
    try:
        for clients in args.clients:
            lat=[]
            errors=0
            start=perf_counter()
            def one(i):
                r = order_df.iloc[i % len(order_df)]
                q = supported[i % len(supported)]
                sql = q["sql"].format(order_id=str(r.order_id), customer_id=str(r.customer_id))
                t0=perf_counter()
                try:
                    adapter.query(sql)
                    return (perf_counter()-t0)*1000, True
                except Exception:
                    return (perf_counter()-t0)*1000, False
            with ThreadPoolExecutor(max_workers=clients) as ex:
                for ms,ok in ex.map(one, range(args.operations)):
                    lat.append(ms)
                    errors += int(not ok)
            elapsed=perf_counter()-start
            rows.append({
                "backend":args.backend,
                "clients":clients,
                "operations":args.operations,
                "throughput_ops_s":round(args.operations/elapsed,3),
                "p50_ms":round(percentile(lat,.50),3),
                "p95_ms":round(percentile(lat,.95),3),
                "p99_ms":round(percentile(lat,.99),3),
                "mean_ms":round(statistics.mean(lat),3),
                "error_rate":round(errors/args.operations,6),
            })
            print(rows[-1])
    finally:
        if hasattr(adapter, "close"):
            adapter.close()

    path=RESULTS/f"performance_{args.backend}.csv"
    with path.open("w",newline="",encoding="utf-8") as f:
        w=csv.DictWriter(f,fieldnames=rows[0].keys()); w.writeheader(); w.writerows(rows)
    print(f"wrote {path}")

if __name__ == "__main__":
    main()
