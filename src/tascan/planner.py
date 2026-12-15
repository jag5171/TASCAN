from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
from typing import FrozenSet
import sqlglot
from sqlglot import exp


class Contract(str, Enum):
    NATIVE = "native"
    STRICT_SERIALIZABLE = "strict_serializable"
    AVAILABLE = "available"


@dataclass(frozen=True)
class BackendCapabilities:
    name: str
    multi_document_atomic: bool
    native_serializable: bool
    linearizable_conditional_write: bool
    arbitrary_joins: bool
    partitioned: bool


CAPABILITIES = {
    "postgres": BackendCapabilities("postgres", True, True, True, True, False),
    # MongoDB multi-document transactions are atomic and snapshot-isolated.
    # TASCAN adds an invariant guard for the benchmarked write-skew patterns.
    "mongo": BackendCapabilities("mongo", True, False, True, True, True),
    # Cassandra LWT is linearizable for conditional operations, but arbitrary
    # multi-partition serializable transactions are not treated as native.
    "cassandra": BackendCapabilities("cassandra", False, False, True, False, True),
}


@dataclass(frozen=True)
class QueryContract:
    tables: FrozenSet[str]
    operation: str
    has_join: bool
    has_predicate: bool
    mutating: bool


@dataclass(frozen=True)
class ExecutionPlan:
    backend: str
    requested_contract: Contract
    mode: str
    reason: str


def analyze_sql(sql: str) -> QueryContract:
    tree = sqlglot.parse_one(sql, read="postgres")
    tables = frozenset(t.name for t in tree.find_all(exp.Table))
    has_join = any(True for _ in tree.find_all(exp.Join))
    has_predicate = tree.find(exp.Where) is not None
    operation = tree.key.upper()
    mutating = isinstance(tree, (exp.Update, exp.Insert, exp.Delete, exp.Merge))
    return QueryContract(tables, operation, has_join, has_predicate, mutating)


def plan(sql: str, backend: str, requested: Contract) -> ExecutionPlan:
    if backend not in CAPABILITIES:
        raise ValueError(f"Unknown backend: {backend}")
    cap = CAPABILITIES[backend]
    q = analyze_sql(sql)

    if q.has_join and not cap.arbitrary_joins:
        return ExecutionPlan(backend, requested, "reject", "backend has no arbitrary join semantics for this SQL shape")

    if requested == Contract.NATIVE:
        return ExecutionPlan(backend, requested, "native", "use backend-native semantics")

    if requested == Contract.AVAILABLE:
        return ExecutionPlan(backend, requested, "available", "prefer availability / weaker consistency profile")

    if requested == Contract.STRICT_SERIALIZABLE:
        if cap.native_serializable:
            return ExecutionPlan(backend, requested, "native_strict", "backend exposes serializable transactions")
        if backend == "mongo" and cap.multi_document_atomic and cap.linearizable_conditional_write:
            return ExecutionPlan(backend, requested, "guarded_tx", "use native transaction plus generated invariant guard")
        return ExecutionPlan(
            backend,
            requested,
            "reject",
            "strict serializable contract is not safely implementable for arbitrary multi-partition statements by this prototype",
        )

    raise ValueError(requested)
