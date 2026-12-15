#!/usr/bin/env python3
"""Load Olist CSVs into PostgreSQL, MongoDB, and Cassandra.

PostgreSQL and MongoDB receive six core Olist tables. Cassandra receives
access-pattern-oriented tables so the benchmark does not pretend that joins
are native Cassandra operations.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
from typing import Iterable

import pandas as pd
from sqlalchemy import create_engine
from pymongo import MongoClient, WriteConcern
from cassandra.cluster import Cluster
from cassandra.concurrent import execute_concurrent_with_args

ROOT = Path(__file__).resolve().parents[1]
DATA = Path(os.getenv("DATA_DIR", ROOT / "data" / "raw"))

FILES = {
    "orders": "olist_orders_dataset.csv",
    "customers": "olist_customers_dataset.csv",
    "order_items": "olist_order_items_dataset.csv",
    "order_payments": "olist_order_payments_dataset.csv",
    "products": "olist_products_dataset.csv",
    "sellers": "olist_sellers_dataset.csv",
}


def read(name: str) -> pd.DataFrame:
    path = DATA / FILES[name]
    if not path.exists():
        raise FileNotFoundError(f"Missing {path}; run scripts/download_olist.py first")
    return pd.read_csv(path)


def clean_records(df: pd.DataFrame) -> list[dict]:
    obj = df.astype(object).where(pd.notna(df), None)
    return obj.to_dict("records")


def chunks(seq: list[dict], size: int = 2000) -> Iterable[list[dict]]:
    for i in range(0, len(seq), size):
        yield seq[i : i + size]


def load_postgres() -> None:
    dsn = os.getenv("POSTGRES_DSN", "postgresql://tascan:tascan@localhost:5432/olist")
    engine = create_engine(dsn)
    for table in FILES:
        df = read(table)
        df.to_sql(table, engine, if_exists="replace", index=False, chunksize=2000, method="multi")
        print(f"postgres: {table}: {len(df)} rows")
    with engine.begin() as conn:
        conn.exec_driver_sql("CREATE INDEX IF NOT EXISTS idx_orders_order_id ON orders(order_id)")
        conn.exec_driver_sql("CREATE INDEX IF NOT EXISTS idx_orders_customer_id ON orders(customer_id)")
        conn.exec_driver_sql("CREATE INDEX IF NOT EXISTS idx_items_order_id ON order_items(order_id)")
        conn.exec_driver_sql("CREATE INDEX IF NOT EXISTS idx_payments_order_id ON order_payments(order_id)")
        conn.exec_driver_sql("DROP TABLE IF EXISTS accounts")
        conn.exec_driver_sql("CREATE TABLE accounts(account_id TEXT PRIMARY KEY, balance NUMERIC NOT NULL, version BIGINT NOT NULL DEFAULT 0)")
        customers = read("customers").head(1000)["customer_id"].astype(str).tolist()
        for cid in customers:
            conn.exec_driver_sql("INSERT INTO accounts(account_id,balance,version) VALUES (%s,1000,0)", (cid,))
    print("postgres: indexes + synthetic accounts created")


def load_mongo() -> None:
    uri = os.getenv("MONGODB_URI", "mongodb://localhost:27017,localhost:27018,localhost:27019/?replicaSet=rs0")
    dbname = os.getenv("MONGODB_DB", "olist")
    client = MongoClient(uri, serverSelectionTimeoutMS=10000)
    client.admin.command("ping")
    db = client.get_database(dbname, write_concern=WriteConcern("majority"))
    for table in FILES:
        coll = db[table]
        coll.drop()
        records = clean_records(read(table))
        for part in chunks(records):
            coll.insert_many(part, ordered=False)
        print(f"mongo: {table}: {len(records)} docs")
    db.orders.create_index("order_id", unique=True)
    db.orders.create_index("customer_id")
    db.order_items.create_index("order_id")
    db.order_payments.create_index("order_id")
    db.accounts.drop()
    docs = [{"_id": cid, "balance": 1000.0, "version": 0} for cid in read("customers").head(1000)["customer_id"].astype(str)]
    db.accounts.insert_many(docs)
    db.oncall.drop()
    db.oncall.insert_many([{"_id": "doctor_a", "on_call": True}, {"_id": "doctor_b", "on_call": True}])
    db.tx_guards.drop()
    db.tx_guards.insert_one({"_id": "oncall", "version": 0})
    print("mongo: indexes + synthetic transaction fixtures created")


def load_cassandra() -> None:
    hosts = os.getenv("CASSANDRA_CONTACT_POINTS", "127.0.0.1").split(",")
    port = int(os.getenv("CASSANDRA_PORT", "9042"))
    keyspace = os.getenv("CASSANDRA_KEYSPACE", "olist")
    cluster = Cluster(hosts, port=port)
    session = cluster.connect()
    session.execute(
        f"CREATE KEYSPACE IF NOT EXISTS {keyspace} WITH replication = "
        "{'class':'NetworkTopologyStrategy','dc1':3}"
    )
    session.set_keyspace(keyspace)
    ddls = [
        "CREATE TABLE IF NOT EXISTS orders (order_id text PRIMARY KEY, customer_id text, order_status text, order_purchase_timestamp text)",
        "CREATE TABLE IF NOT EXISTS customers (customer_id text PRIMARY KEY, customer_unique_id text, customer_city text, customer_state text)",
        "CREATE TABLE IF NOT EXISTS order_items_by_order (order_id text, order_item_id int, product_id text, seller_id text, price double, freight_value double, PRIMARY KEY(order_id, order_item_id))",
        "CREATE TABLE IF NOT EXISTS order_payments_by_order (order_id text, payment_sequential int, payment_type text, payment_installments int, payment_value double, PRIMARY KEY(order_id, payment_sequential))",
        "CREATE TABLE IF NOT EXISTS accounts (account_id text PRIMARY KEY, balance double, version bigint)",
        "CREATE TABLE IF NOT EXISTS cap_probe (id text PRIMARY KEY, seq bigint, ts double)",
    ]
    for ddl in ddls:
        session.execute(ddl)

    orders = read("orders")
    prep = session.prepare("INSERT INTO orders(order_id,customer_id,order_status,order_purchase_timestamp) VALUES (?,?,?,?)")
    args = [(str(r.order_id), str(r.customer_id), str(r.order_status), str(r.order_purchase_timestamp)) for _, r in orders.iterrows()]
    execute_concurrent_with_args(session, prep, args, concurrency=100, raise_on_first_error=True)
    print(f"cassandra: orders: {len(orders)} rows")

    customers = read("customers")
    prep = session.prepare("INSERT INTO customers(customer_id,customer_unique_id,customer_city,customer_state) VALUES (?,?,?,?)")
    args = [(str(r.customer_id), str(r.customer_unique_id), str(r.customer_city), str(r.customer_state)) for _, r in customers.iterrows()]
    execute_concurrent_with_args(session, prep, args, concurrency=100, raise_on_first_error=True)
    print(f"cassandra: customers: {len(customers)} rows")

    items = read("order_items")
    prep = session.prepare("INSERT INTO order_items_by_order(order_id,order_item_id,product_id,seller_id,price,freight_value) VALUES (?,?,?,?,?,?)")
    args = [(str(r.order_id), int(r.order_item_id), str(r.product_id), str(r.seller_id), float(r.price), float(r.freight_value)) for _, r in items.iterrows()]
    execute_concurrent_with_args(session, prep, args, concurrency=100, raise_on_first_error=True)
    print(f"cassandra: order_items_by_order: {len(items)} rows")

    payments = read("order_payments")
    prep = session.prepare("INSERT INTO order_payments_by_order(order_id,payment_sequential,payment_type,payment_installments,payment_value) VALUES (?,?,?,?,?)")
    args = [(str(r.order_id), int(r.payment_sequential), str(r.payment_type), int(r.payment_installments), float(r.payment_value)) for _, r in payments.iterrows()]
    execute_concurrent_with_args(session, prep, args, concurrency=100, raise_on_first_error=True)
    print(f"cassandra: order_payments_by_order: {len(payments)} rows")

    session.execute("TRUNCATE accounts")
    prep = session.prepare("INSERT INTO accounts(account_id,balance,version) VALUES (?,?,?)")
    args = [(cid, 1000.0, 0) for cid in customers.head(1000)["customer_id"].astype(str)]
    execute_concurrent_with_args(session, prep, args, concurrency=100, raise_on_first_error=True)
    print("cassandra: synthetic accounts created")
    cluster.shutdown()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--target", choices=["postgres", "mongo", "cassandra", "all"], default="all")
    args = parser.parse_args()
    if args.target in ("postgres", "all"):
        load_postgres()
    if args.target in ("mongo", "all"):
        load_mongo()
    if args.target in ("cassandra", "all"):
        load_cassandra()


if __name__ == "__main__":
    main()
