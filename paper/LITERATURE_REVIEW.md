# Recent Literature Review: 2022–2026

This is a focused seed review for the paper. It is not a substitute for a final systematic search/export from ACM, IEEE, Scopus/Web of Science or equivalent indexing databases.

## 1. SQL-to-NoSQL and schema-independent querying

**Nurhadi, Kadir & Surin (2022), “Complex SQL-NoSQL Query Translation for Data Lake Management.”** The study uses an ANTLR-based interpreter that tokenizes/parses SQL and generates NoSQL operations, then evaluates translation-related criteria. It demonstrates that SQL-to-NoSQL translation is feasible, but the paper does not jointly verify transaction isolation anomalies and CAP behavior under fault injection.

**Cabral et al. (2023), “Enabling schema-independent data retrieval queries in MongoDB.”** The work addresses query stability despite schema evolution, using an algebra/code-generation approach and reporting throughput gains. It focuses on retrieval/schema independence rather than transaction-contract preservation across heterogeneous NoSQL systems.

**Čorovčák & Koupil (2025), “SQL vs NoSQL: Six Systems Compared.”** This study compares expressive power and performance across six systems and highlights that different query/data models have different strengths. It is useful for benchmark design, but it is not a transaction-aware SQL contract gateway.

## 2. Transactions and consistency in NoSQL

**Idziorek et al. (USENIX ATC 2023), “Distributed Transactions at Scale in Amazon DynamoDB.”** The paper shows that a large-scale key-value service can add ACID distributed transactions using timestamp ordering. It is strong evidence that NoSQL and transactions are not mutually exclusive, but it is backend-specific rather than a SQL-to-multiple-NoSQL semantic layer.

**Ferreira, Mendonça & Andrade (2025), “Experimental Performance Analysis of Data Consistency Levels in NoSQL Databases.”** The study experimentally compares consistency configurations in Cassandra, MongoDB and Redis and shows measurable performance cost when stronger consistency is selected. It motivates explicit consistency-level measurement in TASCAN.

**Mendonça et al. (IEEE Access 2025), “Benchmarking Consistency Levels of Cloud-Distributed NoSQL Databases Using YCSB.”** This multi-region benchmark evaluates consistency choices with YCSB and reports major throughput/latency penalties for stronger settings in some systems. It motivates CAP/PACELC-aware evaluation rather than performance-only claims.

**Alflahi, Mohammed & Alsammani (Information Systems, 2026), “A Scalable Transaction Management Framework for Consistent Document-Oriented NoSQL Databases.”** The framework adds transaction lifecycle management, operation classification, conflict detection and adaptive locking around document-oriented NoSQL, with MongoDB as the main reference system. This is the closest recent work to the transaction-management part of TASCAN. TASCAN must therefore differentiate itself through SQL semantic contracts, capability-aware cross-backend planning, exact query-result equivalence and integrated CAP fault experiments.

## 3. Transaction/isolation verification

**Clark et al. (EuroSys 2024), “Validating Database System Isolation Level Implementations with Version Certificate Recovery.”** This work emphasizes that claimed isolation levels should be checked against execution histories, not merely trusted from configuration labels. It supports using anomaly/history verification as part of the evaluation.

**Li et al. (ISSTA 2024), “DBStorm: Generating Various Effective Workloads for Testing Isolation Levels.”** DBStorm automatically generates effective workloads targeting isolation-level behavior and found bugs across popular DBMSs. It motivates systematic anomaly-triggering workloads instead of a few ad-hoc concurrent tests.

**Liu, Weng & Li (CIDR 2024), “Leopard: A General Test Suite for Isolation Level Verification.”** Leopard is a black-box suite for validating isolation behavior from client-side traces. This reinforces the methodology of treating isolation as an externally testable contract.

## 4. Cross-system performance benchmarking

**Pantelic et al. (Future Internet, 2026), “Benchmarking SQL and NoSQL Persistence in Microservices Under Variable Workloads.”** It compares persistence configurations across changing workload conditions, supporting the need to report workload-sensitive performance rather than one global winner.

**Abbasi et al. (Procedia Computer Science, 2026), “Multi-Database NoSQL Performance Analysis: Empirical Selection Framework for Cloud-Native Applications.”** It compares five NoSQL systems using YCSB across dataset scales and concurrency. This motivates multi-scale and tail-latency evaluation.

## 5. Research gap extracted from this review

The recent literature provides strong components:

- SQL-to-NoSQL translation;
- schema-independent NoSQL querying;
- backend-specific distributed transaction mechanisms;
- consistency-level benchmarking;
- isolation-level verification;
- cross-system performance benchmarking.

The research opportunity is to **integrate these dimensions in a single explicit contract model**. The strongest gap is therefore not “NoSQL lacks ACID” and not “SQL cannot query NoSQL.” Both claims are false or obsolete. The gap is the lack of a cross-backend experimental framework in which the same SQL request is paired with a declared transaction/correctness contract, translated only when semantics can be preserved, rejected otherwise, and then evaluated simultaneously for result equivalence, ACID anomalies, CAP behavior and performance.

## 6. Implications for TASCAN design

1. The paper must distinguish snapshot isolation from serializability.
2. CAP must be measured during actual network partitions.
3. Cassandra comparisons must honor its partition-key/access-pattern data model rather than forcing relational joins and calling the resulting full scan fair.
4. Query correctness must be compared against an explicit reference result, not inferred from successful execution.
5. Transaction correctness must be validated through anomaly-inducing histories and fault injection.
6. Performance claims must include tail latency, throughput and aborts under concurrency.
