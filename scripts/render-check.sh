#!/usr/bin/env bash
# Renders this repository's charts and checks every manifest against the schemas
# of Kubernetes and of the pinned CRDs (FR-013).
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$ROOT/scripts/lib/render.sh"
load_versions

render_all
crd_schemas

files=()
for name in "${OWN_CHARTS[@]}" "${MANIFESTS[@]}"; do
  name=$(basename "$name" .yaml)
  # kubeconform reads one document per file, or a List.
  jq '{apiVersion: "v1", kind: "List", items: .}' "$ROOT/$RENDERED/$name.json" > "$ROOT/$RENDERED/$name.list.json"
  files+=("$RENDERED/$name.list.json")
done

# The downloaded Kubernetes schemas are cached; the rest of the repository is read-only.
mkdir -p "$ROOT/.cache/kubernetes-schemas"
docker run --rm --quiet --user "$(id -u):$(id -g)" -v "$ROOT:/repo:ro" \
  -v "$ROOT/.cache/kubernetes-schemas:/schemas" -w /repo "$KUBECONFORM_IMAGE" \
  -strict -summary -cache /schemas -kubernetes-version "$KUBERNETES_VERSION" \
  -schema-location "$KUBERNETES_SCHEMAS/{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}.json" \
  -schema-location "$CRD_SCHEMAS/{{.Group}}_{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
  "${files[@]}" || fail 'a manifest does not match its schema'
info 'render passed'
