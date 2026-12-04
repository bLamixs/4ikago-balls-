#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
working="${1:?usage: check_lab3_star.sh IMAGE RELEASE}"
release="${2:?usage: check_lab3_star.sh IMAGE RELEASE}"
export COMPOSE_PROJECT_NAME="notes-rollback-$$"
export LAB3_STATE_DIR="$(mktemp -d)"
export LAB2_PORT="${LAB3_ROLLBACK_PORT:-18084}"
broken="notes-lab3:broken-$$"
url="http://127.0.0.1:$LAB2_PORT"
cleanup() {
  LAB3_IMAGE="$working" LAB3_RELEASE="$release" docker compose \
    -f compose.yaml -f compose.lab3.yaml down -v --remove-orphans >&2 || true
  docker image rm "$broken" >/dev/null 2>&1 || true
  rm -f "$LAB3_STATE_DIR"/{lock,releases,releases.next,pending}
  rmdir "$LAB3_STATE_DIR"
}
trap cleanup EXIT

echo '=== Deploy the known-good image ==='
bash scripts/release_lab3.sh deploy "$working" "$release"
curl -fsS --max-time 8 -H 'Content-Type: application/json' \
  -d '{"text":"lab3-rollback-marker"}' "$url/api/notes"
printf '\n'

echo '=== Deploy an image that exits at startup ==='
docker build --tag "$broken" -f - . <<EOF
FROM $working
CMD ["python", "-c", "raise SystemExit('deliberately broken lab release')"]
EOF
if bash scripts/release_lab3.sh deploy "$broken" "broken-$release"; then
  echo 'Broken release was unexpectedly accepted' >&2
  exit 1
fi
printf 'Failed release HTTP status: '
status="$(curl -sS -o /dev/null --max-time 4 -w '%{http_code}' "$url/api/notes" || true)"
printf '%s\n' "$status"
[[ "$status" != 200 ]]
LAB3_IMAGE="$broken" LAB3_RELEASE="broken-$release" docker compose \
  -f compose.yaml -f compose.lab3.yaml logs --tail=10 backend

echo '=== Roll back with one command ==='
bash scripts/release_lab3.sh rollback
notes="$(curl -fsS --max-time 8 "$url/api/notes")"
printf '%s\n' "$notes"
grep -q lab3-rollback-marker <<<"$notes"
echo 'The original release and the saved note are available again.'
