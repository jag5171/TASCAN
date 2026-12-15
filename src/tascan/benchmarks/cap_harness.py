from __future__ import annotations

import argparse
import csv
import os
import time
from pathlib import Path

from pymongo import MongoClient
from pymongo.read_concern import ReadConcern
from pymongo.write_concern import WriteConcern
from pymongo.errors import PyMongoError
from cassandra.cluster import Cluster
from cassandra import ConsistencyLevel
from cassandra.query import SimpleStatement

ROOT = Path(__file__).resolve().parents[3]
RESULTS = Path(os.getenv("RESULTS_DIR", ROOT / "results"))


def mongo_probe(seconds: int, phase: str):
    uri = os.getenv("MONGODB_URI", "mongodb://mongo1:27017,mongo2:27017,mongo3:27017/?replicaSet=rs0")
    client = MongoClient(uri, serverSelectionTimeoutMS=1500, connectTimeoutMS=1500)
    db = client[os.getenv("MONGODB_DB", "olist")]
    coll = db.cap_probe.with_options(write_concern=WriteConcern("majority", wtimeout=1500), read_concern=ReadConcern("majority"))
    rows = []
    end = time.time() + seconds
    i = 0
    while time.time() < end:
        i += 1
        t0 = time.perf_counter()
        ok, observed, err = True, None, ""
        try:
            coll.update_one({"_id": "k"}, {"$set": {"seq": i, "ts": time.time()}}, upsert=True)
            doc = coll.find_one({"_id": "k"})
            observed = None if doc is None else doc.get("seq")
        except PyMongoError as e:
            ok, err = False, type(e).__name__
        rows.append({
            "backend": "mongo",
            "profile": "majority",
            "phase": phase,
            "request_ok": ok,
            "latency_ms": round((time.perf_counter() - t0) * 1000, 3),
            "written_seq": i,
            "observed_seq": observed,
            "error": err,
        })
        time.sleep(0.05)
    return rows


def cassandra_probe(seconds: int, phase: str, profile: str):
    hosts = os.getenv("CASSANDRA_CONTACT_POINTS", "cassandra1,cassandra2,cassandra3").split(",")
    port = int(os.getenv("CASSANDRA_PORT", "9042"))
    keyspace = os.getenv("CASSANDRA_KEYSPACE", "olist")
    cluster = Cluster(hosts, port=port, connect_timeout=2)
    session = cluster.connect(keyspace)
    if phase == "healthy":
        session.execute("CREATE TABLE IF NOT EXISTS cap_probe (id text PRIMARY KEY, seq bigint, ts double)")
    level = ConsistencyLevel.ONE if profile == "one" else ConsistencyLevel.QUORUM
    rows=[]
    end=time.time()+seconds
    i=0
    try:
        while time.time()<end:
            i+=1
            t0=time.perf_counter(); ok=True; observed=None; err=""
            try:
                w=SimpleStatement("INSERT INTO cap_probe(id,seq,ts) VALUES ('k',%s,%s)", consistency_level=level)
                session.execute(w, (i, time.time()), timeout=2)
                r=SimpleStatement("SELECT seq FROM cap_probe WHERE id='k'", consistency_level=level)
                row=session.execute(r, timeout=2).one()
                observed=None if row is None else row.seq
            except Exception as e:
                ok=False; err=type(e).__name__
            rows.append({
                "backend":"cassandra",
                "profile":profile,
                "phase":phase,
                "request_ok":ok,
                "latency_ms":round((time.perf_counter()-t0)*1000,3),
                "written_seq":i,
                "observed_seq":observed,
                "error":err,
            })
            time.sleep(.05)
    finally:
        cluster.shutdown()
    return rows


def append_rows(rows):
    RESULTS.mkdir(parents=True, exist_ok=True)
    path=RESULTS/"cap_results.csv"
    exists=path.exists()
    with path.open("a",newline="",encoding="utf-8") as f:
        w=csv.DictWriter(f,fieldnames=rows[0].keys())
        if not exists: w.writeheader()
        w.writerows(rows)
    return path


def main():
    p=argparse.ArgumentParser()
    p.add_argument("--backend", choices=["mongo","cassandra"], required=True)
    p.add_argument("--profile", choices=["majority","one","quorum"], required=True)
    p.add_argument("--phase", choices=["healthy","partition"], required=True)
    p.add_argument("--seconds", type=int, default=10)
    args=p.parse_args()
    if args.backend=="mongo":
        if args.profile!="majority": raise SystemExit("Mongo starter supports profile=majority")
        rows=mongo_probe(args.seconds,args.phase)
    else:
        if args.profile not in {"one","quorum"}: raise SystemExit("Cassandra profile must be one or quorum")
        rows=cassandra_probe(args.seconds,args.phase,args.profile)
    path=append_rows(rows)
    availability=sum(r["request_ok"] for r in rows)/max(1,len(rows))
    print(args.backend,args.profile,args.phase,"availability",round(availability,4),"samples",len(rows))
    print(f"appended {path}")

if __name__=="__main__": main()
