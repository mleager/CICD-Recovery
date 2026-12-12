#!/usr/bin/env bash
# The repository's checks. The ci workflow runs the same targets, so a local
# pass means a CI pass. Usage: scripts/test.sh [lint|policy|all]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

lint() {
  info 'actionlint'
  run_tool "$ACTIONLINT_IMAGE" -color
  info 'shellcheck'
  local scripts=()
  mapfile -t scripts < <(cd "$ROOT" && git ls-files --cached --others --exclude-standard -- '*.sh')
  ((${#scripts[@]})) || { info 'no shell scripts'; return; }
  run_tool "$SHELLCHECK_IMAGE" --external-sources --source-path=SCRIPTDIR "${scripts[@]}"
}

policy() {
  info 'policy'
  "$ROOT/scripts/policy-check.sh"
}

case ${1:-all} in
  lint) lint ;;
  policy) policy ;;
  all) lint; policy ;;
  *) fail "unknown check: $1 (lint, policy or all)" ;;
esac
info 'all checks passed'
