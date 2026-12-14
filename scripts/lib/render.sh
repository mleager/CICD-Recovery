# Renders what the lab installs, for the render and policy checks. Sourced after
# common.sh; call load_versions before using it.
# shellcheck shell=bash

# shellcheck source=platform.sh
source "$ROOT/scripts/lib/platform.sh"

RENDERED=.cache/render
CRD_SCHEMAS=.cache/crd-schemas
OWN_CHARTS=(ecom lab-data git-mirror lab-traffic)
MANIFESTS=(lab/platform/namespaces.yaml lab/platform/lab-ca.yaml deploy/argocd/application.yaml
  deploy/argocd/notifications.yaml)

# chart_args NAME sets chart_path and chart_options for helm lint and template.
chart_args() {
  if [[ $1 == ecom ]]; then
    chart_path=deploy/charts/ecom
    chart_options=(--namespace ecom --values deploy/envs/production/values.yaml)
  else
    platform_release "$1"
    chart_path=$release_chart
    [[ $chart_path == */* ]] || chart_path=$(fetch_chart "$chart_path")
    chart_options=("${release_values[@]}")
  fi
}

# render_all writes every chart, with the settings the lab uses, and the lab's
# plain manifests to .cache/render, as one JSON list each.
render_all() {
  local name file
  rm -rf "${ROOT:?}/$RENDERED"
  mkdir -p "$ROOT/$RENDERED"
  for name in "${OWN_CHARTS[@]}" "${PLATFORM_RELEASES[@]}"; do
    chart_args "$name"
    run_tool "$HELM_IMAGE" template "$name" "$chart_path" "${chart_options[@]}" --include-crds \
      --kube-version "$KUBERNETES_VERSION" --api-versions monitoring.coreos.com/v1 </dev/null | to_json "$name"
  done
  for file in "${MANIFESTS[@]}"; do
    to_json "$(basename "$file" .yaml)" < "$ROOT/$file"
  done
}

to_json() {
  run_tool "$YQ_IMAGE" --output-format=json --indent=0 . \
    | jq --slurp 'map(select(. != null))' > "$ROOT/$RENDERED/$1.json"
}

# crd_schemas writes a JSON schema for every custom resource in the rendered
# charts, so a manifest is checked against the CRDs the cluster really has.
# Unknown fields are errors: the API server would drop them without a word.
crd_schemas() {
  local entry
  rm -rf "${ROOT:?}/$CRD_SCHEMAS"
  mkdir -p "$ROOT/$CRD_SCHEMAS"
  while IFS= read -r entry; do
    jq .schema <<<"$entry" > "$ROOT/$CRD_SCHEMAS/$(jq --raw-output .file <<<"$entry")"
  done < <(jq --compact-output '
    def strict:
      if type == "object" then
        (if (.properties | type) == "object" and (has("additionalProperties") | not)
            and ."x-kubernetes-preserve-unknown-fields" != true
          then .additionalProperties = false else . end)
        | (if .nullable == true and (.type | type) == "string" then .type = [.type, "null"] else . end)
        | with_entries(if .key == "properties" then .value |= map_values(strict) else .value |= strict end)
      elif type == "array" then map(strict)
      else . end;
    .[] | select(.kind == "CustomResourceDefinition") | .spec as $spec | .spec.versions[]
    | {file: ("\($spec.group)_\($spec.names.kind)_\(.name).json" | ascii_downcase),
       schema: (.schema.openAPIV3Schema | strict)}' "$ROOT/$RENDERED"/*.json)
}
