from __future__ import annotations
import json, os
from pathlib import Path
import pandas as pd

ROOT=Path(__file__).resolve().parents[3]
RESULTS=Path(os.getenv("RESULTS_DIR", ROOT/"results"))

def main():
    summary={}
    q=RESULTS/"query_equivalence.csv"
    if q.exists():
        df=pd.read_csv(q)
        summary["query_equivalence_rate"]=float(df["equivalent_to_postgres"].mean())
        summary["query_failures"]=int((~df["equivalent_to_postgres"].astype(bool)).sum())
    a=RESULTS/"acid_results.csv"
    if a.exists():
        df=pd.read_csv(a)
        for _,r in df.iterrows():
            summary[f"acid::{r['backend']}::{r['property']}"]=r["value"]
    c=RESULTS/"cap_results.csv"
    if c.exists():
        df=pd.read_csv(c)
        for phase,g in df.groupby("phase"):
            summary[f"cap_availability::{phase}"]=float(g["request_ok"].mean())
            ok=g[g["request_ok"]==True]
            if len(ok): summary[f"cap_p95_latency_ms::{phase}"]=float(ok["latency_ms"].quantile(.95))
    out=RESULTS/"summary.json"
    out.write_text(json.dumps(summary,indent=2,default=str))
    print(out.read_text())

if __name__=="__main__": main()
