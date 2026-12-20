#!/usr/bin/env bash
# compat-check.sh <repository>@<digest> decides whether a rollback target works on
# the live schema (FR-016, ROLLBACK_PLAN.md, Compatibility check). It runs on the
# workstation against the lab, never in Actions (SEC-001).
#
#  1. Live schema: "migrate status" as a short-lived Job, with the deployed
#     (stable) image and the migrator role.
#  2. Target labels: schema.latest and schema.minimum.
#  3. Releases since the target: the production values in Git, from the deployed
#     revision back to the commit that last deployed the target; each one's
#     schema.breaks-below.
#  4. Labels verdict: minimum <= live, and latest >= every later breaks-below.
#  5. Live probe: one pod of the target, with the deployed configuration, outside
#     the Service. Through the API server's pod proxy: /health/ready and two
#     catalog reads. This catches what no label declared.
#
# Compatible means both the labels and the probe say so. The JSON verdict goes to
# stdout and to .cache/compat-check/; progress goes to stderr. Exit 0 when
# compatible, 1 when not, 2 when the check itself could not run.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions
require_kind

registry=ghcr.io/mleager
values=deploy/envs/production/values.yaml
target=${1:-}
target=${target#"$registry/"}
[[ $target =~ ^(ecom-[a-z0-9-]+)@(sha256:[0-9a-f]{64})$ ]] \
  || { printf 'usage: make compat-check TARGET=ecom-<variant>@sha256:<digest>\n' >&2; exit 2; }
target_repo=${BASH_REMATCH[1]} target_digest=${BASH_REMATCH[2]}
target_short="$target_repo@${target_digest:7:12}"
stop() { printf 'FAIL: %s\n' "$*" >&2; exit 2; }
id=$(date -u +%Y%m%dT%H%M%SZ)
out=$ROOT/.cache/compat-check
mkdir -p "$out"

labels_of() {
  regctl image config --platform linux/amd64 "$registry/$1" --format '{{json .Config.Labels}}' 2>&1
}

# --- What is deployed ---------------------------------------------------------
app=$(lab_kubectl get application ecom --namespace argocd --output json </dev/null) || stop 'no lab: run make lab-up first'
revision=$(jq -r .status.sync.revision <<<"$app")
if ! git -C "$ROOT" cat-file -e "$revision^{commit}" 2>/dev/null; then
  GIT_TERMINAL_PROMPT=0 git -C "$ROOT" fetch --quiet "$(jq -r .spec.source.repoURL <<<"$app")" main \
    || stop "could not fetch the deployed revision ${revision:0:7}"
fi
stable=$(lab_kubectl get rollout ecom --namespace ecom --output jsonpath='{.status.stableRS}' </dev/null)
template=$(lab_kubectl get replicaset "ecom-$stable" --namespace ecom --output json </dev/null | jq '.spec.template') \
  || stop "could not read the stable ReplicaSet ecom-$stable"
deployed_image=$(jq -r '.spec.containers[] | select(.name == "api") | .image' <<<"$template")
info "deployed: ${deployed_image#"$registry/"} (stable ReplicaSet ecom-$stable, revision ${revision:0:7})"

# --- 1. Live schema -----------------------------------------------------------
job=compat-status-$id
job=${job,,}
jq --arg name "$job" --arg image "$deployed_image" '{
  apiVersion: "batch/v1", kind: "Job",
  metadata: {name: $name, labels: {"app.kubernetes.io/name": "ecom", "app.kubernetes.io/component": "migrate"}},
  spec: {backoffLimit: 0, activeDeadlineSeconds: 120, ttlSecondsAfterFinished: 600,
    template: {
      metadata: {labels: {"app.kubernetes.io/name": "ecom", "app.kubernetes.io/component": "migrate"}},
      spec: {restartPolicy: "Never", automountServiceAccountToken: false, securityContext: .spec.securityContext,
        volumes: [.spec.volumes[] | select(.name == "ca")],
        containers: [.spec.containers[] | select(.name == "api") | {
          name: "migrate", image: $image, command: ["migrate", "status"],
          env: [{name: "APP_ENV", value: "production"},
                {name: "DATABASE_URL", valueFrom: {secretKeyRef: {name: "ecom-db", key: "migrator-url"}}}],
          securityContext, volumeMounts: [.volumeMounts[] | select(.name == "ca")],
          resources: {requests: {cpu: "10m", memory: "32Mi"}, limits: {memory: "128Mi"}}}]}}}}' <<<"$template" \
  | lab_kubectl create --namespace ecom --filename - >/dev/null
lab_kubectl wait "job/$job" --namespace ecom --for=condition=Complete --timeout=120s >/dev/null </dev/null \
  || stop "migrate status did not complete: kubectl logs job/$job -n ecom"
summary=$(lab_kubectl logs "job/$job" --namespace ecom </dev/null | jq -c 'select(.event == "summary")' | tail -n 1)
live=$(jq -r '.version // empty' <<<"$summary")
[[ $live =~ ^[0-9]+$ ]] || stop "migrate status gave no schema version: $summary"
info "live schema: $live"

# --- 2. Target labels ---------------------------------------------------------
target_labels=$(labels_of "$target_repo@$target_digest") || stop "could not read the labels of $target_short: $target_labels"
schema=$(image_schema "$target_labels" "$target_digest") || stop "$target_short: $schema"
read -r target_latest target_minimum _ <<<"$schema"
info "target: $target_short, schema latest $target_latest, minimum $target_minimum"

# --- 3. Releases deployed since the target ------------------------------------
later='[]' found=false seen=' '
while read -r commit; do
  file=$(git -C "$ROOT" show "$commit:$values")
  repo=$(sed -n 's/^  repository: //p' <<<"$file") digest=$(sed -n 's/^  digest: //p' <<<"$file")
  version=$(sed -n 's/^  version: //p' <<<"$file")
  if [[ ${repo##*/} == "$target_repo" && $digest == "$target_digest" ]]; then
    found=true
    break
  fi
  [[ $seen != *" $digest "* ]] || continue
  seen+="$digest "
  # A release whose image is gone (a deleted package) can't be read; the probe
  # still tests the live schema, so it is noted rather than refused.
  breaks=unreadable
  if release_labels=$(labels_of "${repo##*/}@$digest"); then
    release_schema=$(image_schema "$release_labels" "$digest") || stop "${repo##*/} $version: $release_schema"
    read -r _ _ breaks <<<"$release_schema"
  fi
  later=$(jq -c --arg image "${repo##*/} $version" --arg digest "$digest" --arg commit "${commit:0:7}" --arg breaks "$breaks" \
    '. + [{image: $image, digest: $digest, commit: $commit, labels_readable: ($breaks != "unreadable"),
      breaks_below: (if $breaks == "-" or $breaks == "unreadable" then null else ($breaks | tonumber) end)}]' <<<"$later")
done < <(git -C "$ROOT" log --format=%H "$revision" -- "$values")
info "releases deployed since the target: $(jq -r 'map(.image) | join(", ") | if . == "" then "none" else . end' <<<"$later")"

# --- 4. Labels verdict --------------------------------------------------------
reasons='[]' notes='[]'
reason() { reasons=$(jq -c --arg r "$1" '. + [$r]' <<<"$reasons"); }
note() { notes=$(jq -c --arg r "$1" '. + [$r]' <<<"$notes"); }
((target_minimum <= live)) || reason "the target needs schema $target_minimum or later; the live schema is $live"
while read -r breaking; do
  [[ -n $breaking ]] && reason "$breaking"
done < <(jq -r --argjson latest "$target_latest" \
  '.[] | select(.breaks_below != null and $latest < .breaks_below) | "\(.image) (\(.commit)) breaks releases below schema \(.breaks_below); the target has \($latest)"' <<<"$later")
$found || note "the target was never deployed in the history of ${revision:0:7}, so every release in it counts as later"
jq -e 'any(.[]; .labels_readable and .breaks_below == null)' <<<"$later" >/dev/null \
  && note 'a later release that declares no breaks-below is trusted by the labels; only the probe tests it'
while read -r gone; do
  [[ -n $gone ]] && note "$gone"
done < <(jq -r '.[] | select(.labels_readable | not) | "\(.image) (\(.commit)) can no longer be read from the registry; only the probe covers it"' <<<"$later")
labels_ok=$(jq -r 'length == 0' <<<"$reasons")
info "labels: $([[ $labels_ok == true ]] && echo compatible || echo incompatible)"

# --- 5. Live probe ------------------------------------------------------------
pod=compat-probe-$id
pod=${pod,,}
# shellcheck disable=SC2329 # called by the EXIT trap
cleanup() { lab_kubectl delete pod "$pod" --namespace ecom --ignore-not-found --wait=false >/dev/null 2>&1 </dev/null || true; }
trap cleanup EXIT
jq --arg name "$pod" --arg image "$registry/$target_repo@$target_digest" '{
  apiVersion: "v1", kind: "Pod",
  metadata: {name: $name, labels: {"app.kubernetes.io/name": "ecom", "app.kubernetes.io/component": "compat-probe"}},
  spec: (.spec | .restartPolicy = "Never" | .activeDeadlineSeconds = 300
    | .containers |= map(if .name == "api" then .image = $image else . end))}' <<<"$template" \
  | lab_kubectl create --namespace ecom --filename - >/dev/null
info "probe: started $pod with the target image"
# The readiness probe runs every few seconds; give it a minute to pass.
ready=false
for _ in $(seq 30); do
  phase=$(lab_kubectl get pod "$pod" --namespace ecom --output json </dev/null)
  if jq -e '.status.conditions[]? | select(.type == "Ready" and .status == "True")' <<<"$phase" >/dev/null; then
    ready=true
    break
  fi
  jq -e '.status.phase == "Failed" or .status.phase == "Succeeded"' <<<"$phase" >/dev/null && break
  sleep 2
done
proxy=/api/v1/namespaces/ecom/pods/https:$pod:8443/proxy
call() {
  local result
  if result=$(lab_kubectl get --raw "$proxy$1" </dev/null 2>&1); then
    printf 'ok\t%s\n' "$result"
  else
    # kubectl reports the pod's status code by its API reason.
    case $result in
      *'(ServiceUnavailable)'*) result='returned 503' ;;
      *'(InternalError)'*) result='returned 500' ;;
      *'(NotFound)'*) result='returned 404' ;;
      *) result=$(head -n 1 <<<"$result") ;;
    esac
    printf 'failed\t%s\n' "$result"
  fi
}
probe='{}'
probe_step() { probe=$(jq -c --arg k "$1" --arg ok "$2" --arg detail "$3" '.[$k] = {ok: ($ok == "ok"), detail: $detail}' <<<"$probe"); }
IFS=$'\t' read -r status detail < <(call /health/ready)
probe_step ready "$status" "$([[ $status == ok ]] && echo 'returned 200' || echo "$detail")"
IFS=$'\t' read -r status detail < <(call '/api/v1/products?limit=100')
product_id=''
if [[ $status == ok ]]; then
  product_id=$(jq -r '.[0].id // empty' <<<"$detail")
  detail="returned $(jq length <<<"$detail") products"
fi
probe_step catalog_list "$status" "$detail"
if [[ -n $product_id ]]; then
  IFS=$'\t' read -r status detail < <(call "/api/v1/products/$product_id")
  [[ $status == ok ]] && detail='returned the product'
  probe_step product_detail "$status" "$detail"
else
  probe_step product_detail failed 'no product id from the catalog list'
fi
probe=$(jq -c --argjson ready "$ready" '.pod_ready = $ready' <<<"$probe")
probe_ok=$(jq -r '.pod_ready and .ready.ok and .catalog_list.ok and .product_detail.ok' <<<"$probe")
while read -r failed; do
  [[ -n $failed ]] && reason "probe: $failed"
done < <(jq -r 'to_entries[] | select(.value | type == "object" and .ok == false) | "\(.key): \(.value.detail)"' <<<"$probe")
[[ $ready == true ]] || reason 'probe: the pod did not become ready within 60 s'
info "probe: $([[ $probe_ok == true ]] && echo 'ready, catalog reads work' || echo 'failed')"

# --- Verdict ------------------------------------------------------------------
compatible=false
[[ $labels_ok == true && $probe_ok == true ]] && compatible=true
verdict=$(jq -n --arg target "$target_repo@$target_digest" --arg deployed "${deployed_image#"$registry/"}" \
  --arg revision "$revision" --argjson live "$live" --argjson latest "$target_latest" --argjson minimum "$target_minimum" \
  --argjson later "$later" --argjson found "$found" --argjson labels_ok "$labels_ok" --argjson probe "$probe" \
  --argjson compatible "$compatible" --argjson reasons "$reasons" --argjson notes "$notes" \
  --arg checked "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{
    checked_at: $checked, target: $target, deployed: $deployed, deployed_revision: $revision,
    live_schema: $live, target_schema: {latest: $latest, minimum: $minimum},
    target_in_history: $found, releases_since_target: $later,
    labels_compatible: $labels_ok, probe: $probe, compatible: $compatible, reasons: $reasons, notes: $notes}')
printf '%s\n' "$verdict" >"$out/$id.json"
printf '%s\n' "$verdict"
if [[ $compatible == true ]]; then
  info "COMPATIBLE: $target_short works on schema $live"
  exit 0
fi
info "INCOMPATIBLE: $target_short on schema $live; see reasons ($out/$id.json)"
exit 1
