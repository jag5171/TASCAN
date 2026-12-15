#!/usr/bin/env bash
set -Eeuo pipefail
echo "PRESUBMISSION_RESUME_AFTER_PG_VERSION=1"
D="sudo docker"
C="sudo docker compose"
PROJECT_DIR="${PROJECT_DIR:-$HOME/tascan-auto/tascan_experiment_kit}"
REPEATS="${REPEATS:-10}"
OPS="${OPS:-2000}"
COOLDOWN="${COOLDOWN:-10}"
PG_ROUNDS="${PG_ROUNDS:-20}"
MONGO_ROUNDS="${MONGO_ROUNDS:-20}"
CASS_ROUNDS="${CASS_ROUNDS:-5}"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUTZIP="$HOME/tascan_presubmission_results_${STAMP}.zip"
cd "$PROJECT_DIR"
mkdir -p results/replicated_performance/{postgres,mongo,cassandra} results/durability_failover results/presubmission_archive

pg_count=$(find results/replicated_performance/postgres -maxdepth 1 -type f -name 'rep_*.csv' | wc -l)
if [ "$pg_count" -lt "$REPEATS" ]; then
  echo "ERROR: expected at least $REPEATS completed PostgreSQL replicate CSVs, found $pg_count" >&2
  exit 40
fi
echo "Preserving $pg_count completed PostgreSQL replicate CSVs."

# Clean only unfinished Mongo/Cassandra replicated runs from prior attempts.
sudo rm -rf results/replicated_performance/mongo/run_* results/replicated_performance/mongo/rep_*.csv \
            results/replicated_performance/cassandra/run_* results/replicated_performance/cassandra/rep_*.csv 2>/dev/null || true

wait_pg() {
  for i in $(seq 1 90); do $D exec tascan-postgres pg_isready -U tascan -d olist >/dev/null 2>&1 && return 0; sleep 2; done
  return 1
}
wait_mongo() {
  for i in $(seq 1 120); do
    primary=$($D exec tascan-mongo1 mongosh --quiet --eval 'db.hello().primary || ""' 2>/dev/null | tail -n1 || true)
    if echo "$primary" | grep -q 'mongo[123]:27017'; then
      echo "MongoDB PRIMARY=$primary"
      return 0
    fi
    sleep 2
  done
  return 1
}
wait_cassandra_n() {
  local want="$1"
  for i in $(seq 1 180); do
    n=$($D exec tascan-cassandra1 nodetool status 2>/dev/null | grep -c '^UN' || true)
    [ "$n" -ge "$want" ] && return 0
    sleep 3
  done
  return 1
}
find_default_net() {
  local net
  net=$($D network ls --format '{{.Name}}' | grep -E '^tascan_experiment_kit.*_default$' | head -n1 || true)
  if [ -z "$net" ]; then
    net="tascan_experiment_kit_default"
  fi
  echo "$net"
}
heal_network_membership() {
  local net="$1"; shift
  for c in "$@"; do
    $D start "$c" >/dev/null 2>&1 || true
    if ! $D network inspect "$net" --format '{{range .Containers}}{{println .Name}}{{end}}' 2>/dev/null | grep -qx "$c"; then
      echo "Reconnecting $c to $net"
      $D network connect "$net" "$c" 2>/dev/null || true
    fi
  done
}
run_perf() {
  local backend="$1" outdir="$2"
  echo "Warm-up: $backend"
  $C run --rm --no-deps -e RESULTS_DIR=/tmp/tascan_warmup runner python -m src.tascan.benchmarks.performance --backend "$backend" --clients 10 --operations 300 >/dev/null
  for rep in $(seq -w 1 "$REPEATS"); do
    if [ $((10#$rep % 2)) -eq 1 ]; then clients=(1 5 10 25); else clients=(25 10 5 1); fi
    rdir="/work/results/replicated_performance/$outdir/run_$rep"
    echo "Performance $backend replicate $rep/$REPEATS clients=${clients[*]}"
    $C run --rm --no-deps -e RESULTS_DIR="$rdir" runner python -m src.tascan.benchmarks.performance --backend "$backend" --clients "${clients[@]}" --operations "$OPS"
    sudo chown -R "$(id -u):$(id -g)" "results/replicated_performance/$outdir/run_$rep"
    cp "results/replicated_performance/$outdir/run_$rep/performance_${backend}.csv" "results/replicated_performance/$outdir/rep_$rep.csv"
    rm -rf "results/replicated_performance/$outdir/run_$rep"
    sleep "$COOLDOWN"
  done
}

NET=$(find_default_net)
echo "Using Docker network: $NET"

# ---------- Resume with MongoDB ----------
echo "=== Resume: MongoDB replicated performance ==="
$C stop postgres cassandra1 cassandra2 cassandra3 >/dev/null 2>&1 || true
$C up -d mongo1 mongo2 mongo3
heal_network_membership "$NET" tascan-mongo1 tascan-mongo2 tascan-mongo3
# Restart once after network healing to force fresh peer resolution.
$D restart tascan-mongo1 tascan-mongo2 tascan-mongo3 >/dev/null
sleep 8
if ! wait_mongo; then
  echo "ERROR: MongoDB did not elect a PRIMARY after network healing." >&2
  $D network inspect "$NET" --format '{{range .Containers}}{{println .Name}}{{end}}' || true
  $D exec tascan-mongo1 mongosh --quiet --eval 'try { printjson(rs.status().members.map(m=>({name:m.name,state:m.stateStr,health:m.health}))) } catch(e) { print(e) }' || true
  exit 41
fi
$D exec tascan-mongo1 mongosh --quiet --eval 'printjson(rs.status().members.map(m=>({name:m.name,state:m.stateStr,health:m.health})))' || true
run_perf mongo mongo

# ---------- Cassandra ----------
echo "=== Resume: Cassandra replicated performance ==="
$C stop postgres mongo1 mongo2 mongo3 >/dev/null 2>&1 || true
$C up -d cassandra1
heal_network_membership "$NET" tascan-cassandra1
for i in $(seq 1 120); do $D exec tascan-cassandra1 cqlsh -e 'DESCRIBE CLUSTER' >/dev/null 2>&1 && break; sleep 3; done
$C up -d cassandra2
heal_network_membership "$NET" tascan-cassandra2
wait_cassandra_n 2
$C up -d cassandra3
heal_network_membership "$NET" tascan-cassandra3
wait_cassandra_n 3
run_perf cassandra cassandra

# Aggregate all three backends, including preserved PostgreSQL reps.
$C run --rm --no-deps runner python scripts/summarize_replicated_performance.py --root results/replicated_performance
sudo chown -R "$(id -u):$(id -g)" results/replicated_performance

# ---------- Durability / failover ----------
echo "=== Durability: PostgreSQL committed data across abrupt restart ==="
$C stop mongo1 mongo2 mongo3 cassandra1 cassandra2 cassandra3 >/dev/null 2>&1 || true
$C up -d postgres
wait_pg
$C up -d runner
$D exec tascan-runner python -m src.tascan.benchmarks.durability_probe pg-init >/dev/null
PGCSV=results/durability_failover/postgres_crash_durability.csv
echo 'round,marker,recovery_ms,durable_after_restart' > "$PGCSV"
for i in $(seq 1 "$PG_ROUNDS"); do
  marker="pg_${STAMP}_${i}"
  $D exec tascan-runner python -m src.tascan.benchmarks.durability_probe pg-write --id "$marker" >/dev/null
  t0=$(date +%s%3N); $D kill tascan-postgres >/dev/null; $D start tascan-postgres >/dev/null; wait_pg; t1=$(date +%s%3N)
  ok=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe pg-read --id "$marker" | tail -n1)
  echo "$i,$marker,$((t1-t0)),$ok" >> "$PGCSV"; sleep 2
done

echo "=== Durability/failover: MongoDB majority+j acknowledged writes ==="
$C stop postgres cassandra1 cassandra2 cassandra3 >/dev/null 2>&1 || true
$C up -d mongo1 mongo2 mongo3
heal_network_membership "$NET" tascan-mongo1 tascan-mongo2 tascan-mongo3
$D restart tascan-mongo1 tascan-mongo2 tascan-mongo3 >/dev/null; sleep 8
wait_mongo
$C up -d runner
MCSV=results/durability_failover/mongodb_primary_failover.csv
echo 'round,marker,primary_before,primary_after,failover_ms,durable_after_failover,rejoined_copy_present' > "$MCSV"
for i in $(seq 1 "$MONGO_ROUNDS"); do
  marker="mongo_${STAMP}_${i}"
  before=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe mongo-primary | tail -n1)
  $D exec tascan-runner python -m src.tascan.benchmarks.durability_probe mongo-write --id "$marker" >/dev/null
  case "$before" in mongo1:*) killed=tascan-mongo1; direct=mongo1 ;; mongo2:*) killed=tascan-mongo2; direct=mongo2 ;; mongo3:*) killed=tascan-mongo3; direct=mongo3 ;; *) echo "Could not resolve primary: $before" >&2; exit 31 ;; esac
  t0=$(date +%s%3N); $D kill "$killed" >/dev/null
  after=""
  for j in $(seq 1 60); do after=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe mongo-primary 2>/dev/null | tail -n1 || true); [ -n "$after" ] && [ "$after" != "$before" ] && break; sleep 1; done
  t1=$(date +%s%3N)
  ok=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe mongo-read --id "$marker" 2>/dev/null | tail -n1 || echo 0)
  $D start "$killed" >/dev/null
  if ! $D network inspect "$NET" --format '{{range .Containers}}{{println .Name}}{{end}}' | grep -qx "$killed"; then $D network connect "$NET" "$killed" || true; fi
  for j in $(seq 1 90); do $D exec "$killed" mongosh --quiet --eval 'db.adminCommand({ping:1}).ok' 2>/dev/null | grep -q 1 && break; sleep 1; done
  sleep 5
  rejoined=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe mongo-direct-read --host "$direct" --id "$marker" 2>/dev/null | tail -n1 || echo 0)
  echo "$i,$marker,$before,$after,$((t1-t0)),$ok,$rejoined" >> "$MCSV"; sleep 3
done

echo "=== Durability: Cassandra QUORUM under one-node loss ==="
$C stop postgres mongo1 mongo2 mongo3 >/dev/null 2>&1 || true
$C up -d cassandra1
heal_network_membership "$NET" tascan-cassandra1
for i in $(seq 1 120); do $D exec tascan-cassandra1 cqlsh -e 'DESCRIBE CLUSTER' >/dev/null 2>&1 && break; sleep 3; done
$C up -d cassandra2
heal_network_membership "$NET" tascan-cassandra2
wait_cassandra_n 2
$C up -d cassandra3
heal_network_membership "$NET" tascan-cassandra3
wait_cassandra_n 3
$C up -d runner
$D exec tascan-runner python -m src.tascan.benchmarks.durability_probe cass-init >/dev/null
CCSV=results/durability_failover/cassandra_quorum_node_loss.csv
echo 'round,marker,read_with_one_node_down,cluster_recovery_ms,read_after_rejoin' > "$CCSV"
for i in $(seq 1 "$CASS_ROUNDS"); do
  marker="cass_${STAMP}_${i}"
  $D exec tascan-runner python -m src.tascan.benchmarks.durability_probe cass-write --id "$marker" >/dev/null
  $D kill tascan-cassandra3 >/dev/null; sleep 3
  downread=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe cass-read --id "$marker" 2>/dev/null | tail -n1 || echo 0)
  t0=$(date +%s%3N); $D start tascan-cassandra3 >/dev/null
  if ! $D network inspect "$NET" --format '{{range .Containers}}{{println .Name}}{{end}}' | grep -qx tascan-cassandra3; then $D network connect "$NET" tascan-cassandra3 || true; fi
  wait_cassandra_n 3; t1=$(date +%s%3N)
  afterread=$($D exec tascan-runner python -m src.tascan.benchmarks.durability_probe cass-read --id "$marker" 2>/dev/null | tail -n1 || echo 0)
  echo "$i,$marker,$downread,$((t1-t0)),$afterread" >> "$CCSV"; sleep 2
done

{
  echo "timestamp=$STAMP"; echo "repeats=$REPEATS"; echo "operations_per_client_level=$OPS"; echo "clients=1,5,10,25"; echo "resume_after_pg=true"; echo "postgres_replicates_preserved=$pg_count"; echo "postgres_durability_rounds=$PG_ROUNDS"; echo "mongo_failover_rounds=$MONGO_ROUNDS"; echo "cassandra_node_loss_rounds=$CASS_ROUNDS";
} > results/durability_failover/presubmission_metadata.txt
$D compose ps > results/durability_failover/docker_compose_ps_final.txt 2>&1 || true
uname -a > results/durability_failover/uname.txt
free -h > results/durability_failover/memory.txt
zip -qr "$OUTZIP" results/replicated_performance results/durability_failover results/presubmission_archive src/tascan/benchmarks/durability_probe.py scripts/summarize_replicated_performance.py src/tascan/sqlcassandra.py
echo "PRESUBMISSION_VALIDATION_SUCCESS"
echo "RESULT_ZIP=$OUTZIP"
