from __future__ import annotations
import os
from decimal import Decimal
from psycopg_pool import ConnectionPool


class PostgresAdapter:
    def __init__(self, dsn: str | None = None, max_size: int = 64):
        self.dsn = dsn or os.getenv("POSTGRES_DSN", "postgresql://tascan:tascan@localhost:5432/olist")
        self.pool = ConnectionPool(self.dsn, min_size=1, max_size=max_size, open=True)

    def close(self):
        self.pool.close()

    def query(self, sql: str):
        with self.pool.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(sql)
                cols = [d.name for d in cur.description]
                return [dict(zip(cols, row)) for row in cur.fetchall()]

    def reset_balances(self, ids: list[str], value: float = 1000.0):
        with self.pool.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("UPDATE accounts SET balance=%s, version=0 WHERE account_id = ANY(%s)", (value, ids))
            conn.commit()

    def transfer(self, src: str, dst: str, amount: float, fail: bool = False):
        with self.pool.connection() as conn:
            conn.execute("SET TRANSACTION ISOLATION LEVEL SERIALIZABLE")
            with conn.cursor() as cur:
                cur.execute("SELECT balance FROM accounts WHERE account_id=%s FOR UPDATE", (src,))
                row = cur.fetchone()
                if row is None:
                    raise ValueError("source account missing")
                bal = Decimal(row[0])
                if bal < Decimal(str(amount)):
                    raise ValueError("insufficient funds")
                cur.execute("UPDATE accounts SET balance=balance-%s, version=version+1 WHERE account_id=%s", (amount, src))
                if fail:
                    raise RuntimeError("injected failure")
                cur.execute("UPDATE accounts SET balance=balance+%s, version=version+1 WHERE account_id=%s", (amount, dst))
            conn.commit()

    def balances(self, ids: list[str]):
        with self.pool.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT account_id,balance FROM accounts WHERE account_id = ANY(%s) ORDER BY account_id", (ids,))
                return {a: float(b) for a, b in cur.fetchall()}
