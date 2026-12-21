# shellcheck shell=bash disable=SC2034 # read by scripts/scenario.sh
# Expand and contract (FR-044, FR-015): the rename that unsafe-migration does in
# one step, done safely in two releases. Built from Ecom-Base
# variant/cicd-expand and variant/cicd-contract (ADR-0002).
#   expand    migration 17 adds image_location next to image_url, kept in sync
#             by a trigger; 1.0.1 keeps working on schema 17
#   rollback  back to 1.0.1 on schema 17: the safe application rollback
#   expand    again
#   contract  migration 18 drops the trigger and image_url, declaring
#             Schema-Breaks-Below: 17; promote accepts it now that expand runs
# Every step is a full canary that must be promoted.
# Release runs: expand https://github.com/mleager/Ecom-Base/actions/runs/50689701619,
# contract https://github.com/mleager/Ecom-Base/actions/runs/50692656137.
expand='ghcr.io/mleager/ecom-cicd-expand 1.0.0 sha256:2cafaf458d18c274a414ee0519a8be9b80b37fce3ac7831f453dc9c473f11114'
base='ghcr.io/mleager/ecom-base 1.0.1 sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889'
contract='ghcr.io/mleager/ecom-cicd-contract 1.0.0 sha256:e67d1fe81a972c68d959e6dc2e1cd2a47f86af9e67074ba1a980d46f187c3353'
STEPS=(
  "expand promote $expand"
  "rollback revert $base"
  "expand promote $expand"
  "contract promote $contract"
)
RESET_DB=true
