# TASCAN Experiment Kit

**TASCAN = Transaction-Aware SQL Contract enforcement over NoSQL**

This repository is a research starter kit for an experiment-based paper on executing SQL semantics over NoSQL backends while explicitly testing transaction correctness, isolation anomalies, durability, and CAP behavior under faults.

## Candidate paper title

**TASCAN: Transaction-Aware SQL Contract Enforcement over Heterogeneous NoSQL Databases under ACID and CAP Faults**

Alternative title:

**From SQL Semantics to NoSQL Guarantees: A Contract-Aware Gateway with ACID Verification and CAP Fault Injection**

## Core research idea

Most comparisons ask which database is faster. TASCAN asks a stronger question:

> Given a SQL statement or transaction plus a declared correctness contract, can a gateway preserve the requested semantics on a heterogeneous NoSQL backend, and what latency, throughput, abort-rate, and availability cost is paid to do so?

The prototype uses three execution outcomes:

1. **native** — backend semantics already satisfy the requested contract;
2. **guarded** — TASCAN adds a generated conflict/invariant guard to strengthen isolation for a declared invariant group;
3. **reject** — the backend cannot safely preserve the requested contract for that query shape, so TASCAN refuses instead of silently weakening semantics.

This last outcome is intentional. A query translator that returns a result while changing transaction semantics is not semantically equivalent.

## Proposed architecture

```text
SQL / transaction
      |
      v
+---------------------------+
| 1. SQL Parser/Normalizer  |  SQLGlot prototype; Calcite/Trino is a future extension
+---------------------------+
      |
      v
+---------------------------+
| 2. Contract Analyzer      |  read/write set, tables, predicates, joins, invariant group
+---------------------------+
      |
      v
+---------------------------+
| 3. Capability Matrix      |  backend-supported atomicity/isolation/consistency/query features
+---------------------------+
      |
      v
+---------------------------+
| 4. Contract Planner       |  native / guarded / reject
+---------------------------+
      |
      +-------------------+---------------------+
      |                   |                     |
      v                   v                     v
  PostgreSQL           MongoDB              Cassandra
  reference            document              wide-column
      |                   |                     |
      +-------------------+---------------------+
                          |
                          v
+------------------------------------------------------+
| 5. Verification Harness                              |
| query equivalence | A | C | I | D | CAP | latency   |
+------------------------------------------------------+
```

### Candidate novelty to validate

The novelty claim should be phrased cautiously until the systematic review is complete:

> TASCAN combines SQL semantic translation, per-query/per-transaction correctness contracts, capability-aware execution planning, generated invariant-conflict guards, black-box ACID anomaly checks, and CAP fault injection in one reproducible cross-backend framework.

Do **not** claim that this combination is globally unique until the final database search is completed.

## Research questions

- **RQ1 — SQL semantic equivalence:** For the supported SQL subset, do MongoDB/Cassandra results match a PostgreSQL reference on identical Olist data?
- **RQ2 — Atomicity and consistency:** Under injected failures, are multi-entity business invariants preserved?
- **RQ3 — Isolation:** Does guarded execution eliminate observed write-skew/lost-update anomalies that remain possible under weaker/native isolation?
- **RQ4 — Durability:** Do acknowledged committed writes survive process/node failure and recovery under the configured durability level?
- **RQ5 — CAP behavior:** During network partitions, what fraction of operations remain available, and what consistency/latency behavior is observed under strict versus weaker profiles?
- **RQ6 — Performance cost:** What are the p50/p95/p99 latency, throughput, abort rate, CPU, and memory costs of stronger contracts?
- **RQ7 — Cross-model generality:** Which guarantees can be preserved on a document store versus a wide-column store without changing application SQL?
- **RQ8 — Ablation:** Which TASCAN component actually contributes to correctness and what overhead does each component add?

## Hypotheses

- **H1:** Supported SQL queries executed through TASCAN are result-equivalent to PostgreSQL for the tested dataset and query corpus.
- **H2:** MongoDB native snapshot transactions can expose a write-skew invariant violation in the designed concurrent workload, whereas the TASCAN guard prevents the observed violation by forcing a conflict.
- **H3:** Stronger consistency/durability settings increase tail latency and/or reduce availability under partition compared with weaker native settings.
- **H4:** Capability-aware rejection prevents false claims of strict serializability on unsupported cross-partition Cassandra transactions.
- **H5:** Contract-aware enforcement adds less overhead than indiscriminately applying the strongest available mechanism to every operation. This requires an additional always-strict ablation implementation before publication.

## Dataset

Primary application dataset: **Brazilian E-Commerce Public Dataset by Olist**, distributed on Kaggle.

Core files used by this kit:

- `olist_orders_dataset.csv`
- `olist_customers_dataset.csv`
- `olist_order_items_dataset.csv`
- `olist_order_payments_dataset.csv`
- `olist_products_dataset.csv`
- `olist_sellers_dataset.csv`

The downloader intentionally retrieves the dataset from Kaggle rather than redistributing it. This preserves source attribution and avoids silently bundling a stale copy.

TASCAN also creates a small **synthetic transactional fixture** (`accounts`, `oncall`, and `tx_guards`) using Olist customer identifiers. The fixture is needed because the original Olist files are historical observations, not an executable transactional application.

## Backends and why they are included

### PostgreSQL
Correctness reference. Run at `SERIALIZABLE` for transaction tests.

### MongoDB replica set
Main NoSQL target. Multi-document transactions are used with snapshot read concern and majority+journaled writes. The write-skew experiment demonstrates why “ACID transaction” and “serializable isolation” must not be treated as synonyms.

### Cassandra
Contrast backend for tunable consistency and partition-oriented data modeling. The prototype supports partition-key SQL lookups and deliberately rejects arbitrary strict-serializable multi-partition write transactions.

## Experiment matrix

| ID | Experiment | Main outcome |
|---|---|---|
| E0 | Dataset/load validation | row/document counts, null/type checks |
| E1 | SQL result equivalence | exact normalized result match vs PostgreSQL |
| E2 | Query performance | throughput; p50/p95/p99 latency; error rate |
| E3 | Atomicity fault injection | all-or-none after forced exception |
| E4 | Business consistency | conserved balances; nonnegative constraints; unique IDs |
| E5 | Isolation anomaly | write-skew violation rate, commit/abort counts |
| E6 | Durability | committed value survives primary/node restart |
| E7 | CAP partition | availability fraction, latency, consistency failures |
| E8 | Concurrency scalability | 1/5/10/25/50/100 clients |
| E9 | Dataset scale | original Olist plus deterministic 2x/5x/10x expansion if needed |
| E10 | Ablation | native vs guard; capability check on/off; strong vs weak consistency |

## What counts as a strict ACID check here?

Do not use a single arbitrary “ACID score.” Report properties separately.

- **Atomicity:** after an injected failure, either every intended write is visible or none is.
- **Consistency:** declared application invariants remain true before and after every committed transaction.
- **Isolation:** test concrete anomalies (write skew, lost update, non-repeatable read where applicable) and report the claimed isolation level precisely.
- **Durability:** after acknowledged commit and subsequent restart/failover, the committed value remains.

For the paper, reserve **strict serializability** for experiments that additionally establish real-time ordering; the starter code currently targets conflict/serializability behavior for declared invariant groups and should not overclaim a universal proof.

## CAP methodology

CAP is evaluated only **when a partition is actually injected**. Outside partitions, use PACELC-style latency/consistency discussion rather than saying a system “chooses two of three” at all times.

During the MongoDB partition experiment, majority writes/reads are expected to fail or become unavailable when a quorum cannot be reached. That is correct behavior for a strict consistency profile. For Cassandra, the starter directly compares `ONE` and `QUORUM`; for MongoDB, add a weaker/local-read profile as a publication ablation if you want a same-backend availability-versus-staleness comparison.

Recommended CAP metrics:

- successful-operation ratio during partition;
- stale-read rate;
- acknowledged-write loss after healing;
- p95/p99 latency during healthy vs partitioned phases;
- time to recover normal availability after healing;
- divergence window across replicas where measurable.

## Quick start: reproducible Docker path

### 1. Build the Python runner

```bash
make build
```

### 2. Start PostgreSQL + MongoDB replica set

```bash
make up-core
```

For Cassandra experiments, also run:

```bash
make up-cassandra
```

A 3-node Cassandra + 3-node MongoDB setup is memory intensive. For the full stack, 12–16 GB free RAM is safer than a small laptop allocation.

### 3. Download the Kaggle dataset

```bash
make download
```

This writes CSV files to `data/raw/`. If you only want to verify the infrastructure before downloading Kaggle data, `make smoke-data` creates a tiny synthetic Olist-shaped dataset; never use that smoke dataset for publication results.

### 4. Load backends

```bash
make load-pg
make load-mongo
make load-cassandra
```

### 5. Verify SQL result equivalence

```bash
make equivalence
```

Output: `results/query_equivalence.csv`

### 6. Run ACID/isolation experiments

```bash
make acid
```

Output: `results/acid_results.csv`

### 7. Run performance tests

```bash
make perf-pg
make perf-mongo
make perf-cassandra
```

### 8. CAP fault injection

Run the orchestrated experiment from the host shell:

```bash
make cap
```

The shell script runs probes inside the Docker `runner` (so database service names resolve correctly), injects real Docker-network partitions, and then heals the clusters. It records MongoDB majority behavior and Cassandra `ONE` versus `QUORUM` behavior in `results/cap_results.csv`.

### 9. Summarize

```bash
make summarize
```

Output: `results/summary.json`

## Durability test protocol

1. Record balances for two fixture accounts.
2. Execute and commit a transfer with majority+journaled write concern.
3. Run `scripts/restart_mongo_primary.sh`.
4. Wait until a primary is elected.
5. Re-read the account documents with majority read concern.
6. Mark durability PASS only if the acknowledged state is retained.

Automate these steps before publication; the restart helper is included because failure injection must be visible and repeatable.

## Statistical analysis for the paper

For each performance configuration, use at least 5 independent runs after warm-up. Report median and 95% confidence intervals, not only a single average. For latency distributions report p50/p95/p99. For anomaly frequencies compare proportions with Fisher's exact test when counts are small or chi-square when appropriate. For multiple backends/concurrency levels use factorial ANOVA only if assumptions are satisfied; otherwise prefer Kruskal-Wallis plus corrected pairwise tests. Always report effect sizes.

## Reproducibility checklist

Record in the manuscript and artifact:

- exact Docker image versions/digests;
- host CPU, RAM, SSD and OS;
- Python package lock file (`pip freeze > environment-lock.txt`);
- dataset source/version/date;
- random seeds;
- database indexes and replication factors;
- read/write consistency settings;
- warm-up duration;
- number of repetitions;
- raw per-operation results, not only summary tables;
- exact fault-injection timestamps;
- all failed/aborted operations.

## Important limitations of this starter

1. The SQL compiler is intentionally a **small auditable subset**, not a complete SQL engine.
2. Cassandra uses access-pattern-oriented tables; this is correct NoSQL modeling but must be disclosed when comparing query performance.
3. MongoDB guarded isolation currently demonstrates one declared invariant group (`oncall`). General predicate-lock synthesis is future work.
4. The package does not claim full strict serializability on all backends.
5. Full publication claims require repeated experiments on controlled hardware and completion of the recent-literature search protocol in `paper/ROADMAP.md`.

## Recommended publication contribution statement

A defensible contribution set is:

1. a transaction-aware SQL-to-NoSQL contract model;
2. a capability-aware planner that refuses semantic weakening;
3. an invariant-guard mechanism for selected cross-document serializability hazards;
4. an experiment harness that jointly evaluates query equivalence, ACID behavior, CAP faults, and performance;
5. a reproducible evaluation on a real Kaggle e-commerce dataset plus generated concurrency workloads.

Do not state performance superiority or “zero anomalies” until the supplied experiments have actually been executed on your hardware.
