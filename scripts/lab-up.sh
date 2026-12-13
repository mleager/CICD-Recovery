#!/usr/bin/env bash
# Creates the lab. Safe to run again: an existing cluster is kept.
# Later milestone 3 tasks add the platform, the data services and the app.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

check_prerequisites() {
  local tool
  for tool in docker jq curl; do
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

check_prerequisites
create_cluster
info 'the lab is up. To use kubectl in this terminal:'
printf 'export KUBECONFIG=%q\n' "$LAB_KUBECONFIG"
