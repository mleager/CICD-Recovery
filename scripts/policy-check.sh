#!/usr/bin/env bash
# Repository policy (SEC-002, SEC-003, NFR-002):
#   - every workflow sets top-level permissions and pins actions to a commit SHA
#   - every image reference is pinned by digest, and nothing uses :latest
#   - the rendered charts follow scripts/lib/policy.jq (images, pod security,
#     the metrics port)
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$ROOT/scripts/lib/render.sh"
load_versions
cd "$ROOT"

errors=0
bad() { printf 'POLICY: %s\n' "$*" >&2; errors=$((errors + 1)); }

# Workflows: permissions and pinned actions.
for wf in .github/workflows/*.yml; do
  [[ -e $wf ]] || continue
  grep -qE '^permissions:' "$wf" || bad "$wf: no top-level permissions"
  while IFS= read -r ref; do
    [[ $ref == ./* ]] && continue
    [[ $ref =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40}$ ]] || bad "$wf: action not pinned to a commit SHA: $ref"
  done < <(sed -nE 's/^[[:space:]-]*uses:[[:space:]]*([^[:space:]#]+).*/\1/p' "$wf")
done

# versions.env: every image is pinned by digest.
while IFS='=' read -r key value; do
  [[ $key =~ _IMAGE$ ]] || continue
  [[ $value =~ @sha256:[0-9a-f]{64}$ ]] || bad "versions.env: $key is not pinned by digest"
done < <(grep -E '^[A-Z0-9_]+=' versions.env)

# versions.env: every chart is a versioned archive with a checksum.
while IFS='=' read -r key value; do
  [[ $value =~ ^https://.+-v?[0-9]+\.[0-9]+\.[0-9]+\.tgz$ ]] || bad "versions.env: $key is not a versioned chart archive"
  grep -qE "^${key}_SHA256=[0-9a-f]{64}$" versions.env || bad "versions.env: $key has no checksum"
done < <(grep -E '^[A-Z0-9_]+_CHART=' versions.env || true)

# YAML outside workflows: every image: line is pinned by digest.
while IFS= read -r hit; do
  bad "image not pinned by digest: $hit"
done < <(git ls-files --cached --others --exclude-standard -- '*.yaml' '*.yml' \
  | grep -v '^\.github/' \
  | xargs -r grep -nE '^[[:space:]-]*image:[[:space:]]*[^[:space:]{]' \
  | grep -vE '@sha256:[0-9a-f]{64}' || true)

# Nothing anywhere refers to :latest.
while IFS= read -r hit; do
  bad "uses :latest: $hit"
done < <(git ls-files --cached --others --exclude-standard -- '*.yaml' '*.yml' '*.env' '*.sh' Makefile \
  | xargs -r grep -nE '[a-z0-9]:latest([^a-z0-9-]|$)' | grep -v 'scripts/policy-check.sh' || true)

# The rendered charts, with the settings the lab uses.
render_all
for file in "$RENDERED"/*.json; do
  name=$(basename "$file" .json) own=false
  [[ " ${PLATFORM_RELEASES[*]} " == *" $name "* ]] || own=true
  violations=$(jq --raw-output --arg name "$name" --argjson own "$own" --from-file scripts/lib/policy.jq "$file")
  while IFS= read -r hit; do
    [[ -z $hit ]] || bad "$hit"
  done <<<"$violations"
done

((errors == 0)) || fail "$errors policy violation(s)"
info 'policy passed'
