# Results Tables to Fill After Running Experiments

## Table R1 — Query semantic equivalence

| Query family | Backend | Queries executed | Exact matches | Mismatches | Unsupported/rejected | Equivalence rate |
|---|---:|---:|---:|---:|---:|---:|
| Point lookup | MongoDB |  |  |  |  |  |
| Point lookup | Cassandra |  |  |  |  |  |
| Aggregate | MongoDB |  |  |  |  |  |
| Aggregate | Cassandra |  |  |  |  |  |
| Join | MongoDB |  |  |  |  |  |
| Join | Cassandra |  |  |  |  |  |

## Table R2 — ACID property checks

| Backend/mode | Atomicity failures | Consistency violations | Isolation anomalies | Durability failures |
|---|---:|---:|---:|---:|
| PostgreSQL serializable |  |  |  |  |
| Mongo native snapshot |  |  |  |  |
| Mongo TASCAN guarded |  |  |  |  |
| Cassandra native/tunable |  |  |  |  |

## Table R3 — Write-skew ablation

| Mode | Trials | Both committed | One/both aborted | Invariant violations | Violation rate | Median latency |
|---|---:|---:|---:|---:|---:|---:|
| Mongo native snapshot |  |  |  |  |  |  |
| TASCAN guard |  |  |  |  |  |  |

## Table R4 — CAP partition results

| Backend/profile | Healthy availability | Partition availability | Healthy p95 | Partition p95 | Stale-read rate | Recovery time |
|---|---:|---:|---:|---:|---:|---:|
| Mongo strict |  |  |  |  |  |  |
| Mongo weaker |  |  |  |  |  |  |
| Cassandra ONE |  |  |  |  |  |  |
| Cassandra QUORUM |  |  |  |  |  |  |

## Table R5 — Performance/scalability

| Backend/mode | Clients | Throughput ops/s | p50 ms | p95 ms | p99 ms | Abort/error rate |
|---|---:|---:|---:|---:|---:|---:|
| PostgreSQL | 1 |  |  |  |  |  |
| Mongo | 1 |  |  |  |  |  |
| Cassandra | 1 |  |  |  |  |  |

## Table R6 — Ablation

| Variant | Equivalence | Anomaly rate | Throughput | p95 latency | Unsupported-contract detection |
|---|---:|---:|---:|---:|---:|
| Native |  |  |  |  |  |
| Translation only |  |  |  |  |  |
| + capability guard |  |  |  |  |  |
| + invariant guard |  |  |  |  |  |
| Full contract-aware |  |  |  |  |  |
