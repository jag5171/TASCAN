# TASCAN

**Transaction-Aware SQL Contract Enforcement over Heterogeneous NoSQL Databases**

TASCAN is a reproducible research prototype for executing a supported SQL subset over heterogeneous database backends while explicitly checking semantic equivalence, transaction correctness, isolation anomalies, durability, performance, and CAP behavior under injected failures.

## Core idea

A SQL statement or transaction is paired with a correctness contract. TASCAN evaluates backend capabilities and chooses one of three outcomes:

- **native** - execute when the backend already satisfies the requested contract;
- **guarded** - add a generated invariant/conflict guard when stronger conflict behavior is required;
- **reject** - refuse execution when the backend cannot safely preserve the requested semantics.

TASCAN is designed to avoid silently weakening correctness guarantees during SQL-to-NoSQL translation.

![TASCAN architecture](figures/S1_architecture.png)

## Backends

- PostgreSQL 16 - relational correctness reference
- MongoDB 8.0 - three-member replica set
- Cassandra 5.0 - three-node wide-column cluster with tunable consistency

## Dataset

The experiments use the **Brazilian E-Commerce Public Dataset by Olist** from Kaggle. The dataset is not redistributed in this repository. Use `scripts/download_olist.py` or place the required CSV files under `data/raw/`.

## Repository layout

```text
config/                  Query/configuration files
cloud/                   Google Cloud launch/corrective/resume helpers
data/                    Dataset instructions (raw data excluded)
docs/                    Original experiment-kit documentation
figures/                 Publication/reviewer figures
paper/                   Literature matrix, roadmap, references
results/core/            Corrected core experiment outputs
results/presubmission/   Replicated performance + durability outputs
scripts/                 Dataset, fault-injection and experiment scripts
src/tascan/              TASCAN implementation
 tests/                   Unit tests
```

## Authoritative experiment state

This repository incorporates the validated corrections used for the final analysis:

1. Cassandra prepared statements use the correct `?` bind marker.
2. CAP fault injection uses the corrected persistent-runner workflow.
3. Replicated performance contains 10 run-level repetitions per backend/concurrency setting.
4. Durability/failover evidence includes PostgreSQL crash recovery, MongoDB majority+journaled primary failover, and Cassandra QUORUM node loss/rejoin validation.

Earlier invalid/superseded measurements are intentionally not used as authoritative results here.

## Quick start

Requirements: Docker Engine, Docker Compose v2, Python 3, and sufficient RAM for the three-node database profiles.

```bash
cp .env.example .env
make build
make up-core
make up-cassandra
make download
make load-pg
make load-mongo
make load-cassandra
make test
make equivalence
make acid
make cap
```

For Google Cloud orchestration, see `cloud/run_tascan_gcp_v4.sh` and the scripts in `cloud/`.

## Final evidence included

The repository includes corrected core outputs and final pre-submission validation results. Key validated outcomes include:

- 14/14 supported SQL/backend result-equivalence checks passed after correction;
- guarded execution eliminated the tested write-skew invariant violation (30/30 native violations vs 0/30 guarded violations);
- verified partition tests distinguish MongoDB majority and Cassandra QUORUM unavailability from Cassandra ONE availability;
- replicated performance uses 10 independent runs for each tested backend/concurrency setting;
- committed markers survived the tested PostgreSQL crash, MongoDB primary failover, and Cassandra one-node-loss scenarios.

See `results/` for the raw CSV evidence.

## Reproducibility notes

- Database nodes are logical Docker nodes running on a single cloud VM in the reported experiment.
- Do not describe this setup as a multi-region or physically independent-node deployment.
- The supported SQL subset is intentionally constrained, especially for Cassandra partition-key access patterns.
- The Olist source dataset must be downloaded separately.

## Research documentation

- `paper/LITERATURE_REVIEW.md`
- `paper/ROADMAP.md`
- `paper/literature_matrix.csv`
- `paper/references.bib`
- `docs/PROVENANCE.md`
- `docs/REPRODUCIBILITY.md`

## License

No software license is asserted by this repository package. Add the license required by the authors/institution before making the repository public.
