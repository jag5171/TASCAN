from __future__ import annotations
import os
from threading import Barrier
from pymongo import MongoClient
from pymongo.read_concern import ReadConcern
from pymongo.write_concern import WriteConcern
from pymongo.errors import PyMongoError
from ..sqlmongo import compile_select


class MongoAdapter:
    def __init__(self, uri: str | None = None, dbname: str | None = None):
        self.uri = uri or os.getenv("MONGODB_URI", "mongodb://localhost:27017,localhost:27018,localhost:27019/?replicaSet=rs0")
        self.client = MongoClient(self.uri, serverSelectionTimeoutMS=10000)
        self.db = self.client[dbname or os.getenv("MONGODB_DB", "olist")]

    def query(self, sql: str):
        plan = compile_select(sql)
        return list(self.db[plan.collection].aggregate(plan.pipeline))


    def reset_balances(self, ids: list[str], value: float = 1000.0):
        self.db.accounts.update_many({"_id": {"$in": ids}}, {"$set": {"balance": value, "version": 0}})

    def transfer(self, src: str, dst: str, amount: float, fail: bool = False):
        wc = WriteConcern("majority", j=True)
        rc = ReadConcern("snapshot")
        with self.client.start_session() as s:
            s.start_transaction(read_concern=rc, write_concern=wc)
            try:
                src_doc = self.db.accounts.find_one({"_id": src}, session=s)
                if src_doc is None or float(src_doc["balance"]) < amount:
                    raise ValueError("insufficient funds")
                self.db.accounts.update_one({"_id": src}, {"$inc": {"balance": -amount, "version": 1}}, session=s)
                if fail:
                    raise RuntimeError("injected failure")
                self.db.accounts.update_one({"_id": dst}, {"$inc": {"balance": amount, "version": 1}}, session=s)
                s.commit_transaction()
            except Exception:
                s.abort_transaction()
                raise

    def balances(self, ids: list[str]):
        docs = self.db.accounts.find({"_id": {"$in": ids}}, {"balance": 1})
        return {d["_id"]: float(d["balance"]) for d in docs}

    def reset_oncall(self):
        self.db.oncall.update_many({}, {"$set": {"on_call": True}})
        self.db.tx_guards.update_one({"_id": "oncall"}, {"$set": {"version": 0}}, upsert=True)

    def oncall_state(self):
        return {d["_id"]: bool(d["on_call"]) for d in self.db.oncall.find({})}

    def write_skew_worker(self, doctor_to_disable: str, barrier: Barrier, strict_guard: bool) -> tuple[bool, str]:
        wc = WriteConcern("majority", j=True)
        rc = ReadConcern("snapshot")
        try:
            with self.client.start_session() as s:
                s.start_transaction(read_concern=rc, write_concern=wc)
                docs = list(self.db.oncall.find({}, session=s))
                if sum(1 for d in docs if d.get("on_call")) < 2:
                    s.abort_transaction()
                    return False, "precondition-false"
                barrier.wait(timeout=10)
                if strict_guard:
                    # Generated conflict key for the cross-document invariant:
                    # at least one doctor must remain on call. Concurrent strict
                    # transactions must write the same guard document.
                    self.db.tx_guards.update_one({"_id": "oncall"}, {"$inc": {"version": 1}}, session=s)
                self.db.oncall.update_one({"_id": doctor_to_disable}, {"$set": {"on_call": False}}, session=s)
                s.commit_transaction()
                return True, "committed"
        except PyMongoError as e:
            return False, f"mongo-error:{type(e).__name__}"
        except Exception as e:
            return False, f"error:{type(e).__name__}"
