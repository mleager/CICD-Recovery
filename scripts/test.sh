#!/usr/bin/env bash
# The repository's checks. The ci workflow runs the same targets, so a local
# pass means a CI pass. Usage: scripts/test.sh [lint|render|policy|analysis-queries|all]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$ROOT/scripts/lib/render.sh"
load_versions

lint() {
  info 'actionlint'
  run_tool "$ACTIONLINT_IMAGE" -color
  info 'shellcheck'
  local scripts=()
  mapfile -t scripts < <(cd "$ROOT" && git ls-files --cached --others --exclude-standard -- '*.sh')
  run_tool "$SHELLCHECK_IMAGE" --external-sources --source-path=SCRIPTDIR "${scripts[@]}"
  info 'helm lint'
  local chart
  for chart in "${OWN_CHARTS[@]}"; do
    chart_args "$chart"
    run_tool "$HELM_IMAGE" lint --strict --quiet "$chart_path" "${chart_options[@]}"
  done
}

render() {
  info 'render'
  "$ROOT/scripts/render-check.sh"
}

policy() {
  info 'policy'
  "$ROOT/scripts/policy-check.sh"
}

analysis_queries() {
  info 'analysis-queries'
  "$ROOT/scripts/analysis-queries-check.sh"
}

case ${1:-all} in
  lint) lint ;;
  render) render ;;
  policy) policy ;;
  analysis-queries) analysis_queries ;;
  all) lint; render; policy; analysis_queries ;;
  *) fail "unknown check: $1 (lint, render, policy, analysis-queries or all)" ;;
esac
info 'all checks passed'
