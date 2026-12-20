#!/usr/bin/env bash
# lab-reset-db.sh puts the lab's database back to the baseline release
# (ROLLBACK_PLAN.md, Lab database reset). Lab housekeeping between scenarios,
# never a recovery step: it deletes every row, including orders and accounts.
#
#  1. Git must already name the baseline (ecom-base): the mirror's main in local
#     mode, GitHub main in gitops mode. The reset deploys what Git says.
#  2. Deployment statuses (gitops mode) are paused: the app is unhealthy while
#     it is stopped, and a failure status would open an automatic revert PR.
#     Argo CD's automated sync is turned off, and the ecom Rollout deleted.
#  3. The ecom database is dropped and created again; db-bootstrap runs again.
#  4. Argo CD syncs the same revision: the PreSync Job migrates the empty
#     database, and a new Rollout starts at full size (no canary without a
#     previous release). Automated sync is turned back on, even after a failure.
#     Statuses resume only after a success; after a failure, make lab-up
#     turns them back on.
#  5. The catalog is seeded again and the traffic pods restart, because their
#     guest sessions were in the dropped database.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions
require_kind

values=deploy/envs/production/values.yaml
started=$SECONDS
mode=$(lab_mode)
url=$(lab_kubectl get application ecom --namespace argocd --output jsonpath='{.spec.source.repoURL}' </dev/null)

# --- 1. What Git deploys -------------------------------------------------------
if [[ $mode == local ]]; then
  revision=$(lab_kubectl exec --namespace argocd git-mirror-0 -- git --git-dir=/srv/git/lab.git rev-parse main </dev/null)
  wanted=$(lab_kubectl exec --namespace argocd git-mirror-0 -- git --git-dir=/srv/git/lab.git show "main:$values" </dev/null)
else
  GIT_TERMINAL_PROMPT=0 git -C "$ROOT" fetch --quiet "$url" main || fail "could not read main from $url"
  revision=$(git -C "$ROOT" rev-parse FETCH_HEAD)
  wanted=$(git -C "$ROOT" show "FETCH_HEAD:$values")
fi
repository=$(sed -n 's/^  repository: //p' <<<"$wanted")
version=$(sed -n 's/^  version: //p' <<<"$wanted")
if [[ $repository != ghcr.io/mleager/ecom-base ]]; then
  if [[ $mode == local ]]; then
    fail "the lab deploys ${repository##*/} $version, not ecom-base: run make lab-up from a commit that names ecom-base"
  fi
  fail "GitHub main names ${repository##*/} $version, not ecom-base: merge a revert to the baseline first"
fi
info "resetting the database to ecom-base $version (${revision:0:7}, $mode mode)"

# --- 2. Stop Argo CD and the app ------------------------------------------------
# Without its subscriptions the notifications controller sends nothing. The
# 2026-12-19 test reset, with them on, posted a failure on the deployed commit
# and the deployment-events workflow opened a revert PR (closed unmerged).
subscriptions=$(lab_kubectl get configmap argocd-notifications-cm --namespace argocd --output json </dev/null 2>/dev/null \
  | jq -r '.data.subscriptions // empty') || subscriptions=''
if [[ -n $subscriptions ]]; then
  lab_kubectl patch configmap argocd-notifications-cm --namespace argocd --type json \
    --patch '[{"op":"remove","path":"/data/subscriptions"}]' >/dev/null </dev/null
  sleep 5 # the controller reads the ConfigMap through a watch
  info 'deployment statuses are paused'
fi
# scenario.sh turns automated sync off before Git changes, and passes the
# setting to restore in LAB_RESET_AUTOMATED.
automated=${LAB_RESET_AUTOMATED:-$(lab_kubectl get application ecom --namespace argocd --output json </dev/null | jq --compact-output '.spec.syncPolicy.automated // empty')}
[[ -n $automated ]] || fail 'automated sync is already off: was an earlier reset interrupted? Run make lab-up to restore it'
restore_sync() {
  lab_kubectl patch application ecom --namespace argocd --type merge \
    --patch "{\"spec\":{\"syncPolicy\":{\"automated\":$automated}}}" >/dev/null </dev/null \
    || printf 'WARNING: could not turn automated sync back on: run make lab-up\n' >&2
}
# shellcheck disable=SC2329 # called by the trap
on_failure() {
  restore_sync
  [[ -z $subscriptions ]] || printf 'WARNING: deployment statuses are still paused: run LAB_MODE=gitops make lab-up once the app is healthy\n' >&2
}
trap on_failure EXIT
lab_kubectl patch application ecom --namespace argocd --type merge \
  --patch '{"spec":{"syncPolicy":{"automated":null}}}' >/dev/null </dev/null
# Wait for a sync in progress to finish, so it can't recreate the Rollout.
for _ in $(seq 60); do
  [[ $(lab_kubectl get application ecom --namespace argocd --output jsonpath='{.status.operationState.phase}' </dev/null) != Running ]] && break
  sleep 2
done
lab_kubectl delete rollout ecom --namespace ecom --ignore-not-found --wait=true >/dev/null </dev/null
lab_kubectl wait pod --namespace ecom --selector app.kubernetes.io/name=ecom,app.kubernetes.io/component=api \
  --for=delete --timeout=120s >/dev/null </dev/null || fail 'the ecom pods did not stop'
info 'automated sync is off and the app is stopped'

# --- 3. A new, empty database ----------------------------------------------------
# Inside the pod, as the postgres system user: no password is handled.
lab_kubectl exec --namespace ecom postgres-0 -- psql --username=postgres --dbname=postgres --quiet \
  --set=ON_ERROR_STOP=1 --command='DROP DATABASE IF EXISTS ecom WITH (FORCE)' --command='CREATE DATABASE ecom' \
  >/dev/null </dev/null || fail 'could not recreate the ecom database'
rerun_job ecom db-bootstrap 120 || fail 'db-bootstrap did not complete: see kubectl logs job/db-bootstrap -n ecom'
info 'the ecom database is empty, with its roles and grants'

# --- 4. Deploy the baseline again --------------------------------------------------
lab_kubectl patch application ecom --namespace argocd --type merge --patch "{\"operation\":{
  \"initiatedBy\":{\"username\":\"lab-reset-db\"},
  \"sync\":{\"revision\":\"$revision\",\"prune\":true,\"syncOptions\":[\"ServerSideApply=true\"]}}}" >/dev/null </dev/null
wait_for_app "$revision" 600
restore_sync
trap - EXIT
if [[ -n $subscriptions ]]; then
  lab_kubectl patch configmap argocd-notifications-cm --namespace argocd --type merge \
    --patch "$(jq -cn --arg s "$subscriptions" '{data: {subscriptions: $s}}')" >/dev/null </dev/null
  info 'deployment statuses resumed'
fi
schema=$(lab_kubectl exec --namespace ecom postgres-0 -- psql --username=postgres --dbname=ecom --tuples-only --no-align \
  --command='SELECT max(version_id) FROM goose_db_version WHERE is_applied' </dev/null)
info "ecom-base $version is running on schema $schema; automated sync is on"

# --- 5. Data and traffic ---------------------------------------------------------------
info 'seeding the catalog'
rerun_job lab seed 180 || fail 'the seed job did not complete: see kubectl logs job/seed -n lab'
lab_kubectl rollout restart deployment/traffic --namespace lab >/dev/null </dev/null
lab_kubectl rollout status deployment/traffic --namespace lab --timeout=180s >/dev/null </dev/null \
  || fail 'the traffic pods did not restart'
info "the database is reset ($((SECONDS - started)) s)"
