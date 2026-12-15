#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_DIR="${PROJECT_DIR:-$HOME/tascan-auto/tascan_experiment_kit}"
PG_ROUNDS="${PG_ROUNDS:-20}"
MONGO_ROUNDS="${MONGO_ROUNDS:-20}"
CASS_ROUNDS="${CASS_ROUNDS:-5}"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUTZIP="$HOME/tascan_presubmission_results_${STAMP}.zip"
NET="${NET:-tascan_experiment_kit_default}"
D="sudo docker"
C="sudo docker compose"

cd "$PROJECT_DIR"
mkdir -p results/durability_failover

# Preserve and verify completed replicated performance runs.
for b in postgres mongo cassandra; do
  n=$(find "results/replicated_performance/$b" -maxdepth 1 -type f -name 'rep_*.csv' 2>/dev/null | wc -l | tr -d ' ')
  echo "$b replicated CSVs: $n"
  if [ "$n" -lt 10 ]; then
    echo "ERROR: expected 10 completed replicate CSVs for $b; found $n" >&2
    exit 10
  fi
done

# Locate durability probe; copy from any previous patch if needed.
if [ ! -f src/tascan/benchmarks/durability_probe.py ]; then
  PROBE=$(find "$HOME" -type f -path '*/src/tascan/benchmarks/durability_probe.py' 2>/dev/null | head -n 1 || true)
  if [ -z "$PROBE" ]; then
    echo "ERROR: durability_probe.py not found on VM" >&2
    exit 11
  fi
  mkdir -p src/tascan/benchmarks
  cp "$PROBE" src/tascan/benchmarks/durability_probe.py
fi

wait_pg() {
  for i in $(seq 1 90); do
    $D exec tascan-postgres pg_isready -U tascan -d olist >/dev/null 2>&1 && return 0
    sleep 2
  done
  return 1
}

heal_mongo_network() {
  $C up -d mongo1 mongo2 mongo3 >/dev/null
  for pair in 'tascan-mongo1 mongo1' 'tascan-mongo2 mongo2' 'tascan-mongo3 mongo3'; do
    set -- $pair
    cont="$1"; alias="$2"
    $D network disconnect -f "$NET" "$cont" >/dev/null 2>&1 || true
    $D network connect --alias "$alias" --alias "$cont" "$NET" "$cont"
  done
  $D restart tascan-mongo1 tascan-mongo2 tascan-mongo3 >/dev/null
  sleep 10
}

wait_mongo_primary() {
  for i in $(seq 1 60); do
    p=$($D exec tascan-mongo1 mongosh --quiet --eval 'try { print(db.hello().primary || "") } catch(e) { print("") }' 2>/dev/null | tail -n1 | tr -d '\r' || true)
    if [[ "$p" =~ ^mongo[123]:27017$ ]]; then
      echo "$p"
      return 0
    fi
    sleep 2
  done
  return 1
}

wait_cassandra_n() {
  want="$1"
  for i in $(seq 1 180); do
    n=$($D exec tascan-cassandra1 nodetool status 2>/dev/null | grep -c '^UN' || true)
    [ "$n" -ge "$want" ] && return 0
    sleep 3
  done
  return 1
}

# ---------- PostgreSQL crash durability ----------
echo '=== PostgreSQL crash durability ==='
$C stop mongo1 mongo2 mongo3 cassandra1 cassandra2 cassandra3 >/dev/null 2>&1 || true
$C up -d postgres runner >/dev/null
wait_pg
$D exec tascan-runner python -m src.tascan.benchmarks.durability_probe pg-init >/dev/null
PGCSV=results/durability_failover/postgres_crash_durability.csv
echo 'round,marker,recovery_ms,durable_after_restart' > "$PGCSV"
for i in $(seq 1 "$PG_ROUNDS"); do
  marker="pg_${STAMP}_${i}"
  $D exec tascan-runner python -m src.tascan.benchmarks.durability_probe pg-write --id "$marker" >/dev/null
  t0=$(date +%s%3N)
  $D kill tascan-postgres >/dev/null
  $D start tascan-postgres >/dev/null
  wait_pg
  t1=$(date +%s%3N)
  ok=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe pg-read --id "$marker" | tail -n1)
  echo "$i,$marker,$((t1-t0)),$ok" >> "$PGCSV"
  echo "PG round $i/$PG_ROUNDS durable=$ok recovery_ms=$((t1-t0))"
  sleep 1
done

# ---------- MongoDB majority+j durability/failover ----------
echo '=== MongoDB primary failover durability ==='
$C stop postgres cassandra1 cassandra2 cassandra3 >/dev/null 2>&1 || true
heal_mongo_network
primary=$(wait_mongo_primary || true)
if [ -z "$primary" ]; then
  echo 'ERROR: MongoDB did not elect a PRIMARY after network healing.' >&2
  $D exec tascan-mongo1 mongosh --quiet --eval 'try { printjson(rs.status().members.map(m=>({name:m.name,state:m.stateStr,health:m.health}))) } catch(e) { print(e) }' || true
  exit 20
fi
echo "Initial MongoDB PRIMARY=$primary"
$C up -d runner >/dev/null
MCSV=results/durability_failover/mongodb_primary_failover.csv
echo 'round,marker,primary_before,primary_after,failover_ms,durable_after_failover,rejoined_copy_present' > "$MCSV"
for i in $(seq 1 "$MONGO_ROUNDS"); do
  before=$(wait_mongo_primary || true)
  case "$before" in
    mongo1:27017) killed=tascan-mongo1; direct=mongo1 ;;
    mongo2:27017) killed=tascan-mongo2; direct=mongo2 ;;
    mongo3:27017) killed=tascan-mongo3; direct=mongo3 ;;
    *) echo "ERROR: Could not resolve primary before round $i: '$before'" >&2; exit 21 ;;
  esac
  marker="mongo_${STAMP}_${i}"
  $D exec tascan-runner python -m src.tascan.benchmarks.durability_probe mongo-write --id "$marker" >/dev/null
  t0=$(date +%s%3N)
  $D kill "$killed" >/dev/null
  after=''
  for j in $(seq 1 60); do
    # Query any surviving node directly so the check does not depend on the runner's seed-list state.
    for c in tascan-mongo1 tascan-mongo2 tascan-mongo3; do
      [ "$c" = "$killed" ] && continue
      cand=$($D exec "$c" mongosh --quiet --eval 'try { print(db.hello().primary || "") } catch(e) { print("") }' 2>/dev/null | tail -n1 | tr -d '\r' || true)
      if [[ "$cand" =~ ^mongo[123]:27017$ ]] && [ "$cand" != "$before" ]; then after="$cand"; break 2; fi
    done
    sleep 1
  done
  t1=$(date +%s%3N)
  if [ -z "$after" ]; then
    echo "ERROR: no replacement PRIMARY elected in round $i" >&2
    exit 22
  fi
  ok=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe mongo-read --id "$marker" 2>/dev/null | tail -n1 || echo 0)
  $D start "$killed" >/dev/null
  for j in $(seq 1 90); do
    $D exec "$killed" mongosh --quiet --eval 'db.adminCommand({ping:1}).ok' 2>/dev/null | grep -q 1 && break
    sleep 1
  done
  # Reapply alias if a prior fault path disturbed it.
  $D network connect --alias "$direct" --alias "$killed" "$NET" "$killed" >/dev/null 2>&1 || true
  sleep 5
  rejoined=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe mongo-direct-read --host "$direct" --id "$marker" 2>/dev/null | tail -n1 || echo 0)
  echo "$i,$marker,$before,$after,$((t1-t0)),$ok,$rejoined" >> "$MCSV"
  echo "Mongo round $i/$MONGO_ROUNDS before=$before after=$after durable=$ok rejoined=$rejoined failover_ms=$((t1-t0))"
  sleep 2
done

# ---------- Cassandra QUORUM durability under one-node loss ----------
echo '=== Cassandra QUORUM node-loss durability ==='
$C stop postgres mongo1 mongo2 mongo3 >/dev/null 2>&1 || true
$C up -d cassandra1 >/dev/null
for i in $(seq 1 120); do $D exec tascan-cassandra1 cqlsh -e 'DESCRIBE CLUSTER' >/dev/null 2>&1 && break; sleep 3; done
$C up -d cassandra2 >/dev/null
wait_cassandra_n 2
$C up -d cassandra3 >/dev/null
wait_cassandra_n 3
$C up -d runner >/dev/null
$D exec tascan-runner python -m src.tascan.benchmarks.durability_probe cass-init >/dev/null
CCSV=results/durability_failover/cassandra_quorum_node_loss.csv
echo 'round,marker,read_with_one_node_down,cluster_recovery_ms,read_after_rejoin' > "$CCSV"
for i in $(seq 1 "$CASS_ROUNDS"); do
  marker="cass_${STAMP}_${i}"
  $D exec tascan-runner python -m src.tascan.benchmarks.durability_probe cass-write --id "$marker" >/dev/null
  $D kill tascan-cassandra3 >/dev/null
  sleep 3
  downread=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe cass-read --id "$marker" 2>/dev/null | tail -n1 || echo 0)
  t0=$(date +%s%3N)
  $D start tascan-cassandra3 >/dev/null
  wait_cassandra_n 3
  t1=$(date +%s%3N)
  afterread=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe cass-read --id "$marker" 2>/dev/null | tail -n1 || echo 0)
  echo "$i,$marker,$downread,$((t1-t0)),$afterread" >> "$CCSV"
  echo "Cassandra round $i/$CASS_ROUNDS downread=$downread afterread=$afterread recovery_ms=$((t1-t0))"
  sleep 1
done

# Metadata and final package.
{
  echo "timestamp=$STAMP"
  echo "replicated_performance=preserved_existing_10_per_backend"
  echo "postgres_durability_rounds=$PG_ROUNDS"
  echo "mongo_failover_rounds=$MONGO_ROUNDS"
  echo "cassandra_node_loss_rounds=$CASS_ROUNDS"
} > results/durability_failover/presubmission_metadata.txt

sudo chown -R "$(id -u):$(id -g)" results/replicated_performance results/durability_failover 2>/dev/null || true
zip -qr "$OUTZIP" results/replicated_performance results/durability_failover results/presubmission_archive 2>/dev/null || \
zip -qr "$OUTZIP" results/replicated_performance results/durability_failover

echo 'PRESUBMISSION_FINALIZE_SUCCESS'
echo "RESULT_ZIP=$OUTZIP"
