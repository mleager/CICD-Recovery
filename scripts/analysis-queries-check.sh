#!/usr/bin/env bash
# Checks the PromQL in the rendered AnalysisTemplates (PIPELINE_DESIGN.md,
# analysis-queries) and in the lab's Grafana dashboards: every query parses, and
# every {{args.NAME}} a template uses is one of its arguments. promtool comes from the pinned Prometheus image and
# parses each query as a rule. Whether a query measures the right thing is
# tested in the lab (TEST_PLAN.md).
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$ROOT/scripts/lib/render.sh"
load_versions
cd "$ROOT"

chart_args ecom
mkdir -p .cache
rules=.cache/analysis-queries.json
# Arguments become a sample pod-template hash, as Argo Rollouts fills them in.
run_tool "$HELM_IMAGE" template ecom "$chart_path" "${chart_options[@]}" </dev/null \
  | run_tool "$YQ_IMAGE" --output-format=json --indent=0 'select(.kind == "AnalysisTemplate")' \
  | jq --slurp '
    [.[] | .metadata.name as $template | [.spec.args[]?.name] as $args | .spec.metrics[]
     | select(.provider.prometheus) | .provider.prometheus.query as $query
     | {record: "\($template):\(.name)",
        expr: ($query | gsub("\\{\\{\\s*args\\.[A-Za-z0-9_-]+\\s*\\}\\}"; "5d4f8b7c9")),
        unknown: [$query | scan("\\{\\{\\s*args\\.([A-Za-z0-9_-]+)\\s*\\}\\}")[0] | select(IN($args[]) | not)]}]' > "$rules"

(($(jq length "$rules") > 0)) || fail 'no AnalysisTemplate queries found'
# Dashboard panels and annotations.
for dashboard in lab/dashboards/*.json; do
  jq --arg file "$(basename "$dashboard" .json)" '
    [.. | objects | select(has("expr")) | .expr] | to_entries
    | map({record: "\($file):\(.key)", expr: .value, unknown: []})' "$dashboard"
done | jq --slurp 'add // []' | jq --slurp 'add' "$rules" - > "$rules.all"
mv "$rules.all" "$rules"
count=$(jq length "$rules")
unknown=$(jq --raw-output '.[] | select(.unknown != []) | "\(.record): unknown argument \(.unknown | join(", "))"' "$rules")
[[ -z $unknown ]] || fail "$unknown"

# A rule's name must be a metric name, so ':' and '-' become '_'.
jq '{groups: [{name: "analysis", rules: map({record: (.record | gsub("[^A-Za-z0-9_:]"; "_")), expr})}]}' "$rules" \
  > "$rules.rules.json"
docker run --rm --quiet --network none --user "$(id -u):$(id -g)" -v "$ROOT:/repo:ro" -w /repo \
  --entrypoint /bin/promtool "$PROMETHEUS_IMAGE" check rules --lint=none "$rules.rules.json" >/dev/null \
  || fail 'a query does not parse'
info "analysis-queries passed ($count queries)"
