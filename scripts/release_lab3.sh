#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
project="${COMPOSE_PROJECT_NAME:-notes-lab3}"
state="${LAB3_STATE_DIR:-$HOME/.local/state/notes-lab3/$project}"
mkdir -p "$state"
exec 9>"$state/lock"
flock 9

releases=()
if [[ -f "$state/releases" ]]; then
  mapfile -t releases < "$state/releases"
fi
current_image="${releases[0]:-}"
current_id="${releases[1]:-}"
previous_image="${releases[2]:-}"
previous_id="${releases[3]:-}"

save_releases() {
  printf '%s\n' "$1" "$2" "$3" "$4" > "$state/releases.next"
  mv -f "$state/releases.next" "$state/releases"
}

case "${1:-}" in
  deploy)
    image="${2:?usage: release_lab3.sh deploy IMAGE RELEASE}"
    release="${3:?usage: release_lab3.sh deploy IMAGE RELEASE}"
    [[ "$image" != *$'\n'* && "$release" != *$'\n'* ]]
    printf '%s\n' "$image" "$release" > "$state/pending"
    bash scripts/deploy_lab3.sh "$image" "$release"
    if [[ "$image" != "$current_image" || "$release" != "$current_id" ]]; then
      save_releases "$image" "$release" "$current_image" "$current_id"
    fi
    rm -f "$state/pending"
    ;;
  rollback)
    target_image="$previous_image"
    target_id="$previous_id"
    if [[ -s "$state/pending" ]]; then
      target_image="$current_image"
      target_id="$current_id"
    fi
    if [[ -z "$target_image" || -z "$target_id" ]]; then
      echo 'No verified release to restore' >&2
      exit 1
    fi
    start="$(date +%s%3N)"
    printf 'Restoring release %s (%s)\n' "$target_id" "$target_image"
    if ! docker image inspect "$target_image" >/dev/null 2>&1; then
      docker pull "$target_image"
    fi
    bash scripts/deploy_lab3.sh "$target_image" "$target_id"
    if [[ "$target_image" != "$current_image" || "$target_id" != "$current_id" ]]; then
      save_releases "$target_image" "$target_id" "$current_image" "$current_id"
    fi
    rm -f "$state/pending"
    printf 'Rollback took %s ms (including HTTP verification)\n' "$(($(date +%s%3N) - start))"
    ;;
  *)
    echo 'Usage: release_lab3.sh deploy IMAGE RELEASE | rollback' >&2
    exit 2
    ;;
esac
