#!/usr/bin/env bash
# evidence.sh NAME [STEP] exports a scenario run to evidence/<UTC timestamp>-NAME/,
# or one step of a multi-step run to evidence/<UTC timestamp>-NAME/STEP/
# (FR-030, FR-031; TECHNICAL_DESIGN.md, Evidence export). It reads what
# scripts/scenario.sh saved in .cache/scenario/NAME/, plus events and
# Prometheus, so run it before the cluster goes. It records why the rollout
# aborted, computes NFR-004 and NFR-005, and fails when a generated secret appears anywhere in the bundle (SEC-005).
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

name=${1:-} step=${2:-}
state=$ROOT/.cache/scenario/$name${step:+/$step}
[[ $name =~ ^[a-z0-9-]+$ && $step =~ ^([0-9]+-[a-z0-9-]+)?$ && -f $state/state.json ]] \
  || fail "usage: evidence.sh <name> [<step>], after make scenario-run SCENARIO=<name>"
field() { jq -r ".$1 // empty" "$state/state.json"; }
seconds() { date -d "$1" +%s; }

finished=$(field finished_at)
[[ -n $finished ]] || fail "the run in $state did not finish"
# A step's bundle goes in its run's directory.
run_started=$(field run_started_at)
out=$ROOT/evidence/$(date -u -d "${run_started:-$(field started_at)}" +%Y%m%dT%H%M%SZ)-$name${step:+/$step}
rm -rf "$out"
mkdir -p "$out/metrics" "$out/raw"
info "exporting the evidence to ${out#"$ROOT"/}"

# --- Objects -----------------------------------------------------------------
# Environment values are replaced: the pod templates name Secrets, but a value
# set inline could still be sensitive.
redact='walk(if type == "object" and has("env") and (.env | type) == "array"
  then .env |= map(if has("value") then .value = "(redacted)" else . end) else . end)
  | del(.items[]?.metadata.managedFields)'
to_yaml() { jq "$redact" "$1" | run_tool "$YQ_IMAGE" -P -o yaml '.' -; }
to_yaml "$state/outcome-rollout.json" >"$out/rollout.yaml"
to_yaml "$state/outcome-analysisrun.json" >"$out/analysisruns.yaml"
to_yaml "$state/outcome-replicaset.json" >"$out/replicasets.yaml"
last_app=$state/recovered-application.json
[[ -f $last_app ]] || last_app=$state/outcome-application.json
jq '{history: .status.history, operationState: .status.operationState}' "$last_app" >"$out/argocd-history.json"
lab_kubectl get events --namespace ecom --output json </dev/null \
  | jq '[.items[] | {time: (.eventTime // .lastTimestamp // .firstTimestamp), type, reason,
      object: "\(.involvedObject.kind)/\(.involvedObject.name)", message, count}] | sort_by(.time)' >"$out/events.json"
cp "$state"/check-*.txt "$out/" 2>/dev/null || true
cp "$state"/compat-check*.json "$out/" 2>/dev/null || true

# --- GitHub record (gitops mode with deployment statuses; ADR-0010) ------------
# What GitHub shows for each commit Argo CD synced in the window: its
# deploy/production statuses, its Deployment's statuses and any automatic revert
# PR. Read from the public API, without a token.
github() { curl --silent --fail --max-time 20 --header 'Accept: application/vnd.github+json' "https://api.github.com/repos/mleager/CICD-Recovery/$1"; }
if [[ $(field mode) == gitops && $(lab_kubectl get configmap argocd-notifications-cm --namespace argocd --output json </dev/null \
  | jq '.data // {} | has("subscriptions")') == true ]]; then
  mapfile -t revisions < <(jq -r --arg from "$(date -u -d "@$(($(seconds "$(field started_at)") - 60))" +%FT%TZ)" \
    '[.history[]? | select(.deployedAt >= $from) | .revision] | unique[]' "$out/argocd-history.json")
  # A success can be up to about a minute late (ADR-0010, spike result), and the
  # workflow records it a few seconds after that: wait for the last synced
  # commit's Deployment to have a final status.
  if ((${#revisions[@]})); then
    last=$(jq -r --arg from "$(date -u -d "@$(($(seconds "$(field started_at)") - 60))" +%FT%TZ)" \
      '[.history[]? | select(.deployedAt >= $from)] | last | .revision' "$out/argocd-history.json")
    for _ in $(seq 24); do
      id=$(github "deployments?sha=$last&environment=production" | jq '.[0].id // empty')
      [[ -n $id ]] && github "deployments/$id/statuses" | jq -e 'any(.[]; .state == "success" or .state == "failure" or .state == "error")' >/dev/null && break
      sleep 5
    done
  fi
  for sha in "${revisions[@]}"; do
    statuses=$(github "commits/$sha/statuses" | jq '[.[] | select(.context == "deploy/production") | {state, description, created_at}] | sort_by(.created_at)')
    deployment=$(github "deployments?sha=$sha&environment=production" | jq '.[0] // null | if . then {id, created_at} else null end')
    deployment_statuses='[]'
    [[ $deployment == null ]] || deployment_statuses=$(github "deployments/$(jq .id <<<"$deployment")/statuses" | jq '[.[] | {state, description, created_at}] | sort_by(.created_at)')
    revert=$(github "pulls?state=all&head=mleager:revert/${sha:0:12}" | jq '.[0] // null | if . then {number, title, user: .user.login, created_at, merged_at, html_url} else null end')
    jq -n --arg sha "$sha" --argjson s "$statuses" --argjson d "$deployment" --argjson ds "$deployment_statuses" --argjson r "$revert" \
      '{sha: $sha, statuses: $s, deployment: (if $d then $d + {statuses: $ds} else null end), revert_pr: $r}'
  done | jq -s . >"$out/github.json"
fi
cp "$state"/raw/*.log "$out/raw/" 2>/dev/null || true

# --- Metrics -----------------------------------------------------------------
start=$(($(seconds "$(field started_at)") - 60)) end=$(($(seconds "$finished") + 60))
# count LABELS is the request counter, with more label matchers.
count() { printf 'http_server_request_duration_seconds_count{namespace="ecom"%s}' "${1:-}"; }
five=', http_response_status_class="5xx"'
{
  prom_range "sum by (rollouts_pod_template_hash) (rate($(count "$five")[1m])) / sum by (rollouts_pod_template_hash) (rate($(count)[1m]))" "$start" "$end" 15 >"$out/metrics/error-ratio-by-hash.json"
  prom_range 'histogram_quantile(0.95, sum by (le, rollouts_pod_template_hash) (rate(http_server_request_duration_seconds_bucket{namespace="ecom"}[1m])))' "$start" "$end" 15 >"$out/metrics/p95-by-hash.json"
  prom_range "sum by (rollouts_pod_template_hash) (increase($(count)[1m]))" "$start" "$end" 15 >"$out/metrics/requests-by-hash.json"
  prom_range "(sum(rate($(count "$five")[1m])) or vector(0)) / sum(rate($(count)[1m]))" "$start" "$end" 15 >"$out/metrics/service-error-ratio.json"
}

# --- Targets -----------------------------------------------------------------
canary_hash=$(field canary_hash) ready_at=$(field canary_ready_at) created_at=$(field canary_created_at)
abort_at=$(jq -r '[.items[0].status.conditions[]? | select(.reason == "RolloutAborted") | .lastTransitionTime][0] // empty' "$state/outcome-rollout.json")
nfr004='not measured' nfr005='not measured' abort='did not abort'
if [[ -n $abort_at ]]; then
  abort="$abort_at: $(field abort_message)"
  [[ -z $created_at ]] || abort+=" ($(($(seconds "$abort_at") - $(seconds "$created_at"))) s after the first canary pod was created)"
fi
if [[ -n $abort_at && -n $ready_at ]]; then
  detect=$(($(seconds "$abort_at") - $(seconds "$ready_at")))
  nfr004="$detect s from the first ready canary pod ($ready_at) to the abort ($abort_at): $( ((detect <= 300)) && echo met || echo 'NOT met' ) (≤ 300 s)"
elif [[ -n $abort_at && -n $created_at ]]; then
  nfr004='does not apply: no canary pod became ready, so analysis never ran'
fi
if [[ -n $abort_at && -n $canary_hash ]]; then
  window=$(($(seconds "$abort_at") - $(seconds "$(field staged_at)")))
  share=$(prom_value "(sum(increase($(count ", rollouts_pod_template_hash=\"$canary_hash\"")[${window}s])) or vector(0)) / sum(increase($(count)[${window}s]))" "$(seconds "$abort_at")")
  if [[ -n $share ]]; then
    nfr005=$(jq -rn --argjson s "$share" --arg w "$window" \
      '"\($s * 1000 | round / 10)% of requests between staging and the abort (\($w) s) went to the canary: \(if $s <= 0.22 then "met" else "NOT met" end) (about 20%)"')
  fi
fi

# --- Timeline ----------------------------------------------------------------
{
  jq -r '"\(.started_at)\tscenario started (\(.mode) mode)",
    "\(.staged_at)\tchange seen on the Rollout: \(.change)",
    (.canary_created_at // empty | "\(.)\tfirst canary pod created"),
    (.canary_ready_at // empty | "\(.)\tfirst canary pod ready"),
    "\(.outcome_at)\toutcome seen: \(.outcome)",
    "\(.contained_at)\tcontainment checked",
    (.compat_checked_at // empty | "\(.)\tcompat-check of the stable release done"),
    (.revert_closed_at // empty | "\(.)\tautomatic revert PR closed unmerged"),
    (.roll_forward_at // empty | "\(.)\troll forward: retry and promote --full"),
    (.recovery as $r | .recovered_at // empty
      | "\(.)\trecovered: Healthy on \(if $r == "roll-forward" then "the new release" else "the stable release" end)")' "$state/state.json"
  jq -r '.history[]?
    | "\(.deployStartedAt)\tArgo CD sync of \(.revision[0:7]) started", "\(.deployedAt)\tArgo CD sync of \(.revision[0:7]) finished"' "$out/argocd-history.json"
  jq -r '.items[] | .status.metricResults[]? as $m | $m.measurements[]?
    | "\(.finishedAt)\tanalysis \($m.name): \(.phase) (\(.value))"' "$state/outcome-analysisrun.json"
  [[ -z $abort_at ]] || printf '%s\tthe Rollout aborted\n' "$abort_at"
  jq -r '.[] | select(.reason == "SuccessfulCreate" and (.object | startswith("Job/"))) | "\(.time)\t\(.object): \(.message)"' "$out/events.json"
  jq -r '.[] | select(.object == "Rollout/ecom" and .type == "Warning") | "\(.time)\tRollout \(.reason): \(.message)"' "$out/events.json"
  [[ ! -f $out/github.json ]] || jq -r '.[] | .sha[0:7] as $c
    | (.statuses[] | "\(.created_at)\tGitHub: deploy/production \(.state) on \($c)"),
      (.deployment // empty | .statuses[] | "\(.created_at)\tGitHub: Deployment of \($c) \(.state)"),
      (.revert_pr // empty | "\(.created_at)\tGitHub: revert PR #\(.number) opened by \(.user)",
        (.merged_at // empty | "\(.)\tGitHub: revert PR merged"))' "$out/github.json"
} | awk -F'\t' -v from="$(date -u -d "@$start" +%FT%TZ)" '$1 >= from' | sort | uniq \
  | awk -F'\t' 'BEGIN { print "| Time (UTC) | Event |"; print "|---|---|" } { printf "| %s | %s |\n", $1, $2 }' >"$out/timeline.md"

# --- Summary -----------------------------------------------------------------
{
  printf '# Scenario %s%s\n\n' "$name" "${step:+, step $step}"
  jq -r --arg o "$(field outcome)" --arg abort "$abort" '"| | |\n|---|---|",
    "| Mode | `\(.mode)` |",
    "| Stable release | `\(.base_digest)`, commit `\(.base_revision[0:12])` |",
    if .kind == "config" then "| Change | `\(.change)` (configuration only, same image) |"
    else "| Released | `\(.target_repository):\(.target_version)@\(.target_digest)` |" end,
    "| Staged commit | \(.staged_revision | if . then "`\(.[0:12])`" else "the merged PR" end) |",
    "| Outcome | **\($o)** (expected \(.expected_outcome)) |",
    "| Abort | \($abort) |",
    "| Window | \(.started_at) to \(.finished_at) |"' "$state/state.json"
  printf '\n## Targets\n\n| Target | Measured |\n|---|---|\n'
  printf '| NFR-004 detection | %s |\n| NFR-005 limited impact | %s |\n' "$nfr004" "$nfr005"
  printf '\n## Checks\n\n```text\n'
  cat "$out"/check-*.txt 2>/dev/null || printf 'no check output\n'
  # shellcheck disable=SC2016 # the backticks are Markdown
  printf '```\n\nFiles: `timeline.md`, `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml`, `argocd-history.json`, `events.json`, `metrics/`, and in gitops mode `github.json`. Canary logs are in `raw/`, which is not committed.\n'
} >"$out/summary.md"

# --- SEC-005: no generated secret in the bundle -------------------------------
# Values are compared, never printed. TLS keys are compared by their longest line;
# certificates are public, and of a service-account token only the token counts.
leaks=0
while IFS=$'\t' read -r where value; do
  if grep -rqF -- "$value" "$out"; then
    printf 'FAIL: the evidence contains the value of %s\n' "$where" >&2
    leaks=1
  fi
done < <(lab_kubectl get secrets --all-namespaces --output json </dev/null | jq -r '
  .items[] | select(.type != "helm.sh/release.v1")
  | select(.metadata.namespace | IN("ecom", "lab", "monitoring", "argocd", "data", "cert-manager"))
  | "\(.metadata.namespace)/\(.metadata.name)" as $s | .type as $type | (.data // {}) | to_entries[]
  | select(.key | test("\\.crt$") | not)
  | select($type != "kubernetes.io/service-account-token" or .key == "token")
  | (.value | @base64d | split("\n") | max_by(length)) as $v | select($v | length >= 8)
  | "\($s) \(.key)\t\($v)"')
((leaks == 0)) || fail "secrets found in $out: delete the bundle"
info "evidence written: ${out#"$ROOT"/}/summary.md"
sed -n '/## Targets/,/## Checks/p' "$out/summary.md" | grep '^| NFR' >&2
