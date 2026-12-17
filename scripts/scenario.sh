#!/usr/bin/env bash
# scenario.sh NAME runs scenarios/NAME (TECHNICAL_DESIGN.md, Commands):
# reseed the catalog, stage the release, follow the rollout to its outcome,
# check it, recover, check again, export the evidence. A non-zero exit means the
# expected outcome didn't happen.
#
# The lab's mode decides how the release reaches Argo CD:
#   local   a commit on top of the deployed one goes to the in-cluster mirror,
#           and recovery puts the deployed commit back.
#   gitops  you run promote, approve it and merge its PR; recovery is your
#           revert PR. The script waits for both.
#
# scenarios/NAME/run.sh is sourced and sets TARGET_REPOSITORY, TARGET_VERSION,
# TARGET_DIGEST and EXPECTED_OUTCOME (aborted or promoted). check.sh is called
# with "contained" after the outcome and "recovered" after recovery.
# State, snapshots and canary logs go to .cache/scenario/NAME/.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

name=${1:-}
dir=$ROOT/scenarios/$name
[[ $name =~ ^[a-z0-9-]+$ && -f $dir/run.sh ]] || fail "usage: scenario.sh <name>, one of: $(find "$ROOT/scenarios" -mindepth 2 -maxdepth 2 -name run.sh -printf '%h\n' | xargs -n1 basename | sort | xargs)"
TARGET_REPOSITORY='' TARGET_VERSION='' TARGET_DIGEST='' EXPECTED_OUTCOME=''
# shellcheck source=/dev/null
source "$dir/run.sh"
[[ $TARGET_REPOSITORY =~ ^ghcr\.io/mleager/ecom-[a-z0-9-]+$ && $TARGET_VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ \
  && $TARGET_DIGEST =~ ^sha256:[0-9a-f]{64}$ && $EXPECTED_OUTCOME =~ ^(aborted|promoted)$ ]] \
  || fail "$dir/run.sh must set TARGET_REPOSITORY, TARGET_VERSION, TARGET_DIGEST and EXPECTED_OUTCOME"
target_variant=${TARGET_REPOSITORY##*/ecom-}

# How long the stable pods are watched after an abort before "contained" is
# checked: four analysis intervals.
CONTAINMENT_SECONDS=${CONTAINMENT_SECONDS:-120}
state=$ROOT/.cache/scenario/$name
values=deploy/envs/production/values.yaml

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
rollout_json() { lab_kubectl get rollout ecom --namespace ecom --output json </dev/null; }
# The digest the Rollout's pod template runs.
template_digest() { jq -r '[.spec.template.spec.containers[].image | select(startswith("ghcr.io/mleager/ecom-"))][0] | split("@")[1]' <<<"$1"; }
# record KEY VALUE adds a field to state.json.
record() { jq --arg k "$1" --arg v "$2" '.[$k] = $v' "$state/state.json" >"$state/state.tmp" && mv "$state/state.tmp" "$state/state.json"; }

# snapshot LABEL saves the objects check.sh and evidence.sh read.
snapshot() {
  local kind
  for kind in rollout analysisrun replicaset pod; do
    lab_kubectl get "$kind" --namespace ecom --output json </dev/null >"$state/$1-$kind.json"
  done
  lab_kubectl get application ecom --namespace argocd --output json </dev/null >"$state/$1-application.json"
}

# save_canary_logs copies the logs of the canary's pods. An abort deletes them at
# once (RELEASE_STRATEGY.md, What abort does), so this runs during the rollout.
save_canary_logs() {
  local hash pod
  hash=$(jq -r 'select(.status.currentPodHash != .status.stableRS) | .status.currentPodHash // empty' <<<"$1")
  [[ -n $hash ]] || return 0
  for pod in $(lab_kubectl get pods --namespace ecom --selector "rollouts-pod-template-hash=$hash" \
    --output jsonpath='{.items[*].metadata.name}' </dev/null); do
    if lab_kubectl logs --namespace ecom "$pod" --all-containers --timestamps </dev/null >"$state/raw/$pod.log.tmp" 2>/dev/null; then
      mv "$state/raw/$pod.log.tmp" "$state/raw/$pod.log"
    else
      rm -f "$state/raw/$pod.log.tmp"
    fi
  done
}

# note_canary records the canary's pod-template hash and when its first pod
# became ready (NFR-004 counts from there).
note_canary() {
  local hash ready
  hash=$(jq -r 'select(.status.currentPodHash != .status.stableRS and .status.abort != true) | .status.currentPodHash // empty' <<<"$1")
  [[ -n $hash ]] || return 0
  [[ $(jq -r '.canary_hash // empty' "$state/state.json") == "$hash" ]] || record canary_hash "$hash"
  [[ -z $(jq -r '.canary_ready_at // empty' "$state/state.json") ]] || return 0
  ready=$(lab_kubectl get pods --namespace ecom --selector "rollouts-pod-template-hash=$hash" --output json </dev/null \
    | jq -r '[.items[].status.conditions[]? | select(.type == "Ready" and .status == "True") | .lastTransitionTime] | sort | first // empty')
  [[ -z $ready ]] || record canary_ready_at "$ready"
}

# reseed runs the catalog seed again, so the lab data the scenario counts on is
# there (8 long descriptions among 42 visible products). It only adds or
# repairs; nothing in this scenario changes the schema.
reseed() {
  info 'reseeding the catalog'
  lab_kubectl get job seed --namespace lab --output json </dev/null \
    | jq 'del(.metadata | .uid, .resourceVersion, .creationTimestamp, .managedFields, .labels["controller-uid", "batch.kubernetes.io/controller-uid"])
      | del(.status, .spec.selector)
      | .spec.template.metadata.labels |= del(.["controller-uid", "batch.kubernetes.io/controller-uid", "job-name", "batch.kubernetes.io/job-name"])' \
    | lab_kubectl replace --force --filename - >/dev/null
  lab_kubectl wait job/seed --namespace lab --for=condition=Complete --timeout=180s </dev/null >/dev/null \
    || fail 'the seed job did not complete: make rollout is no help here, see kubectl logs job/seed -n lab'
}

# stage_local commits the target image on top of the deployed commit, in a
# temporary worktree, and makes it the mirror's main. The branch checked out
# here is not touched.
stage_local() {
  local tree=$ROOT/.cache/scenario-worktree commit
  git -C "$ROOT" worktree remove --force "$tree" 2>/dev/null || rm -rf "$tree"
  git -C "$ROOT" worktree add --quiet --detach "$tree" "$base_revision"
  # The same edit as promote-pr.sh: the four image.* lines, nothing else.
  awk -v repository="$TARGET_REPOSITORY" -v version="$TARGET_VERSION" -v digest="$TARGET_DIGEST" -v variant="$target_variant" '
    /^[^ #]/ { in_image = ($0 == "image:") }
    in_image && /^  repository: / { $0 = "  repository: " repository; n++ }
    in_image && /^  version: / { $0 = "  version: " version; n++ }
    in_image && /^  digest: / { $0 = "  digest: " digest; n++ }
    in_image && /^  variant: / { $0 = "  variant: " variant; n++ }
    { print }
    END { exit n != 4 }' "$tree/$values" >"$tree/$values.new" || fail "could not find the four image.* lines in $values"
  mv "$tree/$values.new" "$tree/$values"
  git -C "$tree" -c user.name='lab scenario' -c user.email='scenario@lab.invalid' \
    commit --quiet --all --message "scenario $name: deploy ${TARGET_REPOSITORY##*/} $TARGET_VERSION"
  commit=$(git -C "$tree" rev-parse HEAD)
  mirror_commit "$commit"
  git -C "$ROOT" worktree remove --force "$tree"
  record staged_revision "$commit"
  info "staged ${commit:0:7} on the mirror: ${TARGET_REPOSITORY##*/} $TARGET_VERSION"
}

# wait_for_digest DIGEST SECONDS waits until the Rollout's template runs DIGEST.
wait_for_digest() {
  local deadline=$((SECONDS + $2))
  while ((SECONDS < deadline)); do
    [[ $(template_digest "$(rollout_json)") == "$1" ]] && return 0
    sleep 5
  done
  return 1
}

# follow watches the rollout until it aborts, is promoted or pauses, saving the
# canary's logs on the way, and prints the outcome.
follow() {
  local deadline=$((SECONDS + 1200)) rollout outcome='' step='' now_step
  while ((SECONDS < deadline)); do
    rollout=$(rollout_json)
    save_canary_logs "$rollout"
    note_canary "$rollout"
    now_step=$(jq -r 'select(.status.abort != true and .status.currentPodHash != .status.stableRS)
      | "the canary has \(.status.updatedReplicas // 0) of \(.spec.replicas) pods"' <<<"$rollout")
    [[ -z $now_step || $now_step == "$step" ]] || info "$now_step"
    step=$now_step
    outcome=$(jq -r --arg d "$TARGET_DIGEST" '
      if .status.abort == true then "aborted"
      elif any(.status.pauseConditions[]?; .reason == "InconclusiveAnalysisRun") then "inconclusive"
      elif .status.phase == "Healthy" and .status.stableRS == .status.currentPodHash
        and ([.spec.template.spec.containers[].image | select(endswith($d))] | length) > 0 then "promoted"
      else "" end' <<<"$rollout")
    [[ -z $outcome ]] || break
    sleep 5
  done
  printf '%s\n' "${outcome:-timeout}"
}

# --- Preconditions -----------------------------------------------------------
app=$(lab_kubectl get application ecom --namespace argocd --output json </dev/null) || fail 'no lab: run make lab-up first'
mode=gitops
[[ $(jq -r .spec.source.repoURL <<<"$app") != git://git-mirror.* ]] || mode=local
base_revision=$(jq -r .status.sync.revision <<<"$app")
[[ $(jq -r '"\(.status.sync.status) \(.status.health.status)"' <<<"$app") == 'Synced Healthy' ]] \
  || fail 'the app is not Synced and Healthy: run make lab-up first'
if [[ $mode == local && $base_revision != "$(git -C "$ROOT" rev-parse HEAD)" ]]; then
  fail "the lab runs ${base_revision:0:7}, not the checked-out commit: run make lab-up first"
fi
rollout=$(rollout_json)
base_digest=$(template_digest "$rollout")
[[ $(jq -r '.status.phase' <<<"$rollout") == Healthy ]] || fail 'the Rollout is not Healthy'
[[ $base_digest != "$TARGET_DIGEST" ]] || fail "the lab already runs $TARGET_DIGEST"

rm -rf "$state"
mkdir -p "$state/raw"
jq -n --arg n "$name" --arg m "$mode" --arg r "$base_revision" --arg b "$base_digest" \
  --arg tr "$TARGET_REPOSITORY" --arg tv "$TARGET_VERSION" --arg td "$TARGET_DIGEST" --arg e "$EXPECTED_OUTCOME" --arg t "$(now)" \
  --arg sh "$(jq -r .status.stableRS <<<"$rollout")" \
  '{scenario: $n, mode: $m, base_revision: $r, base_digest: $b, stable_hash: $sh, target_repository: $tr, target_version: $tv,
    target_digest: $td, expected_outcome: $e, started_at: $t}' >"$state/state.json"
info "scenario $name in $mode mode; stable runs $base_digest"

# --- Stage -------------------------------------------------------------------
reseed
if [[ $mode == local ]]; then
  stage_local
else
  info "Run promote on GitHub with repository=${TARGET_REPOSITORY##*/} version=$TARGET_VERSION digest=$TARGET_DIGEST,"
  info 'approve production, approve the PR'\''s ci run, and merge it. Waiting up to 60 minutes.'
fi
wait_for_digest "$TARGET_DIGEST" "$([[ $mode == local ]] && echo 300 || echo 3600)" \
  || fail 'the release never reached the Rollout'
record staged_at "$(now)"

# --- Outcome -----------------------------------------------------------------
outcome=$(follow)
record outcome "$outcome"
record outcome_at "$(now)"
snapshot outcome
info "outcome: $outcome (expected $EXPECTED_OUTCOME)"
status=0
[[ $outcome == "$EXPECTED_OUTCOME" ]] || status=1
if [[ $outcome == aborted ]]; then
  info "watching the stable pods for $CONTAINMENT_SECONDS s"
  sleep "$CONTAINMENT_SECONDS"
fi
record contained_at "$(now)"
if [[ -x $dir/check.sh ]]; then
  "$dir/check.sh" contained | tee "$state/check-contained.txt" || status=1
fi

# --- Recover -----------------------------------------------------------------
if [[ $outcome != promoted ]]; then
  if [[ $mode == local ]]; then
    info "recovering: the mirror's main goes back to ${base_revision:0:7}"
    mirror_commit "$base_revision"
    wait_for_app "$base_revision" 900
  else
    info 'Recover with a revert PR of the promotion merge, and merge it. Waiting up to 60 minutes.'
    wait_for_digest "$base_digest" 3600 || fail 'the revert never reached the Rollout'
  fi
  # Healthy on the stable release again.
  deadline=$((SECONDS + 600))
  until [[ $(rollout_json | jq -r --arg d "$base_digest" '.status.phase == "Healthy" and .status.stableRS == .status.currentPodHash
    and ([.spec.template.spec.containers[].image | select(endswith($d))] | length) > 0') == true ]]; do
    ((SECONDS < deadline)) || fail 'the Rollout did not become Healthy on the stable release'
    sleep 5
  done
  record recovered_at "$(now)"
  snapshot recovered
  if [[ -x $dir/check.sh ]]; then
    "$dir/check.sh" recovered | tee "$state/check-recovered.txt" || status=1
  fi
fi
record finished_at "$(now)"

if [[ -x $ROOT/scripts/evidence.sh ]]; then
  "$ROOT/scripts/evidence.sh" "$name" || status=1
fi
((status == 0)) || fail "scenario $name: the expected outcome did not happen; see $state"
info "scenario $name passed ($outcome)"
