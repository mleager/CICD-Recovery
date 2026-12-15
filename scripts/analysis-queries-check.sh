#!/usr/bin/env bash
# Checks the PromQL in the rendered AnalysisTemplates (PIPELINE_DESIGN.md,
# analysis-queries): every query parses, and every {{args.NAME}} it uses is an
# argument of its template. promtool comes from the pinned Prometheus image and
# parses each query as a rule. Whether a query measures the right thing is
# tested in the lab (TEST_PLAN.md).
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$ROOT/scripts/lib/render.sh"
load_versions
cd "$ROOT"

chart_args ecom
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

count=$(jq length "$rules")
((count > 0)) || fail 'no AnalysisTemplate queries found'
unknown=$(jq --raw-output '.[] | select(.unknown != []) | "\(.record): unknown argument \(.unknown | join(", "))"' "$rules")
[[ -z $unknown ]] || fail "$unknown"

# A rule's name must be a metric name, so ':' and '-' become '_'.
jq '{groups: [{name: "analysis", rules: map({record: (.record | gsub("[^A-Za-z0-9_:]"; "_")), expr})}]}' "$rules" \
  > "$rules.rules.json"
docker run --rm --quiet --network none --user "$(id -u):$(id -g)" -v "$ROOT:/repo:ro" -w /repo \
  --entrypoint /bin/promtool "$PROMETHEUS_IMAGE" check rules --lint=none "$rules.rules.json" >/dev/null \
  || fail 'an AnalysisTemplate query does not parse'
info "analysis-queries passed ($count queries)"
