#!/usr/bin/env bash
set -euo pipefail
SECONDS_PER_PHASE="${SECONDS_PER_PHASE:-10}"
rm -f results/cap_results.csv
RUN="docker compose run --rm runner python -m src.tascan.benchmarks.cap_harness"

$RUN --backend mongo --profile majority --phase healthy --seconds "$SECONDS_PER_PHASE"
$RUN --backend cassandra --profile one --phase healthy --seconds "$SECONDS_PER_PHASE"
$RUN --backend cassandra --profile quorum --phase healthy --seconds "$SECONDS_PER_PHASE"

scripts/partition_mongo.sh start
sleep 5
$RUN --backend mongo --profile majority --phase partition --seconds "$SECONDS_PER_PHASE" || true
scripts/partition_mongo.sh stop
sleep 8

scripts/partition_cassandra.sh start
sleep 5
$RUN --backend cassandra --profile one --phase partition --seconds "$SECONDS_PER_PHASE" || true
$RUN --backend cassandra --profile quorum --phase partition --seconds "$SECONDS_PER_PHASE" || true
scripts/partition_cassandra.sh stop
sleep 12

echo "CAP experiment complete: results/cap_results.csv"
