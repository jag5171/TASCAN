#!/usr/bin/env bash
set -Eeuo pipefail
USER_HOME="$HOME"
PROJECT_DIR="${PROJECT_DIR:-$USER_HOME/tascan-auto/tascan_experiment_kit}"
PATCH_DIR="${PATCH_DIR:-$USER_HOME/tascan_presubmission_patch}"
# Backward-compatible recovery if an older uploader nested the patch one level deeper.
if [ ! -f "$PATCH_DIR/src/tascan/sqlcassandra.py" ] && [ -f "$PATCH_DIR/patch/src/tascan/sqlcassandra.py" ]; then
  PATCH_DIR="$PATCH_DIR/patch"
fi
if [ ! -d "$PROJECT_DIR" ]; then echo "ERROR: TASCAN project not found at $PROJECT_DIR" >&2; exit 2; fi
if [ ! -d "$PATCH_DIR" ]; then echo "ERROR: patch not found at $PATCH_DIR" >&2; exit 2; fi
cd "$PROJECT_DIR"
mkdir -p src/tascan/benchmarks scripts
cp "$PATCH_DIR/src/tascan/sqlcassandra.py" src/tascan/sqlcassandra.py
cp "$PATCH_DIR/src/tascan/benchmarks/durability_probe.py" src/tascan/benchmarks/durability_probe.py
cp "$PATCH_DIR/scripts/summarize_replicated_performance.py" scripts/summarize_replicated_performance.py
cp "$PATCH_DIR/scripts/run_presubmission_validation.sh" scripts/run_presubmission_validation.sh
chmod +x scripts/run_presubmission_validation.sh
REPEATS="${REPEATS:-10}" OPS="${OPS:-2000}" PG_ROUNDS="${PG_ROUNDS:-20}" MONGO_ROUNDS="${MONGO_ROUNDS:-20}" CASS_ROUNDS="${CASS_ROUNDS:-5}" scripts/run_presubmission_validation.sh
