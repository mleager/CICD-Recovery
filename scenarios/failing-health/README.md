# Failing health checks

A configuration-only change makes the canary's readiness fail. The canary never takes traffic, the progress deadline aborts the rollout, and stable keeps serving (FR-014, FR-024, FR-042).

| | |
|---|---|
| Change | `config.databaseCAConfigMap: lab-untrusted-ca` in the production values; the image is unchanged |
| Fault | `lab-untrusted-ca` is a valid CA, created by `lab-up`, that didn't issue PostgreSQL's certificate. The canary stays live, but `/health/ready` fails `verify-full` and returns 503 |
| Expected | The canary pod is never ready and serves no requests; `progressDeadlineSeconds` (300) aborts the Rollout about 5 minutes after the pod is created; analysis never runs |
| Recovery | Local mode: the mirror goes back to the deployed commit. Gitops mode: a revert PR of the configuration PR |
| Runbook | [ROLLBACK_PLAN.md, Failing health checks](../../docs/ROLLBACK_PLAN.md#failing-health-checks-configuration) |

## Run it

```bash
make lab-up
make scenario-run SCENARIO=failing-health
```

About 8 minutes in local mode, most of it the deadline. In gitops mode (`LAB_MODE=gitops make lab-up`), the script waits while you merge a PR with the change, then while you merge its revert.

## What check.sh asserts

| Phase | Assertion |
|---|---|
| `contained` | kube-state-metrics saw the canary's pods and none was ever ready; the canary served 0 requests; the Rollout aborted at its progress deadline; no AnalysisRun of the canary failed; every running pod is on the stable template; the stable 5xx ratio since the change is below 0.01 |
| `recovered` | The Rollout is `Healthy` on the stable template, and every running pod is on it |

The evidence goes to `evidence/<timestamp>-failing-health/`. Results: [RESULTS.md](../../docs/RESULTS.md#milestone-7-failing-health-checks).
