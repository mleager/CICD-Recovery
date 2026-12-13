#!/usr/bin/env bash
# Deletes the lab, then checks that nothing is left in Docker (NFR-007).
# Cached images and charts are kept, so the next lab-up is fast.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions
require_kind

volumes=()
while IFS= read -r node; do
  [[ -n $node ]] || continue
  mapfile -t -O "${#volumes[@]}" volumes < <(docker inspect -f '{{range .Mounts}}{{if eq .Type "volume"}}{{println .Name}}{{end}}{{end}}' "$node" | sed '/^$/d')
done < <(lab_nodes)

kind delete cluster --name "$LAB_CLUSTER" --kubeconfig "$LAB_KUBECONFIG" >&2
rm -f "$LAB_KUBECONFIG"

# kind keeps its network. Another kind cluster may be using it.
if network=$(docker network inspect kind -f '{{len .Containers}}' 2>/dev/null) && [[ $network == 0 ]] \
  && [[ -z $(docker ps --all --quiet --filter label=io.x-k8s.kind.cluster) ]]; then
  docker network rm kind >/dev/null
fi

[[ -z $(lab_nodes) ]] || fail 'a cluster container is still there'
for volume in "${volumes[@]}"; do
  ! docker volume inspect "$volume" >/dev/null 2>&1 || fail "a cluster volume is still there: $volume"
done
if docker network inspect kind >/dev/null 2>&1; then
  info 'kept the kind network: another kind cluster uses it'
fi
info 'the lab is gone'
