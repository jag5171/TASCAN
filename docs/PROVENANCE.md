# Experiment provenance

This GitHub-ready repository is assembled from the final validated TASCAN experiment workflow.

## Main experiment

The final main Google Cloud run used the v4 experiment bundle and produced the original main result package. That run established the base environment, SQL equivalence, ACID/write-skew experiments, CAP tests, and initial performance measurements.

## Corrective rerun

Two validity issues were corrected before final analysis:

1. Cassandra prepared statements originally used an incompatible `%s` marker; the authoritative compiler uses `?`.
2. The original MongoDB CAP orchestration could reconcile Compose dependencies during a partition. The authoritative CAP runner uses a persistent runner and verifies the intended network partition.

The corrected files supersede only the affected SQL-equivalence, Cassandra-performance and CAP paths.

## Pre-submission validation

The final pre-submission extension added:

- 10 independently stored performance repetitions per backend/concurrency setting;
- PostgreSQL committed-data crash/restart durability;
- MongoDB majority+journaled primary failover and replica-rejoin durability;
- Cassandra QUORUM durability under one-node loss and rejoin.

The authoritative public evidence is under `results/core/` and `results/presubmission/`.
