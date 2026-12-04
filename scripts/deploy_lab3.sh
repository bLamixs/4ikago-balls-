#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
export LAB3_IMAGE="${1:?usage: deploy_lab3.sh IMAGE RELEASE}"
export LAB3_RELEASE="${2:?usage: deploy_lab3.sh IMAGE RELEASE}"
export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-notes-lab3}"
export LAB2_PORT="${LAB2_PORT:-18083}"
url="http://127.0.0.1:$LAB2_PORT"

docker compose -f compose.yaml -f compose.lab3.yaml \
  up -d --no-build --pull never --wait --wait-timeout 60

for attempt in $(seq 1 20); do
  if curl -fsS --max-time 3 "$url/api/whoami" |
    python3 -c 'import json,sys; raise SystemExit(json.load(sys.stdin)["backend_id"] != sys.argv[1])' "$LAB3_RELEASE" 2>/dev/null &&
    curl -fsS --max-time 5 "$url/api/notes" >/dev/null; then
    printf 'Release %s serving requests at %s\n' "$LAB3_RELEASE" "$url"
    curl -fsS --max-time 5 -D - "$url/api/whoami"
    curl -fsS --max-time 5 -D - "$url/api/notes"
    exit 0
  fi
  sleep 1
done
exit 1
