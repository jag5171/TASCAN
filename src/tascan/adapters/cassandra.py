from __future__ import annotations
import os
from cassandra.cluster import Cluster
from cassandra import ConsistencyLevel
from ..sqlcassandra import compile_select


class CassandraAdapter:
    def __init__(self):
        hosts = os.getenv("CASSANDRA_CONTACT_POINTS", "127.0.0.1").split(",")
        port = int(os.getenv("CASSANDRA_PORT", "9042"))
        self.cluster = Cluster(hosts, port=port)
        self.session = self.cluster.connect(os.getenv("CASSANDRA_KEYSPACE", "olist"))

    def close(self):
        self.cluster.shutdown()

    def query(self, sql: str, consistency=ConsistencyLevel.QUORUM):
        plan = compile_select(sql)
        stmt = self.session.prepare(plan.cql)
        stmt.consistency_level = consistency
        rows = self.session.execute(stmt, plan.params)
        return [r._asdict() for r in rows]

    def strict_transaction_supported(self, sql_statements: list[str]) -> bool:
        # Conservative research prototype: arbitrary cross-partition SQL write
        # transactions are rejected instead of silently weakened.
        return False
