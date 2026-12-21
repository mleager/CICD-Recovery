#!/usr/bin/env bash
# Creates the lab. Safe to run again: an existing cluster is kept.
#
# LAB_MODE=local (the default) deploys the commit that is checked out here, from a
# Git mirror in the cluster. LAB_MODE=gitops deploys main from GitHub.
#
# GITHUB_STATUS_TOKEN (gitops mode, optional) turns on deployment statuses
# (ADR-0010, SEC-009): a fine-grained token for this repository with Commit
# statuses: Read and write only. It is stored once in argocd-notifications-secret;
# later runs without it keep the stored one.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$ROOT/scripts/lib/platform.sh"
load_versions

LAB_MODE=${LAB_MODE:-local}
[[ $LAB_MODE == local || $LAB_MODE == gitops ]] || fail "LAB_MODE must be local or gitops, not $LAB_MODE"

check_prerequisites() {
  local tool
  for tool in docker git jq curl openssl; do
    command -v "$tool" >/dev/null || fail "$tool is required"
  done
  docker info >/dev/null 2>&1 || fail 'Docker is not running, or this user cannot use it'
  require_kind
  # With too few, kube-proxy stops with "too many open files" and the cluster
  # loses its network.
  if (($(sysctl -n fs.inotify.max_user_instances) < 512 || $(sysctl -n fs.inotify.max_user_watches) < 524288)); then
    fail 'the file-watcher limits are too low for a 3-node cluster. Run make lab-limits (again after every reboot), then make lab-up'
  fi
}

create_cluster() {
  local nodes
  nodes=$(lab_nodes)
  if [[ -z $nodes ]]; then
    info "creating the cluster $LAB_CLUSTER"
    mkdir -p "$(dirname "$LAB_KUBECONFIG")"
    kind create cluster --config "$ROOT/lab/kind.yaml" --name "$LAB_CLUSTER" --image "$KIND_NODE_IMAGE" \
      --kubeconfig "$LAB_KUBECONFIG" --wait 180s >&2
  else
    [[ $(xargs docker inspect -f '{{.State.Status}}' <<<"$nodes" | sort -u) == running ]] || fail "the cluster exists but a node is stopped; run make lab-down, then make lab-up"
    [[ $(xargs docker inspect -f '{{.Config.Image}}' <<<"$nodes" | sort -u) == "$KIND_NODE_IMAGE" ]] \
      || fail 'the cluster runs another node image than versions.env; run make lab-down, then make lab-up'
    info "the cluster $LAB_CLUSTER already exists"
    kind export kubeconfig --name "$LAB_CLUSTER" --kubeconfig "$LAB_KUBECONFIG" 2>/dev/null
  fi
  chmod 600 "$LAB_KUBECONFIG"
  lab_kubectl wait --for=condition=Ready nodes --all --timeout=180s >&2
}

# pause_statuses stops deployment statuses until the app is healthy again. The
# platform upgrades and a mode switch can leave the app Degraded for a moment,
# and on-health-degraded then reports it as a failed deploy of the last synced
# commit: on 2026-12-21 that opened a revert PR (closed unmerged). Without its
# subscriptions the notifications controller sends nothing; enable_statuses
# applies them again.
pause_statuses() {
  [[ -n $(lab_kubectl get configmap argocd-notifications-cm --namespace argocd --ignore-not-found --output json </dev/null \
    | jq -r '.data.subscriptions // empty') ]] || return 0
  lab_kubectl patch configmap argocd-notifications-cm --namespace argocd --type json \
    --patch '[{"op":"remove","path":"/data/subscriptions"}]' >/dev/null </dev/null
  sleep 5 # the controller reads the ConfigMap through a watch
  info 'deployment statuses are paused until the app is healthy'
  trap "printf 'WARNING: deployment statuses are still paused: run LAB_MODE=gitops make lab-up\n' >&2" EXIT
}

# create_secret NAMESPACE NAME FILTER creates a Secret, unless it exists. FILTER
# is a jq expression for its values, where $random is a list of random strings.
# The values go through pipes, never through arguments or files.
create_secret() {
  if [[ -n $(lab_kubectl get secret "$2" --namespace "$1" --ignore-not-found --output name </dev/null) ]]; then
    return
  fi
  for _ in 1 2 3; do openssl rand -hex 32; done \
    | jq --raw-input --null-input --arg ns "$1" --arg name "$2" '
        def database_url($user; $password):
          "postgresql://\($user):\($password)@postgres.ecom.svc:5432/ecom?sslmode=verify-full&sslrootcert=/etc/ecom/ca/ca.crt";
        [inputs] as $random
        | {apiVersion: "v1", kind: "Secret", metadata: {namespace: $ns, name: $name}, stringData: ('"$3"')}' \
    | lab_kubectl create -f - >/dev/null
}

# In single quotes: $random belongs to jq.
# shellcheck disable=SC2016
create_secrets() {
  create_secret monitoring grafana-admin '{username: "admin", password: $random[0]}'
  create_secret ecom postgres-admin '{password: $random[0]}'
  create_secret ecom ecom-db '{
    "app-password": $random[0], "app-url": database_url("ecom_app"; $random[0]),
    "migrator-password": $random[1], "migrator-url": database_url("ecom_migrator"; $random[1])}'
  create_secret ecom ecom-app '{
    "jwt-secret-base64": ($random[0] | @base64), "smtp-username": "ecom", "smtp-password": $random[1]}'
  create_secret lab seed-admin '{email: "operator@example.test", password: $random[0]}'
  # The seed Job makes its user an administrator as ecom_migrator.
  lab_kubectl get secret ecom-db --namespace ecom --output json </dev/null \
    | jq '{apiVersion: "v1", kind: "Secret", metadata: {namespace: "lab", name: "seed-db"},
        data: {"migrator-password": .data["migrator-password"]}}' \
    | lab_kubectl apply -f - >/dev/null
}

install_release() {
  local started=$SECONDS chart
  info "installing $1"
  platform_release "$1"
  chart=$release_chart
  [[ $chart == */* ]] || chart=$(fetch_chart "$chart")
  lab_helm upgrade --install "$1" "$chart" "${release_values[@]}" \
    --create-namespace --wait --wait-for-jobs --timeout 10m >/dev/null </dev/null \
    || { show_unready "$release_namespace"; fail "$1 did not become ready"; }
  info "$1 is ready ($((SECONDS - started)) s)"
}

show_unready() {
  lab_kubectl get pods --namespace "$1" --output wide >&2 </dev/null || true
  lab_kubectl get certificates --namespace "$1" >&2 </dev/null 2>&1 || true
  lab_kubectl get events --namespace "$1" --field-selector type=Warning --sort-by .lastTimestamp </dev/null 2>/dev/null | tail -n 15 >&2 || true
  lab_kubectl get jobs --namespace "$1" --output json </dev/null | jq --raw-output '.items[] | select(.status.failed) | .metadata.name' \
    | while IFS= read -r job; do
      info "the last log lines of the failed job $job:"
      lab_kubectl logs "job/$job" --namespace "$1" --all-containers --ignore-errors --tail=3 >&2 </dev/null || true
    done
}

install_ca() {
  local namespace
  lab_kubectl apply -f lab/platform/lab-ca.yaml >/dev/null </dev/null
  if ! lab_kubectl wait --for=condition=Ready certificate/lab-ca certificate/lab-untrusted-ca --namespace cert-manager --timeout=120s >/dev/null </dev/null \
    || ! lab_kubectl wait --for=condition=Ready clusterissuer/lab-ca --timeout=60s >/dev/null </dev/null; then
    lab_kubectl describe certificate/lab-ca certificate/lab-untrusted-ca --namespace cert-manager >&2 </dev/null || true
    fail 'the lab CA did not become ready'
  fi
  # Clients verify with the certificate only; the key stays in cert-manager.
  for namespace in ecom lab; do
    lab_kubectl get secret lab-ca --namespace cert-manager --output json </dev/null \
      | jq --arg ns "$namespace" '{apiVersion: "v1", kind: "ConfigMap",
          metadata: {name: "lab-ca-bundle", namespace: $ns}, data: {"ca.crt": (.data["tls.crt"] | @base64d)}}' \
      | lab_kubectl apply -f - >/dev/null
  done
  # The failing-health scenario's wrong CA: a valid certificate the database
  # wasn't issued by.
  lab_kubectl get secret lab-untrusted-ca --namespace cert-manager --output json </dev/null \
    | jq '{apiVersion: "v1", kind: "ConfigMap",
        metadata: {name: "lab-untrusted-ca", namespace: "ecom"}, data: {"ca.crt": (.data["tls.crt"] | @base64d)}}' \
    | lab_kubectl apply -f - >/dev/null
  info 'the lab CA is ready'
}

# install_notifications stores the token for deployment statuses (ADR-0010),
# which are only sent in gitops mode: local-mode commits exist only in the mirror.
# The token goes through pipes, never through arguments, and is never printed.
install_notifications() {
  local secret=argocd-notifications-secret code
  if [[ -n ${GITHUB_STATUS_TOKEN:-} ]]; then
    [[ $LAB_MODE == gitops ]] || fail 'GITHUB_STATUS_TOKEN is only used in gitops mode: LAB_MODE=gitops make lab-up'
    code=$(curl --silent --output /dev/null --write-out '%{http_code}' --max-time 20 --header @- \
      https://api.github.com/repos/mleager/CICD-Recovery <<<"Authorization: Bearer $GITHUB_STATUS_TOKEN") || code=000
    [[ $code == 200 ]] || fail "GitHub refused GITHUB_STATUS_TOKEN (HTTP $code): see ROLLBACK_PLAN.md, Status token"
    printf '%s' "$GITHUB_STATUS_TOKEN" \
      | jq --raw-input --slurp '{apiVersion: "v1", kind: "Secret", metadata: {namespace: "argocd", name: "argocd-notifications-secret"},
          stringData: {"github-token": .}}' \
      | lab_kubectl apply -f - >/dev/null
  elif [[ -z $(lab_kubectl get secret "$secret" --namespace argocd --ignore-not-found --output name </dev/null) ]]; then
    lab_kubectl create secret generic "$secret" --namespace argocd --dry-run=client --output yaml </dev/null \
      | lab_kubectl apply -f - >/dev/null
  fi
}

# enable_statuses applies the subscriptions once the app is healthy: only in
# gitops mode, with a stored token.
enable_statuses() {
  local stored
  stored=$(lab_kubectl get secret argocd-notifications-secret --namespace argocd --output json </dev/null \
    | jq 'has("data") and (.data | has("github-token"))')
  if [[ $LAB_MODE == gitops && $stored == true ]]; then
    lab_kubectl apply -f deploy/argocd/notifications.yaml >/dev/null </dev/null
    info 'deployment statuses are on: Argo CD posts deploy/production to GitHub'
  else
    # An empty ConfigMap: the controller runs, with nothing to send.
    lab_kubectl create configmap argocd-notifications-cm --namespace argocd --dry-run=client --output yaml </dev/null \
      | lab_kubectl apply -f - >/dev/null
    [[ $LAB_MODE == local ]] || info 'deployment statuses are off: set GITHUB_STATUS_TOKEN to turn them on (ADR-0010)'
  fi
}

install_platform() {
  local release
  lab_kubectl apply -f lab/platform/namespaces.yaml >/dev/null </dev/null
  create_secrets
  for release in "${PLATFORM_RELEASES[@]}"; do
    install_release "$release"
    [[ $release != cert-manager ]] || install_ca
    [[ $release != argo-cd ]] || install_notifications
  done
  # Grafana's sidecar loads every ConfigMap with this label.
  lab_kubectl create configmap lab-dashboards --namespace monitoring --from-file=lab/dashboards \
    --dry-run=client --output yaml </dev/null \
    | lab_kubectl label --local --filename - grafana_dashboard=1 --output yaml \
    | lab_kubectl apply --filename - >/dev/null
}

# deploy_app has Argo CD deploy the store, and waits until it runs.
deploy_app() {
  local revision url=git://git-mirror.argocd.svc/lab.git started=$SECONDS
  if [[ $LAB_MODE == local ]]; then
    install_release git-mirror
    revision=$(git -C "$ROOT" rev-parse HEAD)
    mirror_commit "$revision"
    [[ -z $(git -C "$ROOT" status --porcelain -- deploy/charts/ecom deploy/envs) ]] \
      || info 'WARNING: uncommitted changes to the ecom chart or its values are not deployed'
    run_tool "$YQ_IMAGE" "(select(.kind == \"AppProject\").spec.sourceRepos[0], select(.kind == \"Application\").spec.source.repoURL) = \"$url\"" \
      deploy/argocd/application.yaml </dev/null | lab_kubectl apply -f - >/dev/null
    info "deploying commit ${revision:0:7} through Argo CD"
  else
    url=$(sed -n 's/^ *repoURL: //p' deploy/argocd/application.yaml)
    revision=$(GIT_TERMINAL_PROMPT=0 git ls-remote "$url" refs/heads/main | cut -f1) || true
    [[ $revision =~ ^[0-9a-f]{40}$ ]] || fail "could not read main from $url"
    lab_kubectl apply -f deploy/argocd/application.yaml >/dev/null </dev/null
    info "deploying main (${revision:0:7}) from GitHub through Argo CD"
  fi
  # A release takes about 10 minutes through the canary steps (RELEASE_STRATEGY.md).
  wait_for_app "$revision" 900
  info "the app is healthy ($((SECONDS - started)) s)"
}

check_prerequisites
create_cluster
pause_statuses
install_platform
install_release lab-data
deploy_app
enable_statuses
trap - EXIT
install_release lab-traffic
info "the lab is up ($SECONDS s): https://localhost:8443. To use kubectl in this terminal:"
printf 'export KUBECONFIG=%q\n' "$LAB_KUBECONFIG"
