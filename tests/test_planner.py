from src.tascan.planner import Contract, analyze_sql, plan


def test_analysis():
    q = analyze_sql("SELECT order_id FROM orders WHERE order_id='x'")
    assert q.tables == frozenset({"orders"})
    assert q.has_predicate
    assert not q.mutating


def test_mongo_strict_uses_guard():
    p = plan("UPDATE accounts SET balance=1 WHERE account_id='a'", "mongo", Contract.STRICT_SERIALIZABLE)
    assert p.mode == "guarded_tx"


def test_cassandra_strict_rejects_general_write():
    p = plan("UPDATE accounts SET balance=1 WHERE account_id='a'", "cassandra", Contract.STRICT_SERIALIZABLE)
    assert p.mode == "reject"
