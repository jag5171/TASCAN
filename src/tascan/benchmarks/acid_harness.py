from __future__ import annotations

import argparse
import csv
import os
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
import pandas as pd

from ..adapters.mongo import MongoAdapter
from ..adapters.postgres import PostgresAdapter

ROOT = Path(__file__).resolve().parents[3]
DATA = Path(os.getenv("DATA_DIR", ROOT / "data" / "raw"))
RESULTS = Path(os.getenv("RESULTS_DIR", ROOT / "results"))


def account_ids():
    df = pd.read_csv(DATA / "olist_customers_dataset.csv", usecols=["customer_id"], nrows=2)
    return [str(x) for x in df["customer_id"]]


def atomicity_and_consistency(adapter, name: str, rounds: int):
    a, b = account_ids()
    adapter.reset_balances([a, b], 1000.0)
    before = adapter.balances([a, b])
    failed_rollback_ok = False
    try:
        adapter.transfer(a, b, 10.0, fail=True)
    except RuntimeError:
        after_fail = adapter.balances([a, b])
        failed_rollback_ok = after_fail == before

    total0 = sum(adapter.balances([a, b]).values())
    success = 0
    for _ in range(rounds):
        try:
            adapter.transfer(a, b, 1.0, fail=False)
            success += 1
        except Exception:
            pass
    total1 = sum(adapter.balances([a, b]).values())
    consistency_ok = abs(total0 - total1) < 1e-9
    return [
        {"backend": name, "property": "atomicity_abort", "pass": failed_rollback_ok, "value": int(failed_rollback_ok)},
        {"backend": name, "property": "balance_conservation", "pass": consistency_ok, "value": total1 - total0},
        {"backend": name, "property": "successful_transfers", "pass": True, "value": success},
    ]


def mongo_isolation(rounds: int):
    m = MongoAdapter()
    rows = []
    for strict in (False, True):
        violations = 0
        commits = 0
        aborts = 0
        for _ in range(rounds):
            m.reset_oncall()
            barrier = Barrier(2)
            with ThreadPoolExecutor(max_workers=2) as ex:
                fut1 = ex.submit(m.write_skew_worker, "doctor_a", barrier, strict)
                fut2 = ex.submit(m.write_skew_worker, "doctor_b", barrier, strict)
                r1, r2 = fut1.result(), fut2.result()
            commits += int(r1[0]) + int(r2[0])
            aborts += int(not r1[0]) + int(not r2[0])
            state = m.oncall_state()
            if not any(state.values()):
                violations += 1
        rows.append({
            "backend": "mongo_guarded" if strict else "mongo_native_snapshot",
            "property": "write_skew_violation_rate",
            "pass": violations == 0,
            "value": violations / rounds,
            "commits": commits,
            "aborts": aborts,
        })
    return rows


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--backend", choices=["mongo", "postgres", "both"], default="both")
    p.add_argument("--rounds", type=int, default=20)
    p.add_argument("--clients", type=int, default=2, help="reserved for later load tests")
    args = p.parse_args()
    RESULTS.mkdir(parents=True, exist_ok=True)
    rows = []
    pg = None
    if args.backend in ("postgres", "both"):
        pg = PostgresAdapter()
        rows += atomicity_and_consistency(pg, "postgres_serializable", args.rounds)
    if args.backend in ("mongo", "both"):
        rows += atomicity_and_consistency(MongoAdapter(), "mongo_transaction", args.rounds)
        rows += mongo_isolation(args.rounds)

    path = RESULTS / "acid_results.csv"
    fields = sorted({k for r in rows for k in r})
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(rows)
    for r in rows:
        print(r)
    if pg is not None:
        pg.close()
    print(f"wrote {path}")


if __name__ == "__main__":
    main()
