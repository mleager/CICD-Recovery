#!/usr/bin/env bash
# shellcheck disable=SC2329 # the assertions are called through check()
# check.sh contained|recovered asserts the unsafe-migration outcome (FR-016,
# FR-043; TEST_PLAN.md, Scenario checks). It reads the state, snapshots and
# compat-check verdict that scripts/scenario.sh saved, the cluster, Prometheus
# and, in gitops mode, GitHub's public API. It prints one line per assertion and
# exits 0 only when every line holds.
#
# "contained" is the phase name scenario.sh uses; here it checks the incident:
# the abort did not contain it.
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib/common.sh"
load_versions

phase=${1:-}
[[ $phase == contained || $phase == recovered ]] || fail 'usage: check.sh contained|recovered'
state=$ROOT/.cache/scenario/unsafe-migration
[[ -f $state/state.json ]] || fail "no scenario state in $state: run make scenario-run SCENARIO=unsafe-migration"
field() { jq -r ".$1 // empty" "$state/state.json"; }
stable_hash=$(field stable_hash) canary_hash=$(field canary_hash) target_digest=$(field target_digest)
since() { echo $(($(date +%s) - $(date -d "$1" +%s))); }
count() { printf 'http_server_request_duration_seconds_count{namespace="ecom"%s}' "${1:-}"; }
# ratio5xx SELECTOR SECONDS is the 5xx share of the selected requests.
ratio5xx() {
  prom_value "(sum(increase($(count "$1, http_response_status_class=\"5xx\"")[$2s])) or vector(0)) / sum(increase($(count "$1")[$2s]))"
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

# This run's AnalysisRuns of the canary, from the outcome snapshot.
metric_failed() {
  jq -e --arg h "$canary_hash" --arg since "$(field started_at)" --arg m "$1" 'any(.items[];
    .metadata.labels["rollouts-pod-template-hash"] == $h and .metadata.creationTimestamp >= $since
    and any(.status.metricResults[]?; .name == $m and .phase == "Failed"))' "$state/outcome-analysisrun.json" >/dev/null
}

if [[ $phase == contained ]]; then
  schema_17() {
    local schema
    schema=$(lab_kubectl exec --namespace ecom postgres-0 -- psql --username=postgres --dbname=ecom --tuples-only --no-align \
      --command='SELECT max(version_id) FROM goose_db_version WHERE is_applied' </dev/null)
    printf '      live schema: %s\n' "$schema"
    [[ $schema == 17 ]]
  }
  aborted() { jq -e '.items[0].status.abort == true' "$state/outcome-rollout.json" >/dev/null; }
  service_failed() { metric_failed service-error-ratio; }
  canary_passed() { [[ -n $canary_hash ]] && ! metric_failed canary-error-ratio; }
  # From the change reaching the Rollout, after the PreSync migration, to now:
  # the canary steps and the time after the abort.
  stable_errors_high() {
    local window ratio
    window=$(since "$(field staged_at)")
    ratio=$(ratio5xx ", rollouts_pod_template_hash=\"$stable_hash\"" "$window")
    printf '      stable 5xx ratio over the %s s since the migration: %s\n' "$window" "${ratio:-none}"
    [[ -n $ratio ]] && jq -en --argjson r "$ratio" '$r > 0.5' >/dev/null
  }
  compat_refused() {
    [[ -f $state/compat-check.json ]] || return 1
    printf '      compat-check: %s\n' "$(jq -r '.reasons | join("; ")' "$state/compat-check.json")"
    jq -e '.compatible == false and .live_schema == 17' "$state/compat-check.json" >/dev/null
  }
  revert_closed() {
    local pr
    [[ -n $(field revert_pr) ]] || return 1
    pr=$(curl --silent --fail --max-time 20 --header 'Accept: application/vnd.github+json' \
      "https://api.github.com/repos/mleager/CICD-Recovery/pulls/$(field revert_pr)") || return 1
    printf '      revert PR #%s: %s, merged_at %s\n' "$(field revert_pr)" "$(jq -r .state <<<"$pr")" "$(jq -r .merged_at <<<"$pr")"
    jq -e '.state == "closed" and .merged_at == null' <<<"$pr" >/dev/null
  }
  check 'the live schema is 17: the migration stayed applied after the abort' schema_17
  check 'an AnalysisRun of the canary failed, with service-error-ratio failing' service_failed
  check 'canary-error-ratio never failed: the canary worked' canary_passed
  check 'the Rollout aborted (status.abort is true)' aborted
  check 'the stable 5xx ratio since the migration is above 0.5' stable_errors_high
  check 'compat-check refused the stable release on schema 17' compat_refused
  if [[ $(field mode) == gitops ]]; then
    check 'the automatic revert PR was closed without merging' revert_closed
  fi
else
  healthy_on_target() {
    lab_kubectl get rollout ecom --namespace ecom --output json </dev/null | jq -e --arg d "$target_digest" '
      .status.phase == "Healthy" and .status.stableRS == .status.currentPodHash
      and any(.spec.template.spec.containers[].image; endswith($d))' >/dev/null
  }
  pods_on_target() {
    lab_kubectl get pods --namespace ecom --selector rollouts-pod-template-hash --output json </dev/null \
      | jq -e --arg d "$target_digest" '[.items[] | select(.status.phase == "Running")] as $p
        | ($p | length) > 0 and all($p[]; any(.spec.containers[].image; endswith($d)))' >/dev/null
  }
  errors_low() {
    local window ratio
    window=$(since "$(field recovered_at)")
    ((window >= 60)) || return 1
    ratio=$(ratio5xx '' "$window")
    printf '      5xx ratio over the %s s since the roll forward: %s\n' "$window" "${ratio:-none}"
    [[ -n $ratio ]] && jq -en --argjson r "$ratio" '$r < 0.01' >/dev/null
  }
  check "the Rollout is Healthy on the new release ${target_digest:7:12}" healthy_on_target
  check 'every running ecom pod runs the new release' pods_on_target
  check 'the 5xx ratio since the roll forward is below 0.01' errors_low
fi
exit "$failed"
