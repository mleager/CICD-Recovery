# shellcheck shell=bash disable=SC2034 # read by scripts/scenario.sh
# The faulty release (FR-041): product detail fails for descriptions over 512
# bytes, which the Ecom-Base tests never reach. 8 of the lab's 42 visible
# products have one, so the canary's error ratio is about 0.095 and the
# analysis aborts it. Built from Ecom-Base variant/cicd-faulty-release (ADR-0002);
# release run https://github.com/mleager/Ecom-Base/actions/runs/50540414648.
TARGET_REPOSITORY=ghcr.io/mleager/ecom-cicd-faulty-release
TARGET_VERSION=1.0.0
TARGET_DIGEST=sha256:208eb608b16cc3b5a6f6a4dc2e128eab915f170ac3bf599ff523a6a213b7fb01
EXPECTED_OUTCOME=aborted
