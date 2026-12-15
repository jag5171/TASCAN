#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-}"
if [ "$MODE" != "start" ] && [ "$MODE" != "stop" ]; then
  echo "usage: $0 start|stop" >&2
  exit 2
fi
NETWORK=$(docker inspect tascan-mongo1 --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{end}}')
if [ -z "$NETWORK" ]; then
  echo "cannot determine Docker network" >&2
  exit 1
fi
if [ "$MODE" = "start" ]; then
  echo "isolating mongo2 and mongo3 from replica-set network: $NETWORK"
  docker network disconnect "$NETWORK" tascan-mongo2 2>/dev/null || true
  docker network disconnect "$NETWORK" tascan-mongo3 2>/dev/null || true
else
  echo "reconnecting mongo2 and mongo3 to replica-set network: $NETWORK"
  docker network connect "$NETWORK" tascan-mongo2 2>/dev/null || true
  docker network connect "$NETWORK" tascan-mongo3 2>/dev/null || true
fi
