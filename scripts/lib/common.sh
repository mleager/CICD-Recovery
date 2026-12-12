# Shared helpers. Source from scripts in this repository.
# shellcheck shell=bash

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
export ROOT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*" >&2; }

# load_versions exports every KEY=value line of versions.env.
load_versions() {
  local line
  while IFS= read -r line; do
    [[ $line =~ ^[A-Z0-9_]+= ]] || continue
    export "${line?}"
  done < "$ROOT/versions.env"
}

# run_tool IMAGE ARGS... runs a pinned tool image over the repository, read-only.
run_tool() {
  local image=$1
  shift
  docker run --rm --quiet --network none --user "$(id -u):$(id -g)" \
    -v "$ROOT:/repo:ro" -w /repo "$image" "$@"
}
