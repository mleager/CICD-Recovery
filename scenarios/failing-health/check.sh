#!/usr/bin/env bash
# shellcheck disable=SC2329 # the assertions are called through check()
# check.sh contained|recovered asserts the failing-health outcome (FR-024,
# FR-042; TEST_PLAN.md, Scenario checks). It reads the state and snapshots that
# scripts/scenario.sh saved, the cluster and Prometheus, prints one line per
# assertion and exits 0 only when every line holds.
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib/common.sh"
load_versions

phase=${1:-}
[[ $phase == contained || $phase == recovered ]] || fail 'usage: check.sh contained|recovered'
state=$ROOT/.cache/scenario/failing-health
[[ -f $state/state.json ]] || fail "no scenario state in $state: run make scenario-run SCENARIO=failing-health"
field() { jq -r ".$1 // empty" "$state/state.json"; }
stable_hash=$(field stable_hash) canary_hash=$(field canary_hash)
# since TIME is the number of seconds from TIME to now, for range queries.
since() { echo $(($(date +%s) - $(date -d "$1" +%s))); }
count() { printf 'http_server_request_duration_seconds_count{namespace="ecom"%s}' "${1:-}"; }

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

# Every running ecom pod belongs to the stable pod template.
pods_on_stable() {
  lab_kubectl get pods --namespace ecom --selector rollouts-pod-template-hash --output json </dev/null \
    | jq -e --arg h "$stable_hash" '[.items[] | select(.status.phase == "Running")] as $p
      | ($p | length) > 0 and all($p[]; .metadata.labels["rollouts-pod-template-hash"] == $h)' >/dev/null
}

if [[ $phase == contained ]]; then
  # kube-state-metrics saw the canary's pods, and none was ever Ready.
  never_ready() {
    local pods ready
    [[ -n $canary_hash && -n $(field canary_created_at) && -z $(field canary_ready_at) ]] || return 1
    pods=$(prom_value "count(count_over_time(kube_pod_status_ready{namespace=\"ecom\", condition=\"true\", pod=~\"ecom-$canary_hash-.*\"}[$(since "$(field canary_created_at)")s]))")
    ready=$(prom_value "max(max_over_time(kube_pod_status_ready{namespace=\"ecom\", condition=\"true\", pod=~\"ecom-$canary_hash-.*\"}[$(since "$(field canary_created_at)")s]))")
    printf '      canary pods seen by kube-state-metrics: %s, most ever ready: %s\n' "${pods:-0}" "${ready:-none}"
    [[ ${pods:-0} -gt 0 && $ready == 0 ]]
  }
  no_requests() {
    local requests
    requests=$(prom_value "sum(increase($(count ", rollouts_pod_template_hash=\"$canary_hash\"")[$(since "$(field staged_at)")s])) or vector(0)")
    printf '      requests served by the canary: %s\n' "${requests:-none}"
    [[ -n $requests ]] && jq -en --argjson r "$requests" '$r == 0' >/dev/null
  }
  # Argo Rollouts' progress-deadline message (ProgressDeadlineExceeded): "ReplicaSet
  # ... has timed out progressing". An analysis abort names the failed metric.
  deadline_abort() {
    jq -e '.items[0].status.abort == true' "$state/outcome-rollout.json" >/dev/null \
      && grep -qF 'has timed out progressing' <<<"$(field abort_message)"
  }
  # Only AnalysisRuns of this run count, as in faulty-release.
  no_analysis_failed() {
    jq -e --arg h "$canary_hash" --arg since "$(field started_at)" 'all(.items[];
      .metadata.labels["rollouts-pod-template-hash"] != $h or .metadata.creationTimestamp < $since or .status.phase != "Failed")' \
      "$state/outcome-analysisrun.json" >/dev/null
  }
  # The canary never took traffic, so the whole incident counts.
  stable_errors_low() {
    local window ratio
    window=$(since "$(field staged_at)")
    ratio=$(prom_value "(sum(increase($(count ", rollouts_pod_template_hash=\"$stable_hash\", http_response_status_class=\"5xx\"")[${window}s])) or vector(0))
      / sum(increase($(count ", rollouts_pod_template_hash=\"$stable_hash\"")[${window}s]))")
    printf '      stable 5xx ratio over the %s s since the change: %s\n' "$window" "${ratio:-none}"
    [[ -n $ratio ]] && jq -en --argjson r "$ratio" '$r < 0.01' >/dev/null
  }
  check 'no canary pod was ever ready (kube_pod_status_ready)' never_ready
  check 'the canary served no requests' no_requests
  check 'the Rollout aborted at its progress deadline' deadline_abort
  check 'no AnalysisRun of the canary failed: the deadline, not analysis, stopped it' no_analysis_failed
  check "every running ecom pod is on the stable template $stable_hash" pods_on_stable
  check 'the stable 5xx ratio since the change is below 0.01' stable_errors_low
else
  healthy_on_stable() {
    lab_kubectl get rollout ecom --namespace ecom --output json </dev/null | jq -e --arg h "$stable_hash" '
      .status.phase == "Healthy" and .status.stableRS == $h and .status.currentPodHash == $h' >/dev/null
  }
  check "the Rollout is Healthy on the stable template $stable_hash" healthy_on_stable
  check 'every running ecom pod is on the stable template' pods_on_stable
fi
exit "$failed"
