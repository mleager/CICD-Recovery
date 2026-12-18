# shellcheck shell=bash disable=SC2034 # read by scripts/scenario.sh
# Failing health checks (FR-042): a configuration-only change (FR-014) points
# the API's CA bundle at lab-untrusted-ca, a valid certificate that didn't issue
# PostgreSQL's. The canary starts and stays live, but /health/ready fails
# verify-full, so it never takes traffic and the progress deadline aborts it.
CONFIG_KEY=databaseCAConfigMap
CONFIG_VALUE=lab-untrusted-ca
EXPECTED_OUTCOME=aborted
