# Results

Only outcomes of real runs (NFR-008). Each entry names the commit and the date.

## Milestone 3: lab and baseline

Run on 2026-12-13 from a fresh clone of `028755c`, with no cached charts. The workstation has 32 CPU threads and 62 GiB of memory. The store ran release 1.0.0 with the lab traffic on.

| Requirement | Target | Measured |
|---|---|---|
| NFR-003 setup time | 10 min | **3 min 36 s**, including the image downloads into the new nodes. The kind node image was already on the machine |
| NFR-001 cluster memory | 8 GiB | **3.5 GiB** at most during setup, and 3.8 GiB in one reading after a release. Sum of `docker stats` for the 3 nodes |
| NFR-007, FR-040 teardown | Nothing left | Containers, volumes and networks identical to before `lab-up` |
| FR-028 traffic | Steady | In a separate 12-minute run on `ee0588e` plus the traffic chart: 15,280 requests at 20 per second, none failed or throttled, 19.7–20.5% to each API pod |
| FR-020 drift | One polling interval (60 s) | A changed replica count and a deleted NetworkPolicy were restored within about 1 s |
| FR-021 failing migration | New pods never start | Sync `Failed`, reported after 12 s. The same API pods kept running, and the next good release deployed |
| Requests during the failed migration, its revert and a good release | | 2,940 since the start, none failed |

| Security requirement | Result |
|---|---|
| SEC-005 | No generated password, key or connection string in any pod log, in the output of `lab-up`, in the repository, or in a ConfigMap, workload or Helm release |
| SEC-006 pods | Every pod in `ecom` runs as non-root with a read-only root filesystem, no capabilities and seccomp `RuntimeDefault`. A pod without those settings is refused |
| SEC-006 network | See below. Prometheus scrapes all 5 API pods |
| SEC-007 | TLS 1.3 with a verified certificate for the API and for Mailpit, which refuses mail without STARTTLS. All 10 API database connections seen use TLS 1.3 |
| SEC-008 | `ecom_app` can't create a table. `ecom_migrator` owns all 23 tables. The API gets only `app-url`, and the migrate Job only `migrator-url` |

What test pods could reach, after waiting 5 s for their network rules:

| From | API 8443 | Metrics 9464 | PostgreSQL | Mailpit | Internet |
|---|---|---|---|---|---|
| `lab` | yes | no | no | no | yes |
| `default` | no | no | no | no | yes |
| `ecom`, no labels | no | no | no | no | no |
| `ecom`, API labels | no | no | yes | yes | no |
| `ecom`, migrate labels | no | no | yes | no | no |

### Deploying from GitHub

Run on 2026-12-14 with `LAB_MODE=gitops`. Argo CD deployed `main` at `11c5849` directly from GitHub, without a token.

| Starting point | Result |
|---|---|
| Another setting deployed in local mode | `main`'s setting was back and healthy after 25 s |
| A failed migration | Healthy on `main` after 29 s |
| An aborted rollout | Healthy on `main` after 14 s |
| A changed replica count | Restored within 5 s |
| Back to local mode | Healthy from the in-cluster mirror |

The first run found a fault in `lab-up`: it reported the app healthy at once, from the previous deployment's status. It now reads `main`'s commit from GitHub and waits for that one. The times above are from after the fix.

A new merge is picked up without anyone running `lab-up`: pull request 5 was merged at 23:45:08 UTC, and Argo CD showed its merge commit, `1aca80b`, at 23:45:53, 45 s later. The target is about a minute (60 s polling). That merge changed only scripts and docs, so nothing was redeployed.

## Milestone 4: canary analysis

Run on 2026-12-15 (UTC) on this branch at `a32c1b8`, plus the `lab-up` changes committed with these results. Each release changed one setting from a copy of the branch; the store ran 1.0.0 with the lab traffic on unless stated.

### The release check under test

| Test | Expected | Result |
|---|---|---|
| FR-023 inconclusive: traffic generator stopped before a release | Pauses, never promotes | First measurement 60 s after the analysis started: `canary-traffic` 0 requests, **Inconclusive**. The canary stayed at 1 pod of 5 for 19 min, past the 3-minute step pause, until it was promoted by hand. With traffic back, a new analysis passed and the release finished |
| The same, after the `lab-up` fix | `lab-up` stops and says what to do | Stopped after 107 s: "the canary is paused: too little data to judge it". `abort` then sent all traffic back to the stable pods, and `lab-up` restored `Healthy` in 72 s |
| A release that must fail: canary p95 limit 1 ms | Aborts by itself | `canary-p95` failed at 60 s (4.9 ms) and again at 90 s, and the rollout **aborted** at once: 1 min 30 s after the analysis started, 2 min 18 s after `lab-up` began. The canary pod went, all 5 serving pods ran the stable setting, and the Application showed `Degraded`. `lab-up` reported the analysis's reason. Redeploying the stable commit: `Healthy` in 14 s |

The first no-traffic run found two faults in `lab-up`. It looked for the pause reason `InconclusiveAnalysis`, but Argo Rollouts uses `InconclusiveAnalysisRun`, so it waited the full 15 minutes. And it printed "the canary is at 40%" from the step index while the canary was still 1 pod. It now prints the number of canary pods.

When the canary has no traffic, the other five metrics return no data and record `Error`, not a result. The inconclusive pause comes first, at the first measurement, so those errors don't reach the abort limit of 4 in a row.

### The canary's share of requests (NFR-005)

From the dashboard's canary share query, sampled every 15 s through a normal release. The lower values are while the newest pod's 1-minute rate was still building up.

| Step | Pods (canary of 5) | Average | Highest |
|---|---|---|---|
| Pause at 20% | 1 | 17.8% | 20.6% |
| Pause at 40% | 2 | 35.4% | 41.4% |
| Pause at 60% | 3 | 55.8% | 60.1% |
| Pause at 80% | 4 | 74.5% | 81.0% |

Before the abort in the failing release, the canary served 360 requests, at most **21.1%** of the total.

### Calibration: six normal releases in a row

Run on 2026-12-15 from 02:08 to 03:11 UTC at `d996304`. Each release switched `poolMaxConns` between 9 and 10, so every one was a new pod template with the same image and the lab traffic (about 20 requests/s). Each analysis took 17 measurements per metric, so 102 per metric and 612 in total.

| Release | `lab-up` | Healthy after | Result |
|---|---|---|---|
| 1 | 632 s | 567 s | Successful |
| 2 | 637 s | 568 s | Successful |
| 3 | 626 s | 565 s | Successful |
| 4 | 632 s | 565 s | Successful |
| 5 | 622 s | 563 s | Successful |
| 6 | 629 s | 565 s | Successful |

No measurement failed, was inconclusive or recorded an error, and no release paused or aborted (FR-023, FR-024).

| Metric | Lowest | Highest | Threshold | Margin |
|---|---|---|---|---|
| `canary-traffic` | 812 requests | 1,926 | ≥ 100 | lowest is 8× the minimum |
| `canary-error-ratio` | 0 | 0 | < 0.01 | no 5xx in 612 measurements |
| `error-ratio-delta` | 0 | 0 | ≤ 0.005 | |
| `service-error-ratio` | 0 | 0 | < 0.02 | |
| `canary-p95` | 4.83 ms | 4.91 ms | < 0.5 s | 100× |
| `latency-ratio` | 0.097 | 0.098 | ≤ 1.5 | 15× |

### Thresholds after calibration

All initial values stay. The baseline sits far inside each one, and nothing in it argues for a tighter limit that would still hold under heavier load.

| Setting | Final value | Reason |
|---|---|---|
| `minRequests` | 100 | The quietest window, at the 20% step, had 812 requests. 100 still catches a canary that gets no traffic, as the no-traffic test showed |
| `maxErrorRatio` | 0.01 | The baseline has no 5xx at all. At the quietest window, 1% is about 8 errors, so one stray error (0.12%) can't fail a release, while a variant failing a few percent of requests does |
| `maxErrorRatioDelta` | 0.005 | Stable pods also had no 5xx, so the delta is the canary ratio. It catches a canary that is worse than stable by half a percent, below `maxErrorRatio` |
| `maxServiceErrorRatio` | 0.02 | No 5xx anywhere. It is higher than the canary limit because it averages all pods and is meant for the case where the stable pods fail too |
| `maxP95Seconds` | 0.5 s | A hard ceiling. Normal p95 is in the app's lowest histogram bucket (below 5 ms), so that value is an estimate inside the bucket; a limit near it would judge interpolation, not latency |
| `maxLatencyRatio` and the 0.05 s floor | 1.5 | Stable p95 is always below the floor, so this check fails when canary p95 passes 75 ms: 15× the normal value. The floor stops a 5 ms → 8 ms change, which is within bucket noise, from failing a release |

A release that is slow but below 75 ms passes this check. That is a deliberate limit of a light-load lab; the deliberate-failure test above shows the latency checks do abort when crossed.

## Milestone 5: promotion

### Promotions that must be refused (FR-010, SEC-003, SEC-004)

Run on 2026-12-15 (UTC) from `main` at `8adbbd3`, started by hand from the Actions tab. Each run stopped in `verify`, so `approve` and `open-pr` were skipped: nothing waited for approval and no branch or PR was created. The reasons are from each run's job summary.

| Case | Inputs | Run | Stopped at | Reason given |
|---|---|---|---|---|
| Wrong digest for the tag | `ecom-base` `1.0.0` `sha256:aaaa…` | [49654001328](https://github.com/mleager/CICD-Recovery/actions/runs/49654001328), 14 s | Digest | the tag 1.0.0 points to `sha256:00fc4088…`, not the digest given |
| Tag only | `ecom-base` `1.0.0`, digest `1.0.0` | [49654260908](https://github.com/mleager/CICD-Recovery/actions/runs/49654260908), 5 s | Inputs | digest must be `sha256:` and 64 hex characters |
| No provenance attestation (1.0.0) | `ecom-base` `1.0.0` `sha256:00fc4088…` | [49654523689](https://github.com/mleager/CICD-Recovery/actions/runs/49654523689), 18 s | Provenance | GitHub has no attestation for this digest. Inputs, digest, labels and the contract guard passed first |
| Wrong variant | `ecom-cicd-errors` `1.0.0` `sha256:00fc4088…` | [49654760858](https://github.com/mleager/CICD-Recovery/actions/runs/49654760858), 8 s | Digest | GHCR answered `unauthorized` |

- **Wrong variant on GitHub** could only be tried as a repository that doesn't exist yet. GHCR answers `unauthorized` rather than "not found" for those, so the message now says the image "does not exist or is not public". A mislabelled image (variant label `cicd-errors` under `ecom-base`) was refused at Labels in a local run; it gets a GitHub run once `ecom-cicd-errors` is published (milestone 6).
- **The contract guard** passed for 1.0.0 using the fixed exception (schema 16), as the provenance run shows.
- **Durations** include fetching the pinned `gh`; the provenance run is the longest because it reaches the fourth and fifth checks.

### A valid promotion, from release to production (FR-011, FR-012, FR-013)

Ecom-Base `base-v1.0.1` (Go 1.27.5 and `x/net` 0.64.0, adopted early as security releases) was published by its release workflow and promoted on 2026-12-16 (UTC) with the lab in `gitops` mode, so the merge itself deployed it.

| Time (UTC) | Event |
|---|---|
| 22:49:56 | GitHub Release `base-v1.0.1`: `ghcr.io/mleager/ecom-base@sha256:85aef8f7…`, from [run 49923211850](https://github.com/mleager/Ecom-Base/actions/runs/49923211850) |
| 22:59:08 | [promote run 49926615946](https://github.com/mleager/CICD-Recovery/actions/runs/49926615946) started |
| 22:59:13 – 22:59:48 | `verify` passed all six checks in 35 s: digest, labels, contract guard (schema 16 → 16, no `breaks-below`), provenance from Ecom-Base's `release.yml`, Trivy (2 MEDIUM, nothing blocking) |
| 23:03:30 | `production` Environment approved by the maintainer; `approve` had waited until then |
| 23:03:53 | `open-pr` opened [PR 9](https://github.com/mleager/CICD-Recovery/pull/9) as `github-actions[bot]`, labelled `promotion`, approver in the body. Its diff changes only `image.version` and `image.digest` |
| 23:05:19 – 23:05:27 | The held `ci` run, once approved: `policy` (with the promotion rule), `analysis-queries`, `lint` and `render` passed |
| 23:05:34 | Merged as `ae8b913` |
| 23:05:43 – 23:05:55 | Argo CD synced `ae8b913`, 9 s after the merge, PreSync migration included |
| 23:06:00 | Canary analysis started; 1 canary pod by 23:06:33 |
| 23:15:20 | Rollout `Healthy`: all 5 pods on `85aef8f7…`, 9 min 46 s after the merge |

The analysis took 17 measurements of each of the six metrics, all successful: no 5xx on the canary or the service, canary p95 4.80–4.84 ms, latency ratio 0.096–0.097, canary traffic 780–1,895 requests per window. These are inside the calibrated ranges from milestone 4.

The one manual step besides the two approvals is **Approve workflows to run** on the PR, as ADR-0005 expects for a PR opened with `GITHUB_TOKEN`.

## Milestone 6: faulty release

The `cicd-errors` variant (FR-041) was published by Ecom-Base's release workflow from `variant/cicd-errors`, which branches from `base-v1.0.1`: [run 50139259817](https://github.com/mleager/Ecom-Base/actions/runs/50139259817) passed the unchanged test suite (`go`, `integration --race`, `frontend`) and published `ghcr.io/mleager/ecom-cicd-errors:1.0.0@sha256:86c96d97…`. `make promote-verify` passed all six checks on it: the fault is in runtime behaviour, so only the canary can catch it.

**The fault.** Product detail re-checks the stored description before serving it, through a 512-byte buffer, and returns 500 when the description doesn't fit. 8 of the lab's 42 visible products have one (1,176–1,339 bytes); no Ecom-Base test or fixture reaches the branch. The response is unchanged: the first design added a `summary` field, but the unchanged suite pins the product-detail shape (an integration test decodes it strictly, a frontend test pins its schema), so that version failed.

### Three runs (FR-045, NFR-004, NFR-005)

Each run: `make scenario-run SCENARIO=faulty-release`, on 2026-12-17 (UTC). Evidence in [`evidence/`](../evidence/).

| Run | Mode | `canary-error-ratio` (both failed) | Detection | Canary share before the abort | Checks |
|---|---|---|---|---|---|
| [20:20:49](../evidence/20261217T202049Z-faulty-release/summary.md) | local | 0.082, 0.095 | 90 s | 19.4% | 6 of 6 |
| [20:26:31](../evidence/20261217T202631Z-faulty-release/summary.md) | local | 0.099, 0.094 | 90 s | 18.5% | 6 of 6 |
| [20:32:26](../evidence/20261217T203226Z-faulty-release/summary.md) | gitops | 0.083, 0.096 | 90 s | 21.5% | 6 of 6 |

- **Detection (NFR-004, ≤ 5 min):** 90 s from the first ready canary pod to the abort in every run: the 1-minute initial delay, then two failed measurements 30 s apart (`failureLimit: 1`).
- **Limited impact (NFR-005, about 20%):** 18.5–21.5% of requests reached the canary before the abort. One pod of five is 20%; Kubernetes balances connections, not requests, so the share varies a little.
- **Containment:** after every abort, all running pods were on 1.0.1 and the stable 5xx ratio was 0 over the next 91 s.
- **Service-wide guard:** `service-error-ratio` reached 0.008–0.015 while the canary failed, below its 0.02 limit. The canary's errors alone come close to it, so a faulty release with a higher error rate would trip the service guard too; either aborts.

### Through the real pipeline (gitops run)

| Time (UTC) | Event |
|---|---|
| 20:36:11 | [promote run 50151839701](https://github.com/mleager/CICD-Recovery/actions/runs/50151839701) started; `verify` passed in 30 s |
| 20:37:28 | `production` approved; `open-pr` opened [PR 11](https://github.com/mleager/CICD-Recovery/pull/11) |
| 20:38:46 | PR 11 merged (`de6d0bd`) after its `ci` run passed |
| 20:39:31 – 20:39:40 | Argo CD synced `de6d0bd` |
| 20:39:43 | First canary pod ready |
| 20:40:43, 20:41:13 | `canary-error-ratio` failed (0.083, 0.096); the Rollout aborted |
| 20:43:17 | Containment checked: 4 of 4 passed |
| 20:50:45 | Revert [PR 12](https://github.com/mleager/CICD-Recovery/pull/12) merged (`24d5d8b`), opened by hand; milestone 8 automates it |
| 20:52:31 – 20:52:42 | Argo CD synced the revert; Healthy on 1.0.1 at once, since 1.0.1 was still the stable ReplicaSet |

Until the revert merged, `main` named the bad digest and the Application stayed `Degraded` while stable pods served every request. The revert took 12 minutes because it waited for a person; the automatic revert PR (milestone 8) shortens that.

## Milestone 7: failing health checks

A configuration-only change (FR-014) points the API's CA bundle at `lab-untrusted-ca`: a valid CA that `lab-up` creates in cert-manager, which didn't issue PostgreSQL's certificate. The image is unchanged, so no test in either repository sees it. The canary pod starts and `/health/live` returns 200, but `/health/ready` fails `verify-full` and returns 503 (FR-024, FR-042).

### Three runs (FR-042)

Each run: `make scenario-run SCENARIO=failing-health`, on 2026-12-18 (UTC). Evidence in [`evidence/`](../evidence/).

| Run | Mode | Canary pod ready | Requests to the canary | Abort after the pod was created | Stable 5xx ratio | Checks |
|---|---|---|---|---|---|---|
| [22:41:29](../evidence/20261218T224129Z-failing-health/summary.md) | local | never | 0 | 301 s | 0 | 8 of 8 |
| [22:49:57](../evidence/20261218T224957Z-failing-health/summary.md) | local | never | 0 | 301 s | 0 | 8 of 8 |
| [23:01:57](../evidence/20261218T230157Z-failing-health/summary.md) | gitops | never | 0 | 301 s | 0 | 8 of 8 |

- **Readiness kept the canary out:** kube-state-metrics never saw the canary pod ready, and it served no requests: Prometheus has no request series for its pod-template hash. Its readiness probe failed with 503 65 times in each run; it never restarted, because liveness passed.
- **The progress deadline aborted it:** 301 s after the pod was created in every run (`progressDeadlineSeconds: 300`). The message is "ReplicaSet … has timed out progressing". No AnalysisRun ran: analysis starts at step 1, and step 0 never finished.
- **No user impact:** the service-wide 5xx ratio was 0 for the whole of each run. NFR-004 doesn't apply (no canary was ready to measure); the canary's share of requests (NFR-005) was 0%.
- **Diagnosis:** the API returns only "Service is not ready" and doesn't log why readiness failed, by design. The probe events (`Readiness probe failed: HTTP probe failed with statuscode: 503`), the fact that readiness checks only PostgreSQL, and the change itself point at the CA.

### Through the real pipeline (gitops run)

| Time (UTC) | Event |
|---|---|
| 23:03:27 | [PR 14](https://github.com/mleager/CICD-Recovery/pull/14) merged (`ff5640c`) after its `ci` run passed: one line, `databaseCAConfigMap: lab-untrusted-ca` |
| 23:05:25 – 23:05:35 | Argo CD synced `ff5640c`; the canary pod was created |
| 23:10:36 | The progress deadline aborted the Rollout |
| 23:12:39 | Containment checked: 6 of 6 passed |
| 23:14:32 | Revert [PR 15](https://github.com/mleager/CICD-Recovery/pull/15) merged (`a1f0a17`), opened by hand; milestone 8 automates it |
| 23:15:25 – 23:15:36 | Argo CD synced the revert; Healthy on the stable ReplicaSet 1 s later |

A configuration PR took the same path as any change: the same `ci` checks, then Argo CD, then a canary. Containment needed no one; only the revert waited for a person.

## Milestone 8: deployment events

With a status-only token in the cluster (SEC-009), Argo CD posts a `deploy/production` commit status on every synced commit, and the `deployment-events` workflow records each one as a GitHub Deployment and opens a revert PR after a failure (FR-026, FR-027, FR-032; [ADR-0010](adr/0010-deployment-events-via-commit-statuses.md)). Two gitops runs on 2026-12-19 (UTC), one per scenario. Evidence, with the GitHub record in `github.json`: [faulty release](../evidence/20261219T003835Z-faulty-release/summary.md), [failing health](../evidence/20261219T005704Z-failing-health/summary.md).

| | Faulty release | Failing health |
|---|---|---|
| Change | [PR 18](https://github.com/mleager/CICD-Recovery/pull/18), `promote` of `ecom-cicd-errors` 1.0.0 | [PR 20](https://github.com/mleager/CICD-Recovery/pull/20), `databaseCAConfigMap: lab-untrusted-ca` |
| Abort | `canary-error-ratio` 0.103, 0.094; 90 s after the canary was ready | Progress deadline; the canary was never ready and served no requests |
| Statuses on the change | `pending` 00:43:26, `failure` 00:45:08 (same second as the abort) | `pending` 00:59:26, `failure` 01:04:36 |
| Revert PR opened by `github-actions[bot]` | [PR 19](https://github.com/mleager/CICD-Recovery/pull/19), 15 s after the abort | [PR 21](https://github.com/mleager/CICD-Recovery/pull/21), 12 s after the abort |
| Revert merged (by hand) | 4 min 46 s after it opened | 4 min 19 s after it opened |
| Merge to `Healthy` | 28 s | 29 s |
| Statuses on the revert | `pending`, then `success` 64 s after `Healthy` | `pending`, then `success` 65 s after `Healthy` |
| GitHub Deployments | `in_progress` → `failure`; revert `in_progress` → `success` | Same |
| Checks | 6 of 6 | 8 of 8 |

- **No person was needed until the merge.** The abort, the failure status, the Deployment record and the revert PR all happened on their own within 15 s. The revert PR's `ci` run waits for **Approve workflows to run**, because it was opened with `GITHUB_TOKEN` ([ADR-0005](adr/0005-promotion-approval-and-gitops.md)).
- **The revert covers configuration too.** PR 21 reverted a values-only change, so the workflow reverts any change to the production values, not only `image.*` (ADR-0010, Update).
- **Merge to `Healthy` is mostly Argo CD noticing the merge:** it polls GitHub every minute, and the sync itself took about 10 s. The stable ReplicaSet was still there, so no canary was needed.
- **`success` arrives about a minute late,** as the spike found: the trigger waits 10 s after the sync and is then only checked at the next refresh. The export waits for the last Deployment's final status, so the bundles are complete. The faulty-release bundle was exported a second time from the saved run after adding that wait; its first export read the revert's Deployment 12 s before `success` was recorded.
- **The scenario checks now count only this run's AnalysisRuns.** The same image always gives the same pod-template hash, and AnalysisRuns from earlier runs stay in the cluster: the faulty-release snapshot held five failed runs for that hash, four of them from earlier days. Both `check.sh` files now ignore runs created before the scenario started. Against the saved snapshots, the faulty-release assertion still holds (the run created at 00:43:38) and the failing-health one too (no run for its hash).
- **The first post with the real token** was a `success` on `a1f0a17`, the commit already deployed, when `lab-up` turned statuses on at 00:35:38; [run 50419187018](https://github.com/mleager/CICD-Recovery/actions/runs/50419187018) recorded it as a Deployment, so GitHub accepts Deployments for the protected `production` environment from the workflow.
