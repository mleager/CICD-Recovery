#!/usr/bin/env bash
# Repository policy (SEC-002, SEC-003, NFR-002):
#   - every workflow sets top-level permissions and pins actions to a commit SHA
#   - every image reference is pinned by digest, and nothing uses :latest
#   - the rendered charts follow scripts/lib/policy.jq (images, pod security,
#     the metrics port)
#   - a promotion PR changes only image.* in the production values (FR-013)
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

# A promotion PR changes only image.* in the production values. promote.yml
# names its branch promote/…; the "promotion" label counts too, but gh adds it
# after the PR opens, so the branch name is what the first ci run sees.
# In ci the checkout is the PR's merge commit, so its first parent is the base.
# Locally: PROMOTION_BRANCH=promote/x PROMOTION_BASE=origin/main make policy
branch=${PROMOTION_BRANCH:-${GITHUB_HEAD_REF:-}}
labelled=false
if [[ -n ${GITHUB_EVENT_PATH:-} && -f $GITHUB_EVENT_PATH ]] \
  && jq -e 'any(.pull_request.labels[]?; .name == "promotion")' "$GITHUB_EVENT_PATH" >/dev/null; then
  labelled=true
fi
if [[ $branch == promote/* ]] || $labelled; then
  values=deploy/envs/production/values.yaml
  base=${PROMOTION_BASE:-HEAD^1}
  if ! git rev-parse --quiet --verify "$base^{commit}" >/dev/null; then
    bad "promotion PR: base $base is not available (the ci checkout needs fetch-depth 2)"
  else
    changed=$(git diff --name-only "$base" HEAD)
    [[ $changed == "$values" ]] || bad "promotion PR: changes files other than $values: $(tr '\n' ' ' <<<"$changed")"
    yq_stdin() { run_tool "$YQ_IMAGE" -o json "$1" -; }
    before=$(git show "$base:$values" | yq_stdin 'del(.image)') after=$(yq_stdin 'del(.image)' <"$values")
    [[ $before == "$after" ]] || bad "promotion PR: changes $values outside image.*"
    image=$(yq_stdin '.image' <"$values")
    jq -e 'keys == (["digest","repository","variant","version"])
      and (.repository | test("^ghcr\\.io/mleager/ecom-[a-z0-9-]+$"))
      and (.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))
      and (.digest | test("^sha256:[0-9a-f]{64}$"))
      and (.repository == "ghcr.io/mleager/ecom-" + .variant)' <<<"$image" >/dev/null \
      || bad "promotion PR: image.* must be a repository, version, digest and matching variant: $(jq -c . <<<"$image")"
  fi
fi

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
