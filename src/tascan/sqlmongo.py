"""Small, auditable SQL-to-Mongo compiler for the experiment query subset.

This is deliberately not a full SQL implementation. Unsupported constructs are
rejected so that semantic equivalence can be measured rather than assumed.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any
import sqlglot
from sqlglot import exp


@dataclass
class MongoPlan:
    collection: str
    pipeline: list[dict[str, Any]]


def _literal(node: exp.Expression) -> Any:
    if isinstance(node, exp.Literal):
        if node.is_string:
            return node.this
        try:
            return int(node.this)
        except ValueError:
            return float(node.this)
    if isinstance(node, exp.Boolean):
        return str(node.this).lower() == "true"
    raise NotImplementedError(f"Unsupported literal: {node}")


def _where(node: exp.Expression) -> dict[str, Any]:
    if isinstance(node, exp.And):
        return {"$and": [_where(node.left), _where(node.right)]}
    if isinstance(node, exp.Or):
        return {"$or": [_where(node.left), _where(node.right)]}
    ops = {
        exp.EQ: None,
        exp.GT: "$gt",
        exp.GTE: "$gte",
        exp.LT: "$lt",
        exp.LTE: "$lte",
        exp.NEQ: "$ne",
    }
    for klass, mongo_op in ops.items():
        if isinstance(node, klass):
            if not isinstance(node.left, exp.Column):
                raise NotImplementedError("left side must be a column")
            key = node.left.name
            val = _literal(node.right)
            return {key: val} if mongo_op is None else {key: {mongo_op: val}}
    raise NotImplementedError(f"Unsupported WHERE expression: {node}")


def compile_select(sql: str) -> MongoPlan:
    tree = sqlglot.parse_one(sql, read="postgres")
    if not isinstance(tree, exp.Select):
        raise NotImplementedError("Only SELECT is supported by the SQL-to-Mongo query compiler")
    tables = list(tree.find_all(exp.Table))
    if len(tables) != 1:
        raise NotImplementedError("This prototype compiler supports one collection per SELECT")
    collection = tables[0].name
    pipeline: list[dict[str, Any]] = []

    where = tree.args.get("where")
    if where:
        pipeline.append({"$match": _where(where.this)})

    group = tree.args.get("group")
    aggregate_aliases: dict[str, tuple[str, str | None]] = {}
    plain_columns: list[str] = []
    for projection in tree.expressions:
        alias = projection.alias_or_name
        expr = projection.this if isinstance(projection, exp.Alias) else projection
        if isinstance(expr, exp.Count):
            aggregate_aliases[alias or "count"] = ("count", None)
        elif isinstance(expr, exp.Sum):
            aggregate_aliases[alias or "sum"] = ("sum", expr.this.name)
        elif isinstance(expr, exp.Avg):
            aggregate_aliases[alias or "avg"] = ("avg", expr.this.name)
        elif isinstance(expr, exp.Min):
            aggregate_aliases[alias or "min"] = ("min", expr.this.name)
        elif isinstance(expr, exp.Max):
            aggregate_aliases[alias or "max"] = ("max", expr.this.name)
        elif isinstance(expr, exp.Star):
            pass
        elif isinstance(expr, exp.Column):
            plain_columns.append(expr.name)
        else:
            raise NotImplementedError(f"Unsupported projection: {expr}")

    if aggregate_aliases or group:
        gid: Any = None
        group_columns: list[str] = []
        if group:
            group_columns = [g.name for g in group.expressions if isinstance(g, exp.Column)]
            if len(group_columns) != len(group.expressions):
                raise NotImplementedError("GROUP BY supports columns only")
            if len(group_columns) == 1:
                gid = f"${group_columns[0]}"
            elif group_columns:
                gid = {c: f"${c}" for c in group_columns}
        stage: dict[str, Any] = {"_id": gid}
        for alias, (op, col) in aggregate_aliases.items():
            if op == "count":
                stage[alias] = {"$sum": 1}
            else:
                stage[alias] = {f"${op}": f"${col}"}
        pipeline.append({"$group": stage})
        project: dict[str, Any] = {"_id": 0}
        for c in group_columns:
            project[c] = "$_id" if len(group_columns) == 1 else f"$_id.{c}"
        for alias in aggregate_aliases:
            project[alias] = 1
        pipeline.append({"$project": project})
    elif plain_columns:
        pipeline.append({"$project": {"_id": 0, **{c: 1 for c in plain_columns}}})
    else:
        pipeline.append({"$project": {"_id": 0}})

    order = tree.args.get("order")
    if order:
        sort_spec = {}
        for ordered in order.expressions:
            col = ordered.this.name
            sort_spec[col] = -1 if ordered.args.get("desc") else 1
        pipeline.append({"$sort": sort_spec})

    limit = tree.args.get("limit")
    if limit:
        pipeline.append({"$limit": int(limit.expression.this)})

    return MongoPlan(collection, pipeline)
