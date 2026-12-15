# Publication Roadmap (2022–2026 literature window)

## Phase 1 — Freeze the scope

Target problem: SQL execution over heterogeneous NoSQL systems with an explicit transaction/correctness contract.

Recommended paper boundary:

- one relational reference: PostgreSQL;
- two NoSQL families: MongoDB (document) and Cassandra (wide-column);
- one real Kaggle dataset: Olist;
- one generated concurrency workload for transactional anomaly tests;
- SQL subset clearly specified and tested for semantic equivalence.

Avoid expanding to graph/key-value systems in version 1 unless the core results are already complete.

## Phase 2 — Systematic recent literature review

Search publication years **2022 through 2026 inclusive**.

Databases/sources:

- ACM Digital Library
- IEEE Xplore
- ScienceDirect/Elsevier
- SpringerLink
- Wiley
- USENIX
- VLDB/CIDR proceedings
- arXiv only for very recent work not yet formally published; label preprints explicitly

Suggested search strings:

1. `("SQL" AND "NoSQL" AND translation) AND (transaction OR ACID)`
2. `("NoSQL" AND transaction AND serializability)`
3. `(MongoDB OR Cassandra) AND (consistency level OR isolation OR transaction) AND benchmark`
4. `("distributed database" AND isolation testing)`
5. `(CAP OR PACELC) AND NoSQL AND experimental`
6. `("query translation" AND MongoDB AND SQL)`
7. `("transaction management" AND document database)`

Inclusion criteria:

- 2022–2026;
- English;
- peer-reviewed journal/conference, with selected recent preprints only when necessary;
- directly addresses SQL/NoSQL translation, transaction guarantees, consistency, isolation checking, or experimental DB benchmarking;
- method/result details sufficient to extract a comparison dimension.

Exclusion criteria:

- opinion/blog-only pieces;
- purely educational SQL-vs-NoSQL comparisons;
- papers with no method details;
- unrelated text-to-SQL/NL-to-SQL work;
- studies outside the date window except foundational theory cited in a separate background paragraph if the journal permits it.

Use `literature_matrix.csv` as the extraction form.

## Phase 3 — Finalize the research gap

The gap should be stated as a conjunction, not as “nobody has studied NoSQL ACID.” Recent work clearly has.

Candidate gap:

> Recent studies separately address SQL-to-NoSQL query translation, NoSQL consistency/performance, distributed transaction mechanisms, and isolation verification. A reproducible cross-backend framework that compiles SQL together with an explicit correctness contract, refuses unsupported semantic weakening, and evaluates result equivalence, ACID anomalies, CAP failures, and performance on the same application dataset remains insufficiently evaluated.

Validate this wording against the final literature search before submission.

## Phase 4 — Architecture and formal model

Define:

- SQL statement/transaction `Q`;
- backend capability vector `B`;
- requested contract `G`;
- access/invariant graph `I`;
- execution plan `P = f(Q,B,G,I)`.

Suggested contract vector:

`G = <A, C_app, I_level, D_level, availability_policy>`

Where:

- `A`: atomicity scope required;
- `C_app`: set of application invariants;
- `I_level`: e.g. snapshot, serializable, strict-serializable target;
- `D_level`: acknowledgement/durability requirement;
- `availability_policy`: fail-closed or best-effort under partition.

The planner must output one of `native`, `guarded`, `reject`.

Formal properties to prove for the supported guarded subset:

1. all transactions that share an invariant guard create a write-write conflict;
2. ordered/unique guard acquisition prevents concurrent invariant-breaking commits in the tested pattern;
3. unsupported query shapes are rejected before execution;
4. semantic equivalence is defined as normalized result equality for the supported SQL subset.

Do not claim a universal proof for arbitrary SQL unless predicate/range locking is fully implemented.

## Phase 5 — Dataset and schema mappings

### PostgreSQL
Load Olist as relational tables close to the CSV structure.

### MongoDB
Start with collection-per-table to isolate translation effects. Add a second embedded/document-optimized mapping only as an ablation, because otherwise data-model changes confound the database comparison.

### Cassandra
Use access-pattern tables such as `order_items_by_order` and `order_payments_by_order`. Disclose that joins/aggregates requiring full scans are not comparable to relational plans.

## Phase 6 — Query corpus

Create 30–50 SQL queries grouped by complexity:

- Q1: single-key point lookup;
- Q2: predicate selection;
- Q3: projection;
- Q4: single-partition aggregate;
- Q5: global aggregate;
- Q6: group by;
- Q7: order+limit;
- Q8: two-table join;
- Q9: three-table join;
- Q10: transactional update pair.

Every query must declare which backends can preserve its semantics. Unsupported combinations are part of the result, not missing data.

## Phase 7 — ACID tests

### Atomicity
Inject an exception after the first write of a two-write transaction. Verify exact pre-state after abort.

### Consistency
Use explicit invariants:

- balance conservation;
- balances never negative;
- order amount equals generated payment amount for synthetic transactional orders;
- at least one on-call record remains true in the write-skew test.

### Isolation
Run at least:

- lost update;
- write skew;
- non-repeatable read where relevant;
- phantom/predicate anomaly only if the gateway supports range contracts.

### Durability
Commit, record acknowledgement, restart/failover, re-read.

## Phase 8 — CAP/PACELC experiments

Healthy phase -> partition phase -> heal phase.

At each phase measure:

- operation success rate;
- p50/p95/p99 latency;
- stale-read rate;
- write acknowledgement failures;
- convergence/recovery time.

Use at least two profiles:

- **strict/fail-closed**: majority/quorum style settings;
- **available/weaker**: a configuration that remains available where the backend permits it.

## Phase 9 — Performance and scalability

Concurrency: `1, 5, 10, 25, 50, 100` clients.

Workloads:

- read-heavy 95/5;
- balanced 50/50;
- write-heavy 5/95;
- read-modify-write contention;
- join/aggregation query set where supported.

Measure:

- throughput;
- p50/p95/p99;
- abort/retry rate;
- CPU%;
- RSS/memory;
- disk/network I/O if available.

## Phase 10 — Ablations

Minimum ablations:

A0. Native backend, no TASCAN.

A1. TASCAN parser/translation only.

A2. + capability/rejection logic.

A3. + invariant guard.

A4. strongest mechanism for every transaction (always-guarded baseline).

A5. full contract-aware TASCAN.

This isolates where the correctness improvement and overhead originate.

## Phase 11 — Statistical plan

- >=5 independent repetitions per configuration;
- fixed warm-up, then fixed measurement period;
- report median and 95% CI;
- p50/p95/p99 latency;
- Fisher exact/chi-square for anomaly proportions;
- effect sizes for performance differences;
- multiple-comparison correction for pairwise tests.

## Phase 12 — Paper structure

1. Introduction
2. Background and terminology
3. Related work (2022–2026)
4. Gap and research questions
5. TASCAN architecture
6. Formal contract/planning model
7. Experimental methodology
8. Dataset and workloads
9. Results: equivalence
10. Results: ACID/isolation
11. Results: CAP/faults
12. Results: performance/scalability
13. Ablation
14. Discussion and novel findings
15. Threats to validity
16. Reproducibility statement
17. Conclusion

## Phase 13 — What qualifies as a novel finding?

Do not decide the finding before experiments. Pre-register decision rules such as:

- If native Mongo snapshot shows write skew but guarded mode does not across all repeated trials, report an isolation-correctness improvement with its overhead.
- If strict Mongo loses availability under loss of quorum while weaker reads remain available/stale, quantify the CAP trade-off rather than calling one setting “better.”
- If Cassandra rejects a class of SQL transaction that Mongo executes, report a capability/semantic boundary, not a Cassandra failure.
- If contract-aware enforcement is materially faster than always-guarded while retaining the same observed anomaly rate, that is the strongest candidate novel empirical finding.

## Phase 14 — Threats to validity

Include:

- one real application dataset may not generalize;
- generated transaction fixture is not an original Olist workload;
- data modeling differs across paradigms;
- container scheduling can influence tail latency;
- SQL subset limits expressiveness;
- anomaly tests provide empirical evidence, not a full formal verification of the DBMS;
- CAP outcomes depend on exact topology and client placement.
