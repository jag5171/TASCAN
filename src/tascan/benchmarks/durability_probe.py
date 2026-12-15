from __future__ import annotations

import argparse
import os
import time


def mongo_client():
    from pymongo import MongoClient
    return MongoClient(
        os.getenv("MONGODB_URI", "mongodb://mongo1:27017,mongo2:27017,mongo3:27017/?replicaSet=rs0"),
        serverSelectionTimeoutMS=5000,
    )


def mongo_write(marker: str):
    from pymongo.write_concern import WriteConcern
    c = mongo_client()
    db = c[os.getenv("MONGODB_DB", "olist")]
    coll = db.get_collection("durability_probe", write_concern=WriteConcern(w="majority", j=True, wtimeout=10000))
    coll.replace_one({"_id": marker}, {"_id": marker, "written_at": time.time()}, upsert=True)
    print("1")
    c.close()


def mongo_read(marker: str, direct_host: str | None = None):
    from pymongo import MongoClient
    from pymongo.read_concern import ReadConcern
    if direct_host:
        uri = f"mongodb://{direct_host}:27017/?directConnection=true"
        c = MongoClient(uri, serverSelectionTimeoutMS=5000)
        coll = c[os.getenv("MONGODB_DB", "olist")].get_collection("durability_probe", read_concern=ReadConcern("local"))
    else:
        c = mongo_client()
        coll = c[os.getenv("MONGODB_DB", "olist")].get_collection("durability_probe", read_concern=ReadConcern("majority"))
    print("1" if coll.find_one({"_id": marker}) else "0")
    c.close()


def mongo_primary():
    c = mongo_client()
    try:
        p = c.admin.command("hello").get("primary", "")
        print(p)
    finally:
        c.close()


def pg_conn():
    import psycopg
    return psycopg.connect(os.getenv("POSTGRES_DSN", "postgresql://tascan:tascan@postgres:5432/olist"), connect_timeout=5)


def pg_init():
    with pg_conn() as c:
        c.execute("CREATE TABLE IF NOT EXISTS durability_probe (id TEXT PRIMARY KEY, written_at DOUBLE PRECISION NOT NULL)")
        c.commit()
    print("1")


def pg_write(marker: str):
    with pg_conn() as c:
        c.execute("INSERT INTO durability_probe(id,written_at) VALUES (%s,%s) ON CONFLICT(id) DO UPDATE SET written_at=EXCLUDED.written_at", (marker, time.time()))
        c.commit()
    print("1")


def pg_read(marker: str):
    with pg_conn() as c:
        row = c.execute("SELECT 1 FROM durability_probe WHERE id=%s", (marker,)).fetchone()
    print("1" if row else "0")


def cass_session():
    from cassandra.cluster import Cluster
    hosts = os.getenv("CASSANDRA_CONTACT_POINTS", "cassandra1,cassandra2,cassandra3").split(",")
    cluster = Cluster(hosts, port=int(os.getenv("CASSANDRA_PORT", "9042")))
    session = cluster.connect(os.getenv("CASSANDRA_KEYSPACE", "olist"))
    return cluster, session


def cass_init():
    c, s = cass_session()
    s.execute("CREATE TABLE IF NOT EXISTS durability_probe (id text PRIMARY KEY, written_at double)")
    c.shutdown()
    print("1")


def cass_write(marker: str):
    from cassandra import ConsistencyLevel
    from cassandra.query import SimpleStatement
    c, s = cass_session()
    stmt = SimpleStatement("INSERT INTO durability_probe(id,written_at) VALUES (%s,%s)", consistency_level=ConsistencyLevel.QUORUM)
    s.execute(stmt, (marker, time.time()))
    c.shutdown()
    print("1")


def cass_read(marker: str):
    from cassandra import ConsistencyLevel
    from cassandra.query import SimpleStatement
    c, s = cass_session()
    stmt = SimpleStatement("SELECT id FROM durability_probe WHERE id=%s", consistency_level=ConsistencyLevel.QUORUM)
    row = s.execute(stmt, (marker,)).one()
    c.shutdown()
    print("1" if row else "0")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=[
        "mongo-write", "mongo-read", "mongo-direct-read", "mongo-primary",
        "pg-init", "pg-write", "pg-read",
        "cass-init", "cass-write", "cass-read",
    ])
    p.add_argument("--id", default="")
    p.add_argument("--host", default="")
    a = p.parse_args()
    if a.action == "mongo-write": mongo_write(a.id)
    elif a.action == "mongo-read": mongo_read(a.id)
    elif a.action == "mongo-direct-read": mongo_read(a.id, a.host)
    elif a.action == "mongo-primary": mongo_primary()
    elif a.action == "pg-init": pg_init()
    elif a.action == "pg-write": pg_write(a.id)
    elif a.action == "pg-read": pg_read(a.id)
    elif a.action == "cass-init": cass_init()
    elif a.action == "cass-write": cass_write(a.id)
    elif a.action == "cass-read": cass_read(a.id)

if __name__ == "__main__":
    main()
