#!/usr/bin/env bash
# shellcheck disable=SC2329 # the assertions are called through check()
# check.sh 1-expand|2-rollback|3-expand|4-contract asserts one step of the
# expand-contract scenario (FR-044, FR-016; TEST_PLAN.md, Scenario checks).
# scripts/scenario.sh calls it once each step is promoted. It reads the step's
# state and snapshots, the cluster, PostgreSQL (as postgres, in postgres-0) and
# Prometheus, runs compat-check where the step needs a verdict, prints one line
# per assertion and exits 0 only when every line holds.
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib/common.sh"
load_versions

step=${1:-}
[[ $step =~ ^(1-expand|2-rollback|3-expand|4-contract)$ ]] || fail 'usage: check.sh 1-expand|2-rollback|3-expand|4-contract'
state=$ROOT/.cache/scenario/expand-contract/$step
[[ -f $state/state.json ]] || fail "no state in $state: run make scenario-run SCENARIO=expand-contract"
field() { jq -r ".$1 // empty" "$state/state.json"; }
canary_hash=$(field canary_hash) target_digest=$(field target_digest)
# The images, from run.sh.
STEPS=()
# shellcheck source=run.sh
source "$(dirname "$0")/run.sh"
image_ref() { local repository digest; read -r repository _ digest <<<"$1"; printf '%s@%s\n' "$repository" "$digest"; }
base_image=$(image_ref "$base") expand_image=$(image_ref "$expand")

since() { echo $(($(date +%s) - $(date -d "$1" +%s))); }
count() { printf 'http_server_request_duration_seconds_count{namespace="ecom"%s}' "${1:-}"; }
psql_ecom() {
  local args=() statement
  for statement in "$@"; do args+=(--command="$statement"); done
  lab_kubectl exec --namespace ecom postgres-0 -- psql --username=postgres --dbname=ecom --quiet --tuples-only --no-align \
    --set=ON_ERROR_STOP=1 "${args[@]}" </dev/null
}

failed=0
check() {
  local description=$1
  shift
  if "$@"; then
    printf 'PASS  %s\n' "$description"
  else
    printf 'FAIL  %s\n' "$description"
    failed=1
  fi
}

# --- Every step ----------------------------------------------------------------
promoted() {
  [[ $(field outcome) == promoted ]] && lab_kubectl get rollout ecom --namespace ecom --output json </dev/null \
    | jq -e --arg d "$target_digest" '.status.phase == "Healthy" and .status.stableRS == .status.currentPodHash
      and any(.spec.template.spec.containers[].image; endswith($d))' >/dev/null
}
# This step's AnalysisRuns of the canary, from the outcome snapshot.
analysis_clean() {
  [[ -n $canary_hash ]] && jq -e --arg h "$canary_hash" --arg since "$(field started_at)" '
    [.items[] | select(.metadata.labels["rollouts-pod-template-hash"] == $h and .metadata.creationTimestamp >= $since)] as $runs
    | ($runs | length) > 0 and all($runs[]; all(.status.metricResults[]?; .phase != "Failed" and .phase != "Error"))' \
    "$state/outcome-analysisrun.json" >/dev/null
}
# Over the whole step, both pod templates: from the change reaching the Rollout
# (after the PreSync migration) to now.
errors_low() {
  local window ratio
  window=$(since "$(field staged_at)")
  ratio=$(prom_value "(sum(increase($(count ', http_response_status_class="5xx"')[${window}s])) or vector(0)) / sum(increase($(count)[${window}s]))")
  printf '      5xx ratio over the %s s since the change reached the Rollout: %s\n' "$window" "${ratio:-none}"
  [[ -n $ratio ]] && jq -en --argjson r "$ratio" '$r < 0.01' >/dev/null
}
schema_is() {
  local schema
  schema=$(psql_ecom 'SELECT max(version_id) FROM goose_db_version WHERE is_applied')
  printf '      live schema: %s\n' "$schema"
  [[ $schema == "$1" ]]
}

# compat_check NAME IMAGE runs compat-check and saves its verdict as NAME.json in
# the step's state, which evidence.sh copies. Prints the exit status (0
# compatible, 1 not, 2 could not run).
compat_check() {
  local verdict=0
  "$ROOT/scripts/compat-check.sh" "$2" >"$state/$1.json" 2>"$state/$1.log" || verdict=$?
  printf '%s\n' "$verdict"
}
compat_says() {
  local file=$state/$1.json
  printf '      %s: compatible %s; %s\n' "$(jq -r .target "$file")" "$(jq -r .compatible "$file")" \
    "$(jq -r 'if (.reasons | length) > 0 then .reasons | join("; ") else "no reasons" end' "$file")"
}

check "the step was promoted: the Rollout is Healthy on ${target_digest:7:12}" promoted
check "no AnalysisRun of this step's canary failed" analysis_clean
check 'the 5xx ratio over the step is below 0.01' errors_low

case $step in
  1-expand | 3-expand)
    # Inside a transaction that is rolled back: a write to either column shows
    # in the other.
    trigger_syncs() {
      local id result
      id=$(psql_ecom 'SELECT id FROM products ORDER BY id LIMIT 1')
      result=$(psql_ecom 'BEGIN' \
        "UPDATE products SET image_url = 'https://example.com/old-column.png' WHERE id = '$id' RETURNING image_location" \
        "UPDATE products SET image_location = 'https://example.com/new-column.png' WHERE id = '$id' RETURNING image_url" \
        'ROLLBACK')
      printf '      product %s: image_url write gave image_location %s; image_location write gave image_url %s\n' \
        "$id" "$(sed -n 1p <<<"$result")" "$(sed -n 2p <<<"$result")"
      [[ $result == $'https://example.com/old-column.png\nhttps://example.com/new-column.png' ]]
    }
    base_compatible() {
      local verdict
      verdict=$(compat_check compat-check "$base_image")
      compat_says compat-check
      [[ $verdict == 0 ]]
    }
    check 'the live schema is 17' schema_is 17
    check 'the trigger copies image_url to image_location and back' trigger_syncs
    check 'compat-check accepts 1.0.1 on schema 17: rolling back is safe' base_compatible
    ;;
  2-rollback)
    check 'the live schema is still 17: the rollback kept the expand migration' schema_is 17
    ;;
  4-contract)
    column_gone() {
      local left
      left=$(psql_ecom "SELECT count(*) FROM information_schema.columns WHERE table_name = 'products' AND column_name = 'image_url'")
      printf '      products.image_url columns left: %s\n' "$left"
      [[ $left == 0 ]]
    }
    # Refused by both: the labels (the contract's breaks-below in the history)
    # and the live probe (a catalog read fails).
    base_refused() {
      local verdict
      verdict=$(compat_check compat-check "$base_image")
      compat_says compat-check
      [[ $verdict == 1 ]] && jq -e '.labels_compatible == false
        and any(.probe | to_entries[]; (.value | type) == "object" and .value.ok == false)' "$state/compat-check.json" >/dev/null
    }
    expand_compatible() {
      local verdict
      verdict=$(compat_check compat-check-expand "$expand_image")
      compat_says compat-check-expand
      [[ $verdict == 0 ]]
    }
    check 'the live schema is 18' schema_is 18
    check 'products.image_url is gone' column_gone
    check 'compat-check refuses 1.0.1 on schema 18, by its labels and by the probe' base_refused
    check 'compat-check accepts expand on schema 18: expand is the rollback target now' expand_compatible
    ;;
esac
exit "$failed"
