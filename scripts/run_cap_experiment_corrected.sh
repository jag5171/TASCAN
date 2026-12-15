#!/usr/bin/env bash
set -Eeuo pipefail
SECONDS_PER_PHASE="${SECONDS_PER_PHASE:-10}"
RESULTS_DIR="${RESULTS_DIR:-results}"
mkdir -p "$RESULTS_DIR"
rm -f "$RESULTS_DIR/cap_results.csv"

# Start one persistent runner BEFORE fault injection. Using `docker compose run`
# during a partition can reconcile dependencies and accidentally reconnect nodes.
docker compose up -d runner

RUN="docker exec tascan-runner python -m src.tascan.benchmarks.cap_harness"

cleanup() {
  scripts/partition_mongo.sh stop >/dev/null 2>&1 || true
  scripts/partition_cassandra.sh stop >/dev/null 2>&1 || true
}
trap cleanup EXIT

$RUN --backend mongo --profile majority --phase healthy --seconds "$SECONDS_PER_PHASE"
$RUN --backend cassandra --profile one --phase healthy --seconds "$SECONDS_PER_PHASE"
$RUN --backend cassandra --profile quorum --phase healthy --seconds "$SECONDS_PER_PHASE"

scripts/partition_mongo.sh start
sleep 5
NETWORK=$(docker inspect tascan-mongo1 --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{end}}')
for c in tascan-mongo2 tascan-mongo3; do
  if docker inspect "$c" --format '{{json .NetworkSettings.Networks}}' | grep -q "\"$NETWORK\""; then
    echo "ERROR: $c is still attached to $NETWORK after partition injection" >&2
    exit 20
  fi
done
$RUN --backend mongo --profile majority --phase partition --seconds "$SECONDS_PER_PHASE" || true
scripts/partition_mongo.sh stop
sleep 12

# Wait for replica-set recovery before Cassandra partitioning.
for i in $(seq 1 40); do
  if docker exec tascan-mongo1 mongosh --quiet --eval 'db.hello().primary' 2>/dev/null | grep -q mongo; then
    break
  fi
  sleep 2
done

scripts/partition_cassandra.sh start
sleep 5
CNET=$(docker inspect tascan-cassandra1 --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{end}}')
for c in tascan-cassandra2 tascan-cassandra3; do
  if docker inspect "$c" --format '{{json .NetworkSettings.Networks}}' | grep -q "\"$CNET\""; then
    echo "ERROR: $c is still attached to $CNET after partition injection" >&2
    exit 21
  fi
done
$RUN --backend cassandra --profile one --phase partition --seconds "$SECONDS_PER_PHASE" || true
$RUN --backend cassandra --profile quorum --phase partition --seconds "$SECONDS_PER_PHASE" || true
scripts/partition_cassandra.sh stop
sleep 15

trap - EXIT
cleanup

echo "Corrected CAP experiment complete: $RESULTS_DIR/cap_results.csv"
