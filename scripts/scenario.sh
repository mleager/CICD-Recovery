#!/usr/bin/env bash
# scenario.sh NAME runs scenarios/NAME (TECHNICAL_DESIGN.md, Commands):
# reseed the catalog, stage the change, follow the rollout to its outcome,
# check it, recover, check again, export the evidence. A non-zero exit means the
# expected outcome didn't happen.
#
# The lab's mode decides how the release reaches Argo CD:
#   local   a commit on top of the deployed one goes to the in-cluster mirror,
#           and recovery puts the deployed commit back.
#   gitops  you merge the change's PR (an image goes through promote); recovery
#           is your revert PR. The script waits for both.
#
# scenarios/NAME/run.sh is sourced and sets EXPECTED_OUTCOME (aborted or
# promoted) and the change, one of:
#   an image          TARGET_REPOSITORY, TARGET_VERSION, TARGET_DIGEST
#   a configuration   CONFIG_KEY, CONFIG_VALUE: one config.* value in the
#                     production values (FR-014)
#   or steps          STEPS: several image changes in a row, each one line
#                     "NAME METHOD REPOSITORY VERSION DIGEST", every one
#                     expected to be promoted. METHOD is promote or revert and
#                     only changes what gitops mode asks you to do; locally each
#                     step is a commit on top of the last.
# The rollout is followed by its pod-template hash, so all work the same way.
# check.sh is called with "contained" after the outcome and "recovered" after
# recovery; for steps, with N-NAME after step N is promoted, and each step's
# state and evidence go to .cache/scenario/NAME/N-NAME/.
#
# Optional, in run.sh:
#   RECOVERY=roll-forward  instead of a rollback (ROLLBACK_PLAN.md, Unsafe
#                          migration): compat-check runs against the stable
#                          release first and must say incompatible; in gitops
#                          mode you close the automatic revert PR unmerged. Then
#                          the aborted Rollout is retried and promoted fully.
#   RESET_DB=true          after the evidence, put the lab back on the baseline
#                          release and run lab-reset-db (lab housekeeping, not
#                          part of the recovery).
# State, snapshots and canary logs go to .cache/scenario/NAME/.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

name=${1:-}
dir=$ROOT/scenarios/$name
[[ $name =~ ^[a-z0-9-]+$ && -f $dir/run.sh ]] || fail "usage: scenario.sh <name>, one of: $(find "$ROOT/scenarios" -mindepth 2 -maxdepth 2 -name run.sh -printf '%h\n' | xargs -n1 basename | sort | xargs)"
TARGET_REPOSITORY='' TARGET_VERSION='' TARGET_DIGEST='' CONFIG_KEY='' CONFIG_VALUE='' EXPECTED_OUTCOME=''
RECOVERY=rollback RESET_DB=false STEPS=()
# shellcheck source=/dev/null
source "$dir/run.sh"
step_pattern='^[a-z0-9-]+ (promote|revert) ghcr\.io/mleager/ecom-[a-z0-9-]+ [0-9]+\.[0-9]+\.[0-9]+ sha256:[0-9a-f]{64}$'
if ((${#STEPS[@]})); then
  [[ -z $TARGET_REPOSITORY$CONFIG_KEY$EXPECTED_OUTCOME && $RECOVERY == rollback ]] \
    || fail "$dir/run.sh: STEPS replaces TARGET_*, CONFIG_*, EXPECTED_OUTCOME and RECOVERY"
  for step in "${STEPS[@]}"; do
    [[ $step =~ $step_pattern ]] || fail "$dir/run.sh: '$step' is not NAME promote|revert REPOSITORY VERSION DIGEST"
  done
  kind=steps change="${#STEPS[@]} steps" EXPECTED_OUTCOME=promoted
elif [[ -n $TARGET_REPOSITORY && -z $CONFIG_KEY && $TARGET_REPOSITORY =~ ^ghcr\.io/mleager/ecom-[a-z0-9-]+$
  && $TARGET_VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $TARGET_DIGEST =~ ^sha256:[0-9a-f]{64}$ ]]; then
  kind=image change="${TARGET_REPOSITORY##*/} $TARGET_VERSION"
elif [[ -z $TARGET_REPOSITORY && $CONFIG_KEY =~ ^[a-zA-Z]+$ && $CONFIG_VALUE =~ ^[a-z0-9.-]+$ ]]; then
  kind=config change="config.$CONFIG_KEY: $CONFIG_VALUE"
else
  fail "$dir/run.sh must set TARGET_REPOSITORY, TARGET_VERSION and TARGET_DIGEST, or CONFIG_KEY and CONFIG_VALUE"
fi
[[ $EXPECTED_OUTCOME =~ ^(aborted|promoted)$ ]] || fail "$dir/run.sh must set EXPECTED_OUTCOME to aborted or promoted"
[[ $RECOVERY == rollback || ($RECOVERY == roll-forward && $kind == image && $EXPECTED_OUTCOME == aborted) ]] \
  || fail "$dir/run.sh: RECOVERY is rollback, or roll-forward for an image that is expected to abort"
[[ $RESET_DB == true || $RESET_DB == false ]] || fail "$dir/run.sh: RESET_DB is true or false"
target_variant=${TARGET_REPOSITORY##*/ecom-}

# How long the stable pods are watched after an abort before "contained" is
# checked: four analysis intervals.
CONTAINMENT_SECONDS=${CONTAINMENT_SECONDS:-120}
state=$ROOT/.cache/scenario/$name
run_state=$state
values=deploy/envs/production/values.yaml

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
rollout_json() { lab_kubectl get rollout ecom --namespace ecom --output json </dev/null; }
# The digest the Rollout's pod template runs.
template_digest() { jq -r '[.spec.template.spec.containers[].image | select(startswith("ghcr.io/mleager/ecom-"))][0] | split("@")[1]' <<<"$1"; }
# record KEY VALUE adds a field to state.json.
field() { jq -r ".$1 // empty" "$state/state.json"; }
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

# note_canary records the canary's pod-template hash, when its first pod was
# created and when its first pod became ready (NFR-004 counts from there), and
# prints how many pods it has.
note_canary() {
  local hash pods at
  hash=$(jq -r 'select(.status.currentPodHash != .status.stableRS and .status.abort != true) | .status.currentPodHash // empty' <<<"$1")
  [[ -n $hash ]] || return 0
  [[ $(field canary_hash) == "$hash" ]] || record canary_hash "$hash"
  pods=$(lab_kubectl get pods --namespace ecom --selector "rollouts-pod-template-hash=$hash" --output json </dev/null)
  progress=$(jq -r --argjson n "$(jq .spec.replicas <<<"$1")" '[.items[] | select(.metadata.deletionTimestamp == null)]
    | "the canary has \(length) of \($n) pods, \([.[] | select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))] | length) ready"' <<<"$pods")
  if [[ -z $(field canary_created_at) ]]; then
    at=$(jq -r '[.items[].metadata.creationTimestamp] | sort | first // empty' <<<"$pods")
    [[ -z $at ]] || record canary_created_at "$at"
  fi
  if [[ -z $(field canary_ready_at) ]]; then
    at=$(jq -r '[.items[].status.conditions[]? | select(.type == "Ready" and .status == "True") | .lastTransitionTime] | sort | first // empty' <<<"$pods")
    [[ -z $at ]] || record canary_ready_at "$at"
  fi
}

# reseed runs the catalog seed again, so the lab data the scenario counts on is
# there (8 long descriptions among 42 visible products). It only adds or
# repairs.
reseed() {
  info 'reseeding the catalog'
  rerun_job lab seed 180 || fail 'the seed job did not complete: make rollout is no help here, see kubectl logs job/seed -n lab'
}

# edit_values FILE makes the change in a copy of the production values: for an
# image the same edit as promote-pr.sh (the four image.* lines), for a
# configuration the one config.* line. Nothing else changes.
edit_values() {
  if [[ $kind == config ]]; then
    awk -v key="$CONFIG_KEY" -v value="$CONFIG_VALUE" '
      /^[^ #]/ { in_config = ($0 == "config:") }
      in_config && index($0, "  " key ":") == 1 { $0 = "  " key ": " value; n++ }
      { print }
      END { exit n != 1 }' "$1" >"$1.new" || fail "could not find config.$CONFIG_KEY in $values"
    mv "$1.new" "$1"
    return
  fi
  awk -v repository="$TARGET_REPOSITORY" -v version="$TARGET_VERSION" -v digest="$TARGET_DIGEST" -v variant="$target_variant" '
    /^[^ #]/ { in_image = ($0 == "image:") }
    in_image && /^  repository: / { $0 = "  repository: " repository; n++ }
    in_image && /^  version: / { $0 = "  version: " version; n++ }
    in_image && /^  digest: / { $0 = "  digest: " digest; n++ }
    in_image && /^  variant: / { $0 = "  variant: " variant; n++ }
    { print }
    END { exit n != 4 }' "$1" >"$1.new" || fail "could not find the four image.* lines in $values"
  mv "$1.new" "$1"
}

# stage_local commits the change on top of the deployed commit, in a temporary
# worktree, and makes it the mirror's main. The branch checked out here is not
# touched.
stage_local() {
  local tree=$ROOT/.cache/scenario-worktree commit
  git -C "$ROOT" worktree remove --force "$tree" 2>/dev/null || rm -rf "$tree"
  git -C "$ROOT" worktree add --quiet --detach "$tree" "$base_revision"
  edit_values "$tree/$values"
  git -C "$tree" -c user.name='lab scenario' -c user.email='scenario@lab.invalid' \
    commit --quiet --all --message "scenario $name: $change"
  commit=$(git -C "$tree" rev-parse HEAD)
  mirror_commit "$commit"
  git -C "$ROOT" worktree remove --force "$tree"
  record staged_revision "$commit"
  info "staged ${commit:0:7} on the mirror: $change"
}

# wait_for_template TEST SECONDS waits until the Rollout's pod-template hash is
# (TEST "==") or is no longer (TEST "!=") the stable one.
wait_for_template() {
  local deadline=$((SECONDS + $2))
  while ((SECONDS < deadline)); do
    [[ $(rollout_json | jq -r --arg h "$stable_hash" ".status.currentPodHash $1 \$h") == true ]] && return 0
    sleep 5
  done
  return 1
}

# follow watches the rollout until it aborts, is promoted or pauses, saving the
# canary's logs on the way, and prints the outcome.
follow() {
  local deadline=$((SECONDS + 1200)) rollout outcome='' last='' progress
  while ((SECONDS < deadline)); do
    rollout=$(rollout_json)
    save_canary_logs "$rollout"
    progress=''
    note_canary "$rollout"
    [[ -z $progress || $progress == "$last" ]] || info "$progress"
    last=$progress
    outcome=$(jq -r --arg h "$stable_hash" '
      if .status.abort == true then "aborted"
      elif any(.status.pauseConditions[]?; .reason == "InconclusiveAnalysisRun") then "inconclusive"
      elif .status.phase == "Healthy" and .status.stableRS == .status.currentPodHash and .status.currentPodHash != $h then "promoted"
      else "" end' <<<"$rollout")
    [[ -z $outcome ]] || break
    sleep 5
  done
  printf '%s\n' "${outcome:-timeout}"
}

# github PATH reads the repository from the public API, without a token, as
# evidence.sh does. Unauthenticated calls are limited to 60 an hour.
github() { curl --silent --fail --max-time 20 --header 'Accept: application/vnd.github+json' "https://api.github.com/repos/mleager/CICD-Recovery/$1"; }

# decide_roll_forward asks compat-check whether the rollback target, the stable
# release, works on the live schema. Rolling forward is only right when it
# doesn't. In gitops mode the automatic revert PR is then closed unmerged: its
# merge would deploy the stable release onto a schema it can't read.
decide_roll_forward() {
  local verdict=0 revision branch pr deadline=$((SECONDS + 3600))
  info "compat-check: can ${base_repository##*/} run on the live schema?"
  "$ROOT/scripts/compat-check.sh" "$base_repository@$base_digest" >"$state/compat-check.json" || verdict=$?
  ((verdict != 2)) || fail 'compat-check could not run'
  record compat_checked_at "$(now)"
  if ((verdict == 0)); then
    info 'compat-check says the stable release is compatible: this calls for a rollback, not a roll forward'
    return 1
  fi
  info "compat-check says incompatible: $(jq -r '.reasons | join("; ")' "$state/compat-check.json")"
  [[ $mode == gitops ]] || return 0
  revision=$(lab_kubectl get application ecom --namespace argocd --output jsonpath='{.status.sync.revision}' </dev/null)
  branch=revert/${revision:0:12}
  info "Close the automatic revert PR (branch $branch) without merging it. Checking every 90 s, for up to 60 minutes."
  while ((SECONDS < deadline)); do
    pr=$(github "pulls?state=all&head=mleager:$branch" | jq -c '.[0] // empty') || pr=''
    if [[ -n $pr ]]; then
      [[ -n $(field revert_pr) ]] || { record revert_pr "$(jq -r .number <<<"$pr")"; info "revert PR: $(jq -r .html_url <<<"$pr")"; }
      [[ $(jq -r .merged_at <<<"$pr") == null ]] || fail "revert PR #$(jq -r .number <<<"$pr") was merged: run make lab-reset-db once the lab settles"
      if [[ $(jq -r .state <<<"$pr") == closed ]]; then
        record revert_closed_at "$(jq -r .closed_at <<<"$pr")"
        info "revert PR #$(field revert_pr) is closed, unmerged"
        return 0
      fi
    fi
    sleep 90
  done
  fail "revert PR on $branch was not closed within 60 minutes"
}

# roll_forward is the runbook's operator override: retry the aborted Rollout,
# and at once promote it fully, past the remaining steps and the analysis, which
# would otherwise abort it again on the broken stable pods. It waits until every
# pod runs the new release.
roll_forward() {
  local deadline=$((SECONDS + 600))
  info 'rolling forward: kubectl argo rollouts retry, then promote --full'
  record roll_forward_at "$(now)"
  lab_rollouts --namespace ecom retry rollout ecom </dev/null >/dev/null
  lab_rollouts --namespace ecom promote ecom --full </dev/null >/dev/null
  until [[ $(rollout_json | jq -r --arg h "$stable_hash" --arg d "$TARGET_DIGEST" '.status.phase == "Healthy"
    and .status.stableRS == .status.currentPodHash and .status.currentPodHash != $h
    and any(.spec.template.spec.containers[].image; endswith($d))') == true ]]; do
    ((SECONDS < deadline)) || fail 'the Rollout did not become Healthy on the new release'
    sleep 5
  done
}

# restore_baseline puts the lab back on the release it started with, schema
# included, for the next scenario. Automated sync is off while Git changes, so
# Argo CD never deploys the stable release onto the new schema; lab-reset-db
# then syncs it onto an empty database and turns automated sync back on.
restore_baseline() {
  local automated url deadline=$((SECONDS + 3600))
  automated=$(lab_kubectl get application ecom --namespace argocd --output json </dev/null | jq -c '.spec.syncPolicy.automated // empty')
  [[ -n $automated ]] || fail 'automated sync is off: run make lab-up'
  # shellcheck disable=SC2329 # called by the trap
  restore_sync() {
    lab_kubectl patch application ecom --namespace argocd --type merge \
      --patch "{\"spec\":{\"syncPolicy\":{\"automated\":$automated}}}" >/dev/null </dev/null || true
    printf 'WARNING: the baseline was not restored; the database may be ahead of Git: run make lab-reset-db\n' >&2
  }
  trap restore_sync EXIT
  lab_kubectl patch application ecom --namespace argocd --type merge \
    --patch '{"spec":{"syncPolicy":{"automated":null}}}' >/dev/null </dev/null
  info 'restoring the baseline (not part of the recovery): automated sync is off'
  if [[ $mode == local ]]; then
    mirror_commit "$start_revision"
  else
    url=$(lab_kubectl get application ecom --namespace argocd --output jsonpath='{.spec.source.repoURL}' </dev/null)
    if [[ $(field kind) == steps ]]; then
      info "Open a PR that sets the four image.* lines in $values back to those of ${start_revision:0:7} (ecom-base), approve its ci run and merge it. Waiting up to 60 minutes."
    elif [[ -n $(field revert_pr) ]]; then
      info "Reopen revert PR #$(field revert_pr), approve its ci run and merge it, so GitHub main names ecom-base again. Waiting up to 60 minutes."
    else
      info 'Merge a revert of the promotion, so GitHub main names ecom-base again. Waiting up to 60 minutes.'
    fi
    until GIT_TERMINAL_PROMPT=0 git -C "$ROOT" fetch --quiet "$url" main \
      && git -C "$ROOT" show "FETCH_HEAD:$values" | grep -qx '  repository: ghcr.io/mleager/ecom-base'; do
      ((SECONDS < deadline)) || fail 'GitHub main did not name ecom-base within 60 minutes'
      sleep 30
    done
  fi
  LAB_RESET_AUTOMATED=$automated "$ROOT/scripts/lab-reset-db.sh"
  trap - EXIT
}

# refresh_stable reads the release that runs now, after a promotion.
refresh_stable() {
  base_revision=$(lab_kubectl get application ecom --namespace argocd --output jsonpath='{.status.sync.revision}' </dev/null)
  rollout=$(rollout_json)
  base_digest=$(template_digest "$rollout")
  base_repository=$(jq -r '[.spec.template.spec.containers[].image | select(startswith("ghcr.io/mleager/ecom-"))][0] | split("@")[0] | split(":")[0]' <<<"$rollout")
  stable_hash=$(jq -r .status.stableRS <<<"$rollout")
}

# run_steps stages each step in turn and follows it to its outcome; a step that
# isn't promoted ends the run. Each step has its own state directory, so the
# functions above and evidence.sh work on it as on a single change.
run_steps() {
  local n=0 step_name method id
  rm -rf "$run_state"
  mkdir -p "$run_state"
  jq -n --arg n "$name" --arg m "$mode" --arg r "$base_revision" --arg b "$base_digest" --arg t "$(now)" \
    '{scenario: $n, mode: $m, base_revision: $r, base_digest: $b, kind: "steps", steps: [], started_at: $t}' >"$run_state/state.json"
  info "scenario $name in $mode mode, ${#STEPS[@]} steps; stable runs $base_digest"
  reseed
  for step in "${STEPS[@]}"; do
    n=$((n + 1))
    read -r step_name method TARGET_REPOSITORY TARGET_VERSION TARGET_DIGEST <<<"$step"
    id=$n-$step_name kind=image change="${TARGET_REPOSITORY##*/} $TARGET_VERSION" target_variant=${TARGET_REPOSITORY##*/ecom-}
    [[ $base_digest != "$TARGET_DIGEST" ]] || fail "step $id: the lab already runs $TARGET_DIGEST"
    state=$run_state/$id
    mkdir -p "$state/raw"
    jq -n --arg n "$name" --arg s "$id" --arg rs "$(jq -r .started_at "$run_state/state.json")" --arg m "$mode" \
      --arg r "$base_revision" --arg b "$base_digest" --arg sh "$stable_hash" --arg c "$change" \
      --arg tr "$TARGET_REPOSITORY" --arg tv "$TARGET_VERSION" --arg td "$TARGET_DIGEST" --arg t "$(now)" \
      '{scenario: $n, step: $s, run_started_at: $rs, mode: $m, base_revision: $r, base_digest: $b, stable_hash: $sh,
        kind: "image", change: $c, target_repository: $tr, target_version: $tv, target_digest: $td,
        expected_outcome: "promoted", recovery: "none", started_at: $t}' >"$state/state.json"
    info "step $id: $change"
    if [[ $mode == local ]]; then
      stage_local
    elif [[ $method == promote ]]; then
      info "Run promote on GitHub with repository=${TARGET_REPOSITORY##*/} version=$TARGET_VERSION digest=$TARGET_DIGEST,"
      info 'approve production, approve the PR'\''s ci run, and merge it. Waiting up to 60 minutes.'
    else
      info "Click Revert on the PR that deployed ${base_repository##*/}, approve its ci run and merge it, so ${TARGET_REPOSITORY##*/} $TARGET_VERSION is deployed again. Waiting up to 60 minutes."
    fi
    wait_for_template '!=' "$([[ $mode == local ]] && echo 300 || echo 3600)" || fail "step $id never reached the Rollout"
    record staged_at "$(now)"
    outcome=$(follow)
    record outcome "$outcome"
    record outcome_at "$(now)"
    record abort_message "$(rollout_json | jq -r 'select(.status.abort == true) | .status.message // empty')"
    snapshot outcome
    info "step $id outcome: $outcome (expected promoted)"
    [[ $outcome == promoted ]] || status=1
    if [[ -x $dir/check.sh ]]; then
      "$dir/check.sh" "$id" | tee "$state/check-$id.txt" || status=1
    fi
    record finished_at "$(now)"
    "$ROOT/scripts/evidence.sh" "$name" "$id" || status=1
    jq --arg s "$id" --arg o "$outcome" '.steps += [{step: $s, outcome: $o}]' "$run_state/state.json" >"$run_state/state.tmp"
    mv "$run_state/state.tmp" "$run_state/state.json"
    ((status == 0)) || break
    refresh_stable
  done
  state=$run_state
  record finished_at "$(now)"
}

# --- Preconditions -----------------------------------------------------------
app=$(lab_kubectl get application ecom --namespace argocd --output json </dev/null) || fail 'no lab: run make lab-up first'
mode=gitops
[[ $(jq -r .spec.source.repoURL <<<"$app") != git://git-mirror.* ]] || mode=local
base_revision=$(jq -r .status.sync.revision <<<"$app")
start_revision=$base_revision
[[ $(jq -r '"\(.status.sync.status) \(.status.health.status)"' <<<"$app") == 'Synced Healthy' ]] \
  || fail 'the app is not Synced and Healthy: run make lab-up first'
if [[ $mode == local && $base_revision != "$(git -C "$ROOT" rev-parse HEAD)" ]]; then
  fail "the lab runs ${base_revision:0:7}, not the checked-out commit: run make lab-up first"
fi
rollout=$(rollout_json)
base_digest=$(template_digest "$rollout")
base_repository=$(jq -r '[.spec.template.spec.containers[].image | select(startswith("ghcr.io/mleager/ecom-"))][0] | split("@")[0] | split(":")[0]' <<<"$rollout")
stable_hash=$(jq -r .status.stableRS <<<"$rollout")
[[ $(jq -r '.status.phase' <<<"$rollout") == Healthy ]] || fail 'the Rollout is not Healthy'
if [[ $kind == image ]]; then
  [[ $base_digest != "$TARGET_DIGEST" ]] || fail "the lab already runs $TARGET_DIGEST"
elif [[ $kind == config ]] && deployed=$(git -C "$ROOT" show "$base_revision:$values" 2>/dev/null); then
  ! grep -qxF "  $CONFIG_KEY: $CONFIG_VALUE" <<<"$deployed" || fail "the deployed values already set $change"
fi

status=0
if [[ $kind == steps ]]; then
  run_steps
  [[ $RESET_DB == false ]] || restore_baseline
  ((status == 0)) || fail "scenario $name: a step did not end as expected; see $run_state"
  info "scenario $name passed (${#STEPS[@]} steps promoted)"
  exit 0
fi

rm -rf "$state"
mkdir -p "$state/raw"
jq -n --arg n "$name" --arg m "$mode" --arg r "$base_revision" --arg b "$base_digest" --arg sh "$stable_hash" \
  --arg k "$kind" --arg c "$change" --arg tr "$TARGET_REPOSITORY" --arg tv "$TARGET_VERSION" --arg td "$TARGET_DIGEST" \
  --arg ck "$CONFIG_KEY" --arg cv "$CONFIG_VALUE" --arg e "$EXPECTED_OUTCOME" --arg rc "$RECOVERY" --arg t "$(now)" \
  '{scenario: $n, mode: $m, base_revision: $r, base_digest: $b, stable_hash: $sh, kind: $k, change: $c}
    + if $k == "image" then {target_repository: $tr, target_version: $tv, target_digest: $td} else {config_key: $ck, config_value: $cv} end
    + {expected_outcome: $e, recovery: $rc, started_at: $t}' >"$state/state.json"
info "scenario $name in $mode mode; stable runs $base_digest"

# --- Stage -------------------------------------------------------------------
reseed
if [[ $mode == local ]]; then
  stage_local
elif [[ $kind == image ]]; then
  info "Run promote on GitHub with repository=${TARGET_REPOSITORY##*/} version=$TARGET_VERSION digest=$TARGET_DIGEST,"
  info 'approve production, approve the PR'\''s ci run, and merge it. Waiting up to 60 minutes.'
else
  info "Open a PR that sets $change in $values, let ci pass, and merge it. Waiting up to 60 minutes."
fi
wait_for_template '!=' "$([[ $mode == local ]] && echo 300 || echo 3600)" \
  || fail 'the change never reached the Rollout'
record staged_at "$(now)"

# --- Outcome -----------------------------------------------------------------
outcome=$(follow)
record outcome "$outcome"
record outcome_at "$(now)"
record abort_message "$(rollout_json | jq -r 'select(.status.abort == true) | .status.message // empty')"
snapshot outcome
info "outcome: $outcome (expected $EXPECTED_OUTCOME)"
[[ $outcome == "$EXPECTED_OUTCOME" ]] || status=1
if [[ $outcome == aborted ]]; then
  info "watching the stable pods for $CONTAINMENT_SECONDS s"
  sleep "$CONTAINMENT_SECONDS"
  if [[ $RECOVERY == roll-forward ]] && ! decide_roll_forward; then
    status=1 RECOVERY=rollback
    record recovery rollback
  fi
fi
record contained_at "$(now)"
if [[ -x $dir/check.sh ]]; then
  "$dir/check.sh" contained | tee "$state/check-contained.txt" || status=1
fi

# --- Recover -----------------------------------------------------------------
if [[ $outcome != promoted && $RECOVERY == roll-forward ]]; then
  roll_forward
  record recovered_at "$(now)"
  info "watching the new release for $CONTAINMENT_SECONDS s"
  sleep "$CONTAINMENT_SECONDS"
  snapshot recovered
  if [[ -x $dir/check.sh ]]; then
    "$dir/check.sh" recovered | tee "$state/check-recovered.txt" || status=1
  fi
elif [[ $outcome != promoted ]]; then
  if [[ $mode == local ]]; then
    info "recovering: the mirror's main goes back to ${base_revision:0:7}"
    mirror_commit "$base_revision"
    wait_for_app "$base_revision" 900
  else
    if [[ $(lab_kubectl get configmap argocd-notifications-cm --namespace argocd --output json </dev/null | jq '.data // {} | has("subscriptions")') == true ]]; then
      info 'The deployment-events workflow opens a revert PR after the failure status: approve its ci run and merge it. Waiting up to 60 minutes.'
    else
      info 'Recover with a revert PR of the merged change, and merge it. Waiting up to 60 minutes.'
    fi
    wait_for_template '==' 3600 || fail 'the revert never reached the Rollout'
  fi
  # Healthy on the stable pod template again.
  deadline=$((SECONDS + 600))
  until [[ $(rollout_json | jq -r --arg h "$stable_hash" '.status.phase == "Healthy" and .status.stableRS == $h
    and .status.currentPodHash == $h') == true ]]; do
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
[[ $RESET_DB == false ]] || restore_baseline
((status == 0)) || fail "scenario $name: the expected outcome did not happen; see $state"
info "scenario $name passed ($outcome)"
