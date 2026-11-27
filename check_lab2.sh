#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")"
export COMPOSE_PROJECT_NAME="notes-lab2-check-$$"
export LAB2_PORT="${LAB2_PORT:-8080}"
export DOCKER_BUILDKIT=1
url="http://127.0.0.1:$LAB2_PORT"
scratch="$(mktemp -d)"
app_file=backend/app.py
cp "$app_file" "$scratch/app.py"

cleanup() {
  cp "$scratch/app.py" "$app_file"
  docker compose down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$scratch"
}
trap cleanup EXIT

build() {
  local variant="$1" dockerfile="$2" phase="$3"
  local log="$scratch/$variant-$phase.log"
  if ! docker build --progress=plain -f "$dockerfile" -t "notes-lab2:$variant" . >"$log" 2>&1; then
    cat "$log" >&2
    return 1
  fi
}

echo '== Размер образов и пользователь =='
docker compose config --quiet
build bad Dockerfile.bad initial
build good Dockerfile initial
bad_size="$(docker image inspect notes-lab2:bad --format '{{.Size}}')"
good_size="$(docker image inspect notes-lab2:good --format '{{.Size}}')"
bad_user="$(docker run --rm --entrypoint whoami notes-lab2:bad)"
printf 'bad:  %s bytes (whoami=%s)\ngood: %s bytes\n' "$bad_size" "$bad_user" "$good_size"
test "$good_size" -lt "$bad_size"
test "$bad_user" = root

echo '== Пересборка после изменения backend/app.py =='
printf '\n# Lab 2 cache demonstration\n' >>"$app_file"
bad_start="$(date +%s%3N)"
build bad Dockerfile.bad rebuild
bad_end="$(date +%s%3N)"
good_start="$(date +%s%3N)"
build good Dockerfile rebuild
good_end="$(date +%s%3N)"
cp "$scratch/app.py" "$app_file"
printf 'bad rebuild: %d ms\ngood rebuild: %d ms\n' "$((bad_end - bad_start))" "$((good_end - good_start))"

dependency_cache() {
  awk -v pattern="$1" '
    $0 ~ pattern { step = $1 }
    $1 == step && $2 == "CACHED" { cached = 1 }
    END { if (!step) print "missing"; else print (cached ? "cached" : "rebuilt") }
  ' "$2"
}
bad_cache="$(dependency_cache 'RUN pip install' "$scratch/bad-rebuild.log")"
good_cache="$(dependency_cache 'RUN python -m venv' "$scratch/good-rebuild.log")"
printf 'bad dependency layer: %s\ngood dependency layer: %s\n' "$bad_cache" "$good_cache"
test "$bad_cache" = rebuilt
test "$good_cache" = cached

echo '== Запуск стека =='
docker compose up -d --wait --wait-timeout 90
docker compose ps
good_user="$(docker compose exec -T backend whoami)"
printf 'docker compose exec -T backend whoami: %s\n' "$good_user"
test "$good_user" = app
curl -fsS --max-time 10 "$url/" | grep -F 'Мои заметки'
curl -fsS --max-time 10 "$url/app.js" >/dev/null

echo '== Создание заметки и пересоздание PostgreSQL =='
note="lab2-persistence-$(date +%s)-$$"
payload="$(printf '{"text":"%s"}' "$note")"
status="$(curl -fsS --max-time 10 -o "$scratch/note.json" -w '%{http_code}' \
  -H 'Content-Type: application/json' --data "$payload" "$url/api/notes")"
test "$status" = 201
printf 'POST /api/notes: HTTP %s\n' "$status"
cat "$scratch/note.json"
old_db="$(docker compose ps -q db)"
docker compose rm -sf db
docker compose up -d --wait --wait-timeout 90 db
new_db="$(docker compose ps -q db)"
test -n "$old_db"
test -n "$new_db"
test "$old_db" != "$new_db"
printf 'PostgreSQL before: %.12s\nPostgreSQL after:  %.12s\n' "$old_db" "$new_db"
docker inspect "$new_db" --format '{{range .Mounts}}{{if eq .Type "volume"}}Named volume: {{.Name}}{{end}}{{end}}'
curl -fsS --max-time 10 "$url/api/notes" | grep -F "$note"

echo '== Изоляция frontend от PostgreSQL =='
front_id="$(docker compose ps -q frontend)"
db_ip="$(docker inspect "$new_db" --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}')"
test -n "$db_ip"
docker run --rm --network "container:$front_id" --entrypoint python notes-lab2:good -c '
import socket
import sys

with socket.create_connection(("backend", 8000), timeout=3):
    print("frontend network -> backend:8000: connected")
try:
    with socket.create_connection((sys.argv[1], 5432), timeout=3):
        sys.exit("frontend network -> PostgreSQL: unexpected connection")
except OSError as error:
    print(f"frontend network -> PostgreSQL:5432: blocked ({error})")
' "$db_ip"

if [[ -n "${LAB2_SCREENSHOTS_DIR:-}" ]]; then
  mkdir -p "$LAB2_SCREENSHOTS_DIR"
  google-chrome --headless --no-sandbox --disable-dev-shm-usage \
    --window-size=1280,850 --virtual-time-budget=3500 \
    --screenshot="$LAB2_SCREENSHOTS_DIR/notes-service.png" "$url/" >/dev/null 2>&1
fi

echo 'PASS: Lab 2 Docker checks'
