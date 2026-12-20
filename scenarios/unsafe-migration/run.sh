# shellcheck shell=bash disable=SC2034 # read by scripts/scenario.sh
# The unsafe migration (FR-043): migration 17 renames products.image_url to
# image_location in one step, and the release declares no breaks-below. The
# PreSync Job applies it before the canary starts, so the stable 1.0.1 pods fail
# every catalog read while the canary works. service-error-ratio aborts the
# rollout, which sends all traffic back to the broken stable pods. A rollback
# can't help either: compat-check refuses 1.0.1, and the recovery is a roll
# forward (ROLLBACK_PLAN.md, Unsafe migration). Built from Ecom-Base
# variant/cicd-unsafe-migration (ADR-0002); release run
# https://github.com/mleager/Ecom-Base/actions/runs/50546339595.
TARGET_REPOSITORY=ghcr.io/mleager/ecom-cicd-unsafe-migration
TARGET_VERSION=1.0.0
TARGET_DIGEST=sha256:158a9ab9894bb3d52794863b43b90b9d746f7d88af5dcf38c3c49a4f496d61af
EXPECTED_OUTCOME=aborted
RECOVERY=roll-forward
RESET_DB=true
