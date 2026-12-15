from __future__ import annotations
from datetime import date, datetime
from decimal import Decimal
from typing import Any


def scalar(v: Any):
    if isinstance(v, Decimal):
        return round(float(v), 9)
    if isinstance(v, float):
        return round(v, 9)
    if isinstance(v, (datetime, date)):
        return v.isoformat()
    return v


def normalize_rows(rows: list[dict]) -> list[dict]:
    normalized = [{str(k): scalar(v) for k, v in row.items()} for row in rows]
    return sorted(normalized, key=lambda r: tuple((k, repr(r[k])) for k in sorted(r)))
