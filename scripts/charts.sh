#!/usr/bin/env bash
# Redraw the scenario charts in docs/images/ from the committed evidence, with
# the pinned Python image. Only docs/images is writable.
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
load_versions

mkdir -p "$ROOT/docs/images"
docker run --rm --quiet --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$ROOT:/repo:ro" -v "$ROOT/docs/images:/repo/docs/images" -w /repo \
  "$PYTHON_IMAGE" python3 -I scripts/charts.py
