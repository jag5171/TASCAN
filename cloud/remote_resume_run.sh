#!/usr/bin/env bash
set -Eeuo pipefail
PROJECT_DIR="${PROJECT_DIR:-$HOME/tascan-auto/tascan_experiment_kit}"
PATCH_DIR="${PATCH_DIR:-$HOME/tascan_presubmission_resume_patch}"
cd "$PROJECT_DIR"
mkdir -p src/tascan/benchmarks scripts
cp "$PATCH_DIR/src/tascan/sqlcassandra.py" src/tascan/sqlcassandra.py
cp "$PATCH_DIR/src/tascan/benchmarks/durability_probe.py" src/tascan/benchmarks/durability_probe.py
cp "$PATCH_DIR/scripts/summarize_replicated_performance.py" scripts/summarize_replicated_performance.py
cp "$PATCH_DIR/scripts/run_presubmission_resume_after_pg.sh" scripts/run_presubmission_resume_after_pg.sh
chmod +x scripts/run_presubmission_resume_after_pg.sh
REPEATS="${REPEATS:-10}" OPS="${OPS:-2000}" PG_ROUNDS="${PG_ROUNDS:-20}" MONGO_ROUNDS="${MONGO_ROUNDS:-20}" CASS_ROUNDS="${CASS_ROUNDS:-5}" scripts/run_presubmission_resume_after_pg.sh
