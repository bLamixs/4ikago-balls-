#!/usr/bin/env bash
set -euo pipefail

output="$(realpath -m "${1:-evidence}")"
mkdir -p "$output"
cd "$(dirname "$0")/.."
project="lab2star-$(date +%s)-$$"
export LAB2_PORT="${LAB2_PORT:-18082}"
export COMPOSE_PROJECT_NAME="$project"
unset LAB2_BACKEND_CPUS LAB2_BACKEND_MEMORY
compose=(docker compose -f compose.yaml -f compose.lab2-star.yaml)
url="http://127.0.0.1:$LAB2_PORT"
cleanup() {
  local status=$?
  trap - EXIT
  if (( status != 0 )); then
    "${compose[@]}" ps -a >&2 || true
    "${compose[@]}" logs --tail=45 >&2 || true
  fi
  "${compose[@]}" down -v --remove-orphans >&2 || true
  exit "$status"
}
trap cleanup EXIT

api() {
  curl -fsS --max-time 8 "$url/api/notes"
}

seed() {
  "${compose[@]}" exec -T db psql -v ON_ERROR_STOP=1 -U notes_user -d notes_db \
    -c "INSERT INTO notes (text) SELECT repeat('a', $2) FROM generate_series(1, $1);"
}

load() {
  python3 - "$url/api/notes" "$1" <<'PY'
from concurrent.futures import ThreadPoolExecutor
from sys import argv
from time import monotonic
from urllib.request import urlopen

url, seconds = argv[1:]
deadline = monotonic() + int(seconds)

def worker(_):
    ok = errors = 0
    while monotonic() < deadline:
        try:
            with urlopen(url, timeout=4) as response:
                response.read()
            ok += 1
        except OSError:
            errors += 1
    return ok, errors

with ThreadPoolExecutor(max_workers=8) as pool:
    results = list(pool.map(worker, range(8)))
ok, errors = map(sum, zip(*results))
print(f"HTTP 200: {ok}; failed: {errors}")
if ok == 0 or (int(seconds) >= 8 and errors != 0):
    raise SystemExit(1)
PY
}

throttle_count() {
  docker exec "$backend" awk '$1 == "nr_throttled" {print $2}' /sys/fs/cgroup/cpu.stat
}

echo '=== Recovery after PostgreSQL exits ==='
"${compose[@]}" up -d --wait --wait-timeout 120 --build
"${compose[@]}" ps
db="$("${compose[@]}" ps -q db)"
backend="$("${compose[@]}" ps -q backend)"
curl -fsS --max-time 8 -H 'Content-Type: application/json' \
  -d '{"text":"lab2star-recovery-marker"}' "$url/api/notes"
printf '\n'
api | grep -q lab2star-recovery-marker
restarts_before="$(docker inspect -f '{{.RestartCount}}' "$db")"
backend_before="$(docker inspect -f '{{.State.StartedAt}}' "$backend")"

# Docker treats a manual container stop differently from a process failure.
sleep 10
docker exec -u postgres "$db" sh -c 'pg_ctl -D "$PGDATA" stop -m immediate -W' || true
printf 'HTTP immediately after shutdown request: '
curl -sS -o /dev/null --max-time 4 -w '%{http_code}\n' "$url/api/notes" || true
for attempt in $(seq 1 60); do
  restarts_after="$(docker inspect -f '{{.RestartCount}}' "$db")"
  if (( restarts_after > restarts_before )) &&
    [[ "$(docker inspect -f '{{.State.Health.Status}}' "$db")" == healthy ]] &&
    api > "$output/recovered.json" && grep -q lab2star-recovery-marker "$output/recovered.json"; then
    break
  fi
  sleep 1
done
(( restarts_after > restarts_before ))
grep -q lab2star-recovery-marker "$output/recovered.json"
[[ "$backend_before" == "$(docker inspect -f '{{.State.StartedAt}}' "$backend")" ]]
printf 'Same database container %s, RestartCount %s -> %s. Backend was not restarted.\n' \
  "$db" "$restarts_before" "$restarts_after"
cat "$output/recovered.json"

echo '=== CPU throttling: 0.05 CPU, 160 MiB ==='
seed 800 256
docker update --cpus .05 "$backend" >/dev/null
before="$(throttle_count)"
load 8 > "$output/cpu-tight-http.txt" &
traffic=$!
sleep 2
docker stats --no-stream "$("${compose[@]}" ps -q frontend)" "$backend" "$db" | tee "$output/cpu-tight.txt"
wait "$traffic" || true
cat "$output/cpu-tight-http.txt"
after="$(throttle_count)"
printf 'nr_throttled: %s -> %s (delta %s)\n' "$before" "$after" "$((after - before))" | tee -a "$output/cpu-tight.txt"
(( after > before ))

echo '=== Stable: 0.75 CPU, 160 MiB, same dataset and concurrency ==='
docker update --cpus .75 "$backend" >/dev/null
before="$(throttle_count)"
load 8 > "$output/stable-http.txt" &
traffic=$!
sleep 2
docker stats --no-stream "$("${compose[@]}" ps -q frontend)" "$backend" "$db" | tee "$output/stable.txt"
wait "$traffic"
cat "$output/stable-http.txt"
after="$(throttle_count)"
printf 'nr_throttled: %s -> %s (delta %s)\n' "$before" "$after" "$((after - before))" | tee -a "$output/stable.txt"

echo '=== OOM: 48 MiB, large response without pagination ==='
seed 12000 900
oom_kills() {
  docker exec "$backend" awk '$1 == "oom_kill" {print $2}' /sys/fs/cgroup/memory.events
}
oom_before="$(oom_kills)"
events_since="$(date -u +%Y-%m-%dT%H:%M:%S.%NZ)"
docker update --memory 48m --memory-swap 48m "$backend" >/dev/null
for attempt in $(seq 1 3); do
  curl -sS --max-time 6 -o /dev/null -w 'HTTP %{http_code}\n' "$url/api/notes" || true
done
docker events --since "$events_since" --until "$(date +%s).999999999" \
  --filter "container=$backend" --filter event=oom \
  --format '{{.Time}} {{.Action}} {{.Actor.ID}}' | tee "$output/oom.txt"
oom_after="$(oom_kills 2>/dev/null || echo 0)"
printf 'cgroup oom_kill: %s -> %s\n' "$oom_before" "$oom_after" | tee -a "$output/oom.txt"
if (( oom_after <= oom_before )); then
  grep -q ' oom ' "$output/oom.txt"
fi

echo '=== Restore limits and verify the service ==='
docker update --memory 160m --memory-swap 160m "$backend" >/dev/null
for attempt in $(seq 1 20); do
  if api > /dev/null; then
    echo 'HTTP 200 after restoring the memory limit'
    exit 0
  fi
  sleep 1
done
exit 1
