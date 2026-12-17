# shellcheck shell=bash disable=SC2034 # read by scripts/scenario.sh
# The faulty release (FR-041): product detail fails for descriptions over 512
# bytes, which the Ecom-Base tests never reach. 8 of the lab's 42 visible
# products have one, so the canary's error ratio is about 0.095 and the
# analysis aborts it. Built from Ecom-Base variant/cicd-errors (ADR-0002);
# release run https://github.com/mleager/Ecom-Base/actions/runs/50139259817.
TARGET_REPOSITORY=ghcr.io/mleager/ecom-cicd-errors
TARGET_VERSION=1.0.0
TARGET_DIGEST=sha256:86c96d97a25d13ff423f404e256cc32b44eed6e34a539670fa10b99d8665da8c
EXPECTED_OUTCOME=aborted
