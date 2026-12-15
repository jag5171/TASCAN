#!/usr/bin/env bash
set -Eeuo pipefail
PROJECT_DIR="${PROJECT_DIR:-$HOME/tascan-auto/tascan_experiment_kit}"
PATCH_DIR="${PATCH_DIR:-$HOME/tascan_corrective_patch}"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUTZIP="$HOME/tascan_corrected_results_${STAMP}.zip"

if [ ! -d "$PROJECT_DIR" ]; then
  echo "ERROR: Existing TASCAN project not found at $PROJECT_DIR" >&2
  exit 2
fi
if [ ! -d "$PATCH_DIR" ]; then
  echo "ERROR: Patch directory not found at $PATCH_DIR" >&2
  exit 2
fi
cd "$PROJECT_DIR"

mkdir -p results/environment results/correction_archive
# Preserve affected original outputs before overwriting.
for f in results/query_equivalence.csv results/performance_cassandra.csv results/cap_results.csv; do
  [ -f "$f" ] && cp "$f" "results/correction_archive/$(basename "$f" .csv)_pre_correction.csv"
done

cp "$PATCH_DIR/src/tascan/sqlcassandra.py" src/tascan/sqlcassandra.py
cp "$PATCH_DIR/scripts/run_cap_experiment_corrected.sh" scripts/run_cap_experiment_corrected.sh
chmod +x scripts/run_cap_experiment_corrected.sh

# Bring the persisted experiment environment back without deleting volumes.
docker compose up -d postgres mongo1 mongo2 mongo3
for i in $(seq 1 60); do
  if docker exec tascan-postgres pg_isready -U tascan -d olist >/dev/null 2>&1; then break; fi
  sleep 2
done
for c in tascan-mongo1 tascan-mongo2 tascan-mongo3; do
  for i in $(seq 1 60); do
    if docker exec "$c" mongosh --quiet --eval 'db.adminCommand({ping:1}).ok' 2>/dev/null | grep -q 1; then break; fi
    sleep 2
  done
done
for i in $(seq 1 60); do
  if docker exec tascan-mongo1 mongosh --quiet --eval 'db.hello().primary' 2>/dev/null | grep -q mongo; then break; fi
  sleep 2
done

# Cassandra: sequential restart of persisted cluster.
docker compose up -d cassandra1
for i in $(seq 1 120); do
  if docker exec tascan-cassandra1 cqlsh -e 'DESCRIBE CLUSTER' >/dev/null 2>&1; then break; fi
  sleep 3
done
docker compose up -d cassandra2
for i in $(seq 1 120); do
  n=$(docker exec tascan-cassandra1 nodetool status 2>/dev/null | grep -c '^UN' || true)
  [ "$n" -ge 2 ] && break
  sleep 3
done
docker compose up -d cassandra3
for i in $(seq 1 120); do
  n=$(docker exec tascan-cassandra1 nodetool status 2>/dev/null | grep -c '^UN' || true)
  [ "$n" -ge 3 ] && break
  sleep 3
done
n=$(docker exec tascan-cassandra1 nodetool status 2>/dev/null | grep -c '^UN' || true)
if [ "$n" -lt 3 ]; then
  echo "ERROR: Cassandra did not recover to 3/3 UN nodes (got $n)." >&2
  docker exec tascan-cassandra1 nodetool status || true
  exit 3
fi

# Start runner once and keep it persistent for CAP partition tests.
docker compose up -d runner

# 1) Unit test confirms compiler still behaves.
docker exec tascan-runner pytest -q | tee results/corrective_test_output.log

# 2) Re-run equivalence after CQL bind-marker fix.
docker exec tascan-runner python -m src.tascan.benchmarks.query_equivalence

# 3) Re-run only Cassandra performance. Existing PG/Mongo performance stays intact.
docker exec tascan-runner python -m src.tascan.benchmarks.performance \
  --backend cassandra --clients 1 5 10 25 --operations 500

# 4) Re-run CAP with persistent runner so dependency reconciliation cannot heal partitions.
SECONDS_PER_PHASE="${SECONDS_PER_PHASE:-10}" scripts/run_cap_experiment_corrected.sh

# Correction metadata and validation summary.
{
  echo "timestamp=$STAMP"
  echo "cassandra_bind_marker=question_mark"
  echo "cap_runner=persistent_docker_exec"
  echo "cassandra_un_nodes=$n"
} > results/environment/corrective_rerun.txt

docker compose ps > results/environment/docker_compose_ps_corrective.txt || true
docker exec tascan-cassandra1 nodetool status > results/environment/cassandra_status_corrective.txt 2>&1 || true
docker exec tascan-mongo1 mongosh --quiet --eval 'rs.status().members.map(m => ({name:m.name,state:m.stateStr}))' > results/environment/mongo_status_corrective.txt 2>&1 || true

zip -qr "$OUTZIP" results config paper README.md docker-compose.yml docker-compose.override.yml Makefile MANIFEST.md src/tascan/sqlcassandra.py scripts/run_cap_experiment_corrected.sh

echo "CORRECTIVE_RERUN_SUCCESS"
echo "RESULT_ZIP=$OUTZIP"
