#!/usr/bin/env bash
# Creates the lab. Safe to run again: an existing cluster is kept.
# Later milestone 3 tasks add the data services and the app.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$ROOT/scripts/lib/platform.sh"
load_versions

check_prerequisites() {
  local tool
  for tool in docker jq curl openssl; do
    command -v "$tool" >/dev/null || fail "$tool is required"
  done
  docker info >/dev/null 2>&1 || fail 'Docker is not running, or this user cannot use it'
  require_kind
  # Too few of these show up later as "too many open files" in random pods.
  if (($(sysctl -n fs.inotify.max_user_instances) < 512 || $(sysctl -n fs.inotify.max_user_watches) < 524288)); then
    info 'WARNING: the file-watcher limits are low for a 3-node cluster. Run make lab-limits to raise them until the next reboot'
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

# random_secret NAMESPACE NAME KEY [USERNAME] creates a Secret with one random
# value, unless it exists. The value goes through pipes, never an argument.
random_secret() {
  if [[ -n $(lab_kubectl get secret "$2" --namespace "$1" --ignore-not-found --output name </dev/null) ]]; then
    return
  fi
  openssl rand -hex 24 | tr -d '\n' | jq --raw-input --arg ns "$1" --arg name "$2" --arg key "$3" --arg user "${4:-}" '
    {apiVersion: "v1", kind: "Secret", metadata: {namespace: $ns, name: $name},
     stringData: ({($key): .} + if $user == "" then {} else {username: $user} end)}' \
    | lab_kubectl create -f - >/dev/null
}

install_release() {
  local started=$SECONDS
  info "installing $1"
  platform_release "$1"
  lab_helm upgrade --install "$1" "$(fetch_chart "$release_chart")" "${release_values[@]}" \
    --create-namespace --wait --wait-for-jobs --timeout 10m >/dev/null </dev/null \
    || { show_unready "$release_namespace"; fail "$1 did not become ready"; }
  info "$1 is ready ($((SECONDS - started)) s)"
}

show_unready() {
  lab_kubectl get pods --namespace "$1" --output wide >&2 </dev/null || true
  lab_kubectl get events --namespace "$1" --field-selector type=Warning --sort-by .lastTimestamp </dev/null 2>/dev/null | tail -n 15 >&2 || true
}

install_ca() {
  local namespace
  lab_kubectl apply -f lab/platform/lab-ca.yaml >/dev/null </dev/null
  if ! lab_kubectl wait --for=condition=Ready certificate/lab-ca --namespace cert-manager --timeout=120s >/dev/null </dev/null \
    || ! lab_kubectl wait --for=condition=Ready clusterissuer/lab-ca --timeout=60s >/dev/null </dev/null; then
    lab_kubectl describe certificate/lab-ca --namespace cert-manager >&2 </dev/null || true
    fail 'the lab CA did not become ready'
  fi
  # Clients verify with the certificate only; the key stays in cert-manager.
  for namespace in ecom lab; do
    lab_kubectl get secret lab-ca --namespace cert-manager --output json </dev/null \
      | jq --arg ns "$namespace" '{apiVersion: "v1", kind: "ConfigMap",
          metadata: {name: "lab-ca-bundle", namespace: $ns}, data: {"ca.crt": (.data["tls.crt"] | @base64d)}}' \
      | lab_kubectl apply -f - >/dev/null
  done
  info 'the lab CA is ready'
}

install_platform() {
  local release
  lab_kubectl apply -f lab/platform/namespaces.yaml >/dev/null </dev/null
  random_secret monitoring grafana-admin password admin
  for release in "${PLATFORM_RELEASES[@]}"; do
    install_release "$release"
    [[ $release != cert-manager ]] || install_ca
  done
}

check_prerequisites
create_cluster
install_platform
info "the lab is up ($SECONDS s). To use kubectl in this terminal:"
printf 'export KUBECONFIG=%q\n' "$LAB_KUBECONFIG"
