# Runbook

What to look at when a release goes wrong in the lab, how to tell the failures apart, and how to recover and check the recovery. Which rollback to choose, and the full runbook for each scenario, are in [ROLLBACK_PLAN.md](ROLLBACK_PLAN.md); this page doesn't repeat them.

The commands assume `export KUBECONFIG="$PWD/.cache/kubeconfig"` and your own `kubectl`. Without one, `make rollout CMD="…"` runs the Argo Rollouts commands.

## Where to look

| What | Where | Healthy |
|---|---|---|
| The release | `make rollout CMD="get rollout ecom"` | `Healthy`, every pod on the digest in Git |
| Desired state | Argo CD (`make ui`, port 8444), Application `ecom` | `Synced` and `Healthy` on the expected commit |
| Canary against stable | Grafana (port 8445), "Ecom canary": 5xx ratio, p95, requests, canary share, ready pods, release check results | Both sides at 0 5xx, p95 under 5 ms, canary share near its step |
| Pod health | `/health/live` (liveness) and `/health/ready` (readiness: PostgreSQL reachable over `verify-full`, schema at or above the release's minimum) | Both 200 |
| The record (gitops mode, with a token) | The commit's `deploy/production` status and the repository's Deployments | `success` |

There are no alerts or traces in the lab: no Alertmanager and no trace collector. The signals that act as alerts are below.

### Reading the signals

| Signal | Means | Next |
|---|---|---|
| AnalysisRun metric `Failed` twice, Rollout `Degraded`, "RolloutAborted" | The analysis aborted the release; stable serves everything | [Analysis abort](#analysis-abort) |
| "ReplicaSet … has timed out progressing" | A canary pod never became ready within 300 s | [Canary never ready](#canary-never-ready) |
| Rollout paused, AnalysisRun `Inconclusive` | Too little traffic to judge the canary | [Paused: inconclusive](#paused-inconclusive) |
| Sync `Failed` on the PreSync hook | The migration failed; the old pods still serve | [Migration failed](#migration-failed) |
| `deploy/production` `failure` and a revert PR | Argo CD saw the app `Degraded` after a sync. Usually an abort, but check | [Revert PR you didn't expect](#revert-pr-you-didnt-expect) |
| `service-error-ratio` failed while `canary-error-ratio` passed | The stable pods are failing, not the canary | [Stable pods failing after a migration](#stable-pods-failing-after-a-migration) |

## Diagnostic commands

| Question | Command |
|---|---|
| Which step, which pods, which hash? | `make rollout CMD="get rollout ecom"` |
| Which metric failed, with what value? | `kubectl -n ecom get analysisrun --sort-by=.metadata.creationTimestamp`, then `kubectl -n ecom describe analysisrun <name>` |
| Why isn't a pod ready? | `kubectl -n ecom describe pod <pod>`: the probe events |
| Canary logs | `kubectl -n ecom logs -l rollouts-pod-template-hash=<canary hash>` |
| Migration logs | `kubectl -n ecom logs job/migrate` |
| Which schema is live, can a release run on it? | `make compat-check TARGET=<repository>@<digest>` |
| What did Argo CD do? | `kubectl -n argocd get application ecom -o jsonpath='{.status.operationState.message}'` and the history in the UI |
| Did the status reach GitHub? | `kubectl -n argocd logs deploy/argocd-notifications-controller` |
| Rollouts controller | `kubectl -n argo-rollouts logs deploy/argo-rollouts` |
| Save the state | `kubectl -n ecom get rollout,analysisrun,replicaset -o yaml > incident.yaml`. A `scenario-run` exports a full evidence bundle on its own |

## Failures

### Analysis abort

| | |
|---|---|
| Symptom | Rollout `Degraded`, an AnalysisRun `Failed` on `canary-error-ratio`, `error-ratio-delta` or the latency checks. Faulty-release runs: 90 s after the canary was ready ([chart](images/faulty-release.svg)) |
| Diagnosis | The canary's own 5xx or latency is worse than stable. Read the canary's logs for the failing requests. Check whether the release applied migrations: its schema labels, or the revert PR's **Migrations** row |
| Recovery | No migrations: merge the revert PR ([ROLLBACK_PLAN](ROLLBACK_PLAN.md#faulty-release-ecom-cicd-faulty-release)). With migrations: `make compat-check` first |
| Verify | Rollout `Healthy` on the previous digest; `deploy/production` `success` on the revert commit |

### Canary never ready

| | |
|---|---|
| Symptom | The canary pod is `Running` with no restarts but not ready; no AnalysisRun; aborted 300 s after it was created. No requests reached it ([chart](images/failing-health.svg)) |
| Diagnosis | Probe events show `HTTP probe failed with statuscode: 503`. Readiness checks only PostgreSQL, so look at what the change did to the database connection: CA, URL, credentials. The API doesn't log the reason by design |
| Recovery | Merge the revert PR ([ROLLBACK_PLAN](ROLLBACK_PLAN.md#failing-health-checks-configuration)) |
| Verify | Rollout `Healthy` on the stable ReplicaSet within seconds of the sync |

### Stable pods failing after a migration

| | |
|---|---|
| Symptom | `service-error-ratio` fails, `canary-error-ratio` is 0 and `error-ratio-delta` is negative. After the abort the stable pods still fail most requests but stay ready ([chart](images/unsafe-migration.svg)) |
| Diagnosis | The release's migration broke the previous release. `make compat-check TARGET=<previous release>` says incompatible |
| Recovery | **Don't merge the revert PR**; close it. Roll forward: `make rollout CMD="retry rollout ecom"`, then `make rollout CMD="promote ecom --full"`. Full steps and the alternatives: [ROLLBACK_PLAN](ROLLBACK_PLAN.md#unsafe-migration) |
| Verify | Rollout `Healthy` on the new release, 5xx ratio back to 0, `deploy/production` `success` on the same commit |

### Paused: inconclusive

| | |
|---|---|
| Symptom | The Rollout stays at its current step; `canary-traffic` is `Inconclusive` (fewer than 100 requests in the window). `lab-up` stops with "the canary is paused: too little data to judge it" |
| Diagnosis | Is the traffic generator running? `kubectl -n lab get deploy traffic` |
| Recovery | Restore the traffic, then decide: `make rollout CMD="promote ecom"` to go on, or `make rollout CMD="abort ecom"` |
| Verify | The next AnalysisRun measures and passes, or the abort leaves stable serving |

### Migration failed

| | |
|---|---|
| Symptom | Argo CD sync `Failed` on the `migrate` PreSync Job; no new pods (FR-021). Reported within about 12 s ([RESULTS](RESULTS.md#milestone-3-lab-and-baseline)) |
| Diagnosis | `kubectl -n ecom logs job/migrate` |
| Recovery | Revert the change in Git. Check the live schema before the next release: `make compat-check TARGET=<deployed release>` reports it |
| Verify | The next sync succeeds; the same API pods kept serving throughout |

### Revert PR you didn't expect

| | |
|---|---|
| Symptom | A revert PR from `github-actions[bot]` with no abort in the Rollout's events |
| Diagnosis | Compare the `failure` status time with the Rollout's events and the last `lab-up` or `lab-reset-db`. Both pause statuses while they change the lab; a status posted outside that, during maintenance, is false |
| Recovery | Close it without merging. Merging it would deploy whatever the reverted commit replaced (PR 30 would have deployed the unsafe-migration variant, [RESULTS](RESULTS.md#milestone-10-expand-and-contract)) |
| Verify | No new statuses after the next `lab-up`; the app is still `Healthy` |

### Merge not deployed

| | |
|---|---|
| Symptom | A merge to `main` doesn't reach the cluster after a few minutes |
| Diagnosis | `LAB_MODE`: in local mode Argo CD follows the in-cluster mirror, not GitHub. In gitops mode, the Application's sync status and `operationState.message`. Automated sync may have been left off by an interrupted `lab-reset-db` or scenario |
| Recovery | Local mode: `make lab-up` deploys the checked-out commit. Gitops mode: `LAB_MODE=gitops make lab-up` turns automated sync back on and waits for `main` |
| Verify | Argo CD shows the merge commit, `Synced` and `Healthy` |

### No deployment statuses

| | |
|---|---|
| Symptom | No new `deploy/production` statuses after a merge, in gitops mode |
| Diagnosis | The token expired (401 in the notifications controller's log; the token itself is never logged), or statuses are still paused after a failed `lab-up`/`lab-reset-db` |
| Recovery | Renew the token ([ROLLBACK_PLAN](ROLLBACK_PLAN.md#status-token)) and run `LAB_MODE=gitops make lab-up`, which also resumes paused statuses |
| Verify | The next merge gets `pending`, then `success` |

### Lab broken after a reboot

| | |
|---|---|
| Symptom | Pods can't reach each other or the API server; `kube-proxy` logs "too many open files" |
| Diagnosis | The file-watcher limits went back to the defaults |
| Recovery | `make lab-limits`, `make lab-down`, `make lab-up` |
| Verify | `lab-up` finishes with "the lab is up" |

## After any incident

1. Save the state before changing anything else (see [Diagnostic commands](#diagnostic-commands)); a `scenario-run` does this itself.
2. Record what happened in [RESULTS.md](RESULTS.md), and for a new kind of failure, a postmortem in [postmortems/](postmortems/).
