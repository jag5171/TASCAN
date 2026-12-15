#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-}"
if [ "$MODE" != "start" ] && [ "$MODE" != "stop" ]; then
  echo "usage: $0 start|stop" >&2
  exit 2
fi
NETWORK=$(docker inspect tascan-cassandra1 --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{end}}')
if [ -z "$NETWORK" ]; then
  echo "cannot determine Docker network" >&2
  exit 1
fi
if [ "$MODE" = "start" ]; then
  echo "isolating cassandra2 and cassandra3 from cluster network: $NETWORK"
  docker network disconnect "$NETWORK" tascan-cassandra2 2>/dev/null || true
  docker network disconnect "$NETWORK" tascan-cassandra3 2>/dev/null || true
else
  echo "reconnecting cassandra2 and cassandra3 to cluster network: $NETWORK"
  docker network connect "$NETWORK" tascan-cassandra2 2>/dev/null || true
  docker network connect "$NETWORK" tascan-cassandra3 2>/dev/null || true
fi
