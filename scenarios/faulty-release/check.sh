#!/usr/bin/env bash
# shellcheck disable=SC2329 # the assertions are called through check()
# check.sh contained|recovered asserts the faulty-release outcome (FR-045;
# TEST_PLAN.md, Scenario checks). It reads the state and snapshots that
# scripts/scenario.sh saved, the cluster and Prometheus, prints one line per
# assertion and exits 0 only when every line holds.
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib/common.sh"
load_versions

phase=${1:-}
[[ $phase == contained || $phase == recovered ]] || fail 'usage: check.sh contained|recovered'
state=$ROOT/.cache/scenario/faulty-release
[[ -f $state/state.json ]] || fail "no scenario state in $state: run make scenario-run SCENARIO=faulty-release"
field() { jq -r ".$1 // empty" "$state/state.json"; }
base_digest=$(field base_digest) stable_hash=$(field stable_hash)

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

# Every running ecom pod runs the stable digest.
pods_on_stable() {
  lab_kubectl get pods --namespace ecom --selector rollouts-pod-template-hash --output json </dev/null \
    | jq -e --arg d "$base_digest" '[.items[] | select(.status.phase == "Running")] as $p
      | ($p | length) > 0 and all($p[]; any(.spec.containers[].image; endswith($d)))' >/dev/null
}

if [[ $phase == contained ]]; then
  # Only AnalysisRuns of this run count: the same image gives the same
  # pod-template hash, and runs from earlier scenarios stay in the cluster.
  analysis_failed() {
    jq -e --arg h "$(field canary_hash)" --arg since "$(field started_at)" 'any(.items[];
      .metadata.labels["rollouts-pod-template-hash"] == $h and .metadata.creationTimestamp >= $since and .status.phase == "Failed"
      and any(.status.metricResults[]; .name == "canary-error-ratio" and .phase == "Failed"))' \
      "$state/outcome-analysisrun.json" >/dev/null
  }
  aborted() { jq -e '.items[0].status.abort == true' "$state/outcome-rollout.json" >/dev/null; }
  # From 30 s after the abort, so requests the canary served are not counted.
  stable_errors_low() {
    local since window ratio
    since=$(date -d "$(field outcome_at)" +%s)
    window=$(($(date +%s) - since - 30))
    ((window >= 60)) || return 1
    ratio=$(prom_value "(sum(increase(http_server_request_duration_seconds_count{namespace=\"ecom\", rollouts_pod_template_hash=\"$stable_hash\", http_response_status_class=\"5xx\"}[${window}s])) or vector(0))
      / sum(increase(http_server_request_duration_seconds_count{namespace=\"ecom\", rollouts_pod_template_hash=\"$stable_hash\"}[${window}s]))")
    printf '      stable 5xx ratio over %s s after the abort: %s\n' "$window" "${ratio:-none}"
    [[ -n $ratio ]] && jq -en --argjson r "$ratio" '$r < 0.01' >/dev/null
  }
  check 'an AnalysisRun of the canary failed, with canary-error-ratio failing' analysis_failed
  check 'the Rollout aborted (status.abort is true)' aborted
  check "every running ecom pod runs the stable digest ${base_digest:7:12}" pods_on_stable
  check 'the stable 5xx ratio after the abort is below 0.01' stable_errors_low
else
  healthy_on_stable() {
    lab_kubectl get rollout ecom --namespace ecom --output json </dev/null | jq -e --arg d "$base_digest" '
      .status.phase == "Healthy" and .status.stableRS == .status.currentPodHash
      and any(.spec.template.spec.containers[].image; endswith($d))' >/dev/null
  }
  check "the Rollout is Healthy on the stable digest ${base_digest:7:12}" healthy_on_stable
  check 'every running ecom pod runs the stable digest' pods_on_stable
fi
exit "$failed"
