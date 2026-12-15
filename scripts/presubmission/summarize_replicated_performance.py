from __future__ import annotations
import argparse
from pathlib import Path
import numpy as np
import pandas as pd


def bootstrap_ci(values, seed=20261211, nboot=10000):
    x = np.asarray(values, dtype=float)
    if len(x) == 1:
        return float(x[0]), float(x[0])
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, len(x), size=(nboot, len(x)))
    means = x[idx].mean(axis=1)
    return tuple(np.quantile(means, [0.025, 0.975]))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--root", default="results/replicated_performance")
    args = p.parse_args()
    root = Path(args.root)
    files = sorted(root.glob("*/*.csv"))
    rows = []
    for f in files:
        df = pd.read_csv(f)
        df["replicate"] = f.stem
        rows.append(df)
    if not rows:
        raise SystemExit("No replicated performance CSV files found")
    raw = pd.concat(rows, ignore_index=True)
    raw.to_csv(root / "replicated_performance_raw.csv", index=False)
    metrics = ["throughput_ops_s", "p50_ms", "p95_ms", "p99_ms", "mean_ms", "error_rate"]
    out = []
    for (backend, clients), g in raw.groupby(["backend", "clients"], sort=True):
        rec = {"backend": backend, "clients": int(clients), "n_replicates": int(len(g))}
        for m in metrics:
            vals = g[m].astype(float).to_numpy()
            lo, hi = bootstrap_ci(vals, seed=20261211 + int(clients))
            rec[f"{m}_mean"] = vals.mean()
            rec[f"{m}_sd"] = vals.std(ddof=1) if len(vals) > 1 else 0.0
            rec[f"{m}_median"] = float(np.median(vals))
            rec[f"{m}_ci95_low"] = lo
            rec[f"{m}_ci95_high"] = hi
            rec[f"{m}_cv"] = (rec[f"{m}_sd"] / rec[f"{m}_mean"] if rec[f"{m}_mean"] != 0 else np.nan)
        out.append(rec)
    pd.DataFrame(out).to_csv(root / "replicated_performance_summary.csv", index=False)
    print(root / "replicated_performance_summary.csv")

if __name__ == "__main__":
    main()
