#!/usr/bin/env bash
set -euo pipefail
PRIMARY=$(docker exec tascan-mongo1 mongosh --quiet --eval 'db.hello().primary' 2>/dev/null | tail -n 1 | tr -d '\r')
case "$PRIMARY" in
  mongo1:*) C=tascan-mongo1 ;;
  mongo2:*) C=tascan-mongo2 ;;
  mongo3:*) C=tascan-mongo3 ;;
  *) echo "Could not determine primary: $PRIMARY" >&2; exit 1 ;;
esac
echo "Restarting current primary container: $C"
docker restart "$C"
