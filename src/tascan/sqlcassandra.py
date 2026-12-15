"""Conservative SQL-to-CQL compiler for primary-key/partition-key lookups."""
from __future__ import annotations

from dataclasses import dataclass
import sqlglot
from sqlglot import exp

TABLE_MAP = {
    "orders": "orders",
    "customers": "customers",
    "order_items": "order_items_by_order",
    "order_payments": "order_payments_by_order",
}
PARTITION_KEY = {
    "orders": "order_id",
    "customers": "customer_id",
    "order_items": "order_id",
    "order_payments": "order_id",
}


@dataclass
class CQLPlan:
    cql: str
    params: tuple


def compile_select(sql: str) -> CQLPlan:
    tree = sqlglot.parse_one(sql, read="postgres")
    if not isinstance(tree, exp.Select):
        raise NotImplementedError("Only SELECT is supported")
    tables = list(tree.find_all(exp.Table))
    if len(tables) != 1 or tables[0].name not in TABLE_MAP:
        raise NotImplementedError("Unsupported Cassandra table")
    logical = tables[0].name
    physical = TABLE_MAP[logical]
    where = tree.args.get("where")
    if not where or not isinstance(where.this, exp.EQ) or not isinstance(where.this.left, exp.Column):
        raise NotImplementedError("Cassandra prototype requires equality on the partition key")
    col = where.this.left.name
    if col != PARTITION_KEY[logical]:
        raise NotImplementedError(f"Query must constrain partition key {PARTITION_KEY[logical]}")
    lit = where.this.right
    if not isinstance(lit, exp.Literal):
        raise NotImplementedError("Partition key must be a literal")
    value = lit.this

    fields = []
    aggregate = None
    for p in tree.expressions:
        alias = p.alias_or_name
        e = p.this if isinstance(p, exp.Alias) else p
        if isinstance(e, exp.Star):
            fields = ["*"]
        elif isinstance(e, exp.Count):
            aggregate = ("count", alias or "count")
        elif isinstance(e, exp.Sum):
            aggregate = ("sum", alias or "sum", e.this.name)
        elif isinstance(e, exp.Column):
            fields.append(e.name)
        else:
            raise NotImplementedError(f"Unsupported projection: {e}")
    if aggregate:
        if aggregate[0] == "count":
            select = f"count(*) AS {aggregate[1]}"
        else:
            select = f"sum({aggregate[2]}) AS {aggregate[1]}"
    else:
        select = ", ".join(fields or ["*"])
    return CQLPlan(f"SELECT {select} FROM {physical} WHERE {col} = ?", (value,))
