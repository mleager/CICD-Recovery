# Shared helpers. Source from scripts in this repository.
# shellcheck shell=bash

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
export ROOT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*" >&2; }

# load_versions exports every KEY=value line of versions.env.
load_versions() {
  local line
  while IFS= read -r line; do
    [[ $line =~ ^[A-Z0-9_]+= ]] || continue
    export "${line?}"
  done < "$ROOT/versions.env"
}

# run_tool IMAGE ARGS... runs a pinned tool image over the repository, read-only.
run_tool() {
  local image=$1
  shift
  docker run --rm --quiet --interactive --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$ROOT:/repo:ro" -w /repo "$image" "$@"
}

# The lab's own kubeconfig; ~/.kube/config is never used.
LAB_KUBECONFIG=${LAB_KUBECONFIG:-$ROOT/.cache/kubeconfig}

LAB_CLUSTER=ecom-lab

# lab_nodes lists the cluster's node containers.
lab_nodes() {
  docker ps --all --filter "label=io.x-k8s.kind.cluster=$LAB_CLUSTER" --format '{{.Names}}' | sort
}

# run_lab_tool IMAGE ARGS... runs a pinned tool image against the lab cluster.
# Host network, because the API server listens on 127.0.0.1. The repository is
# mounted read-only.
run_lab_tool() {
  local image=$1 options=(--interactive)
  shift
  [[ -f $LAB_KUBECONFIG ]] || fail "no lab cluster: $LAB_KUBECONFIG is missing"
  [[ ! -t 0 || ! -t 1 ]] || options+=(--tty)
  docker run --rm --quiet --init "${options[@]}" --network host --user "$(id -u):$(id -g)" \
    -e HOME=/tmp -e KUBECONFIG=/kubeconfig -v "$LAB_KUBECONFIG:/kubeconfig:ro" \
    -v "$ROOT:/repo:ro" -w /repo "$image" "$@"
}
lab_kubectl() { run_lab_tool "$KUBECTL_IMAGE" "$@"; }
lab_helm() { run_lab_tool "$HELM_IMAGE" "$@"; }
lab_rollouts() { run_lab_tool "$ROLLOUTS_PLUGIN_IMAGE" "$@"; }

# require_kind checks the one tool that is installed locally.
require_kind() {
  local found
  command -v kind >/dev/null || fail "kind $KIND_VERSION is required (docs/TECHNICAL_DESIGN.md, Tools)"
  found=v$(kind version -q)
  [[ $found == "$KIND_VERSION" ]] || fail "kind $KIND_VERSION is required, found $found"
}

# fetch_chart NAME downloads the chart pinned as NAME_CHART, checks its checksum
# and prints its path inside the repository, which is also its path for lab_helm.
fetch_chart() {
  local url_key=$1_CHART sum_key=$1_CHART_SHA256 url sum path
  url=${!url_key:?} sum=${!sum_key:?}
  path=.cache/charts/${url##*/}
  if ! sha256sum --check --status <<<"$sum  $ROOT/$path" 2>/dev/null; then
    mkdir -p "$ROOT/.cache/charts"
    curl -fsSL --retry 3 --max-time 120 -o "$ROOT/$path.tmp" "$url" || fail "could not download $url"
    sha256sum --check --status <<<"$sum  $ROOT/$path.tmp" || { rm -f "$ROOT/$path.tmp"; fail "wrong checksum: $url"; }
    mv "$ROOT/$path.tmp" "$ROOT/$path"
  fi
  printf '%s\n' "$path"
}
