from src.tascan.sqlmongo import compile_select as mongo
from src.tascan.sqlcassandra import compile_select as cass


def test_mongo_point_query():
    p = mongo("SELECT order_id, order_status FROM orders WHERE order_id='abc'")
    assert p.collection == "orders"
    assert p.pipeline[0] == {"$match": {"order_id": "abc"}}


def test_mongo_group_count():
    p = mongo("SELECT order_status, COUNT(*) AS n FROM orders GROUP BY order_status")
    assert any("$group" in stage for stage in p.pipeline)


def test_cassandra_partition_query():
    p = cass("SELECT order_id, order_status FROM orders WHERE order_id='abc'")
    assert "FROM orders" in p.cql
    assert p.params == ("abc",)
