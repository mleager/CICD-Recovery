# Results

Only outcomes of real runs (NFR-008). Each entry names the commit and the date. The summary and the closing sections draw only on the milestone sections below them. The charts are drawn from the committed evidence by `make charts`.

## Summary

### Targets

| Requirement | Target | Measured | Met | Where |
|---|---|---|---|---|
| NFR-001 cluster memory | 8 GiB or less | 3.5 GiB at most during setup; 3.8 GiB in one reading after a release | Yes | [Milestone 3](#milestone-3-lab-and-baseline) |
| NFR-002 reproducible | Everything pinned | `make policy` refuses an unpinned image, chart or action in every `ci` run | Yes | [TEST_PLAN](TEST_PLAN.md) |
| NFR-003 setup time | 10 min or less | 3 min 36 s from a fresh clone | Yes | [Milestone 3](#milestone-3-lab-and-baseline) |
| NFR-004 detection | Abort within 5 min of the first ready canary pod | 90 s in all 6 runs with a ready canary (faulty release, unsafe migration). The failing-health canary was never ready; the progress deadline aborted it 301 s after the pod was created | Yes | [Milestone 6](#milestone-6-faulty-release), [7](#milestone-7-failing-health-checks), [9](#milestone-9-unsafe-migration) |
| NFR-005 limited impact | About 20% of requests before the abort | 17.2–20.9% across those 6 runs; 0% for failing health | Yes | [Milestone 6](#milestone-6-faulty-release), [9](#milestone-9-unsafe-migration) |
| NFR-006 recovery | Every pod on the previous digest within 5 min of the revert merging | **29 s, 64 s and 92 s** for the three reverts after an abort. **10 min 42 s** for the rollback after a full promotion (expand and contract, step 2), which went through every canary step | Partly | [Below](#recovery-after-a-revert-nfr-006) |
| NFR-007 teardown | Nothing left | Containers, volumes and networks identical to before `lab-up` | Yes | [Milestone 3](#milestone-3-lab-and-baseline) |
| NFR-008 honest evidence | Real runs only | Every number here links to a run, a commit or an evidence bundle | Yes | [`evidence/`](../evidence/) |
| NFR-009 no personal credentials | No token needed to reproduce | All four scenarios passed in local mode, which uses no GitHub token. Gitops mode deployed from GitHub without one; only the deployment record (FR-027, FR-032) used the status token | Yes | [Milestone 3](#deploying-from-github), [8](#milestone-8-deployment-events) |
| FR-046 scenarios in GitHub Actions | Could | Not built | No | |

### Scenarios

Three runs of each (two local, one gitops). Every run passed its scripted check (FR-045).

| Scenario | The fault | Caught by | Checks per run | Recovery |
|---|---|---|---|---|
| [Faulty release](#milestone-6-faulty-release) | Product detail returns 500 for 8 of 42 products | `canary-error-ratio`, 90 s after the canary was ready | 6 of 6 | Automatic revert PR 10 s after the abort; Healthy 92 s after it merged |
| [Failing health](#milestone-7-failing-health-checks) | The API trusts the wrong CA, so readiness fails `verify-full` | Readiness; the canary served no requests. Progress deadline after 301 s | 8 of 8 | Automatic revert PR 12 s after the abort; Healthy 29 s after it merged |
| [Unsafe migration](#milestone-9-unsafe-migration) | A one-step column rename breaks the stable pods | `service-error-ratio`, 90 s after the canary was ready. `compat-check` refused the rollback | 9 of 9, 9 of 9, 10 of 10 | Roll forward; outage 4 min 12 s to 5 min 48 s |
| [Expand and contract](#milestone-10-expand-and-contract) | None: the same rename, split in two | The contract guard refused contract before expand; `compat-check` passed or refused each rollback correctly | 23 of 23 | Rollback to 1.0.1 between expand and contract; no 5xx in any step |

### Recovery after a revert (NFR-006)

From the merge of the revert to the Rollout being Healthy with every pod on the previous digest, in the gitops runs.

| Run | Revert | Merged | Argo CD synced | Healthy | Merge to Healthy |
|---|---|---|---|---|---|
| [Failing health, milestone 7](../evidence/20261218T230157Z-failing-health/summary.md) | [PR 15](https://github.com/mleager/CICD-Recovery/pull/15) | 23:14:32 | 23:15:25 | 23:15:36 | 64 s |
| [Failing health, milestone 8](../evidence/20261219T005704Z-failing-health/summary.md) | [PR 21](https://github.com/mleager/CICD-Recovery/pull/21) | 01:09:07 | 01:09:25 | 01:09:36 | 29 s |
| [Faulty release](../evidence/20261219T214011Z-faulty-release/summary.md) | [PR 24](https://github.com/mleager/CICD-Recovery/pull/24) | 21:58:27 | 21:59:50 | 21:59:59 | 92 s |
| [Expand and contract, step 2](../evidence/20261221T201916Z-expand-contract/2-rollback/summary.md) | [PR 32](https://github.com/mleager/CICD-Recovery/pull/32) | 20:39:39 | 20:41:00 | 20:50:21 | 10 min 42 s |

- **After an abort, the target holds.** The stable ReplicaSet is still running, so the revert only scales it back; most of the time is Argo CD noticing the merge (18–83 s, polling without a webhook).
- **After a full promotion, it doesn't.** The previous release's pods are gone, so the rollback is a new release and goes through the canary steps and the analysis: 81 s to sync, then 9 min 21 s. That rollback was safe and checked, but slower than NFR-006. See [Improvements](#improvements).
- The unsafe-migration run is not in the table: its revert PR was rightly closed unmerged and the release was rolled forward.

## Test environment and method

| | |
|---|---|
| Machine | One workstation, 32 CPU threads, 62 GiB of memory. kind cluster of 3 nodes |
| Load | The lab traffic generator, about 20 requests/s, 95% catalog reads |
| Baseline | Ecom-Base 1.0.1, schema 16, 5 API replicas; canary steps 20%, 40%, 60%, 80%, 100% |
| Faults | Each is a variant image built from an Ecom-Base tag ([ADR-0002](adr/0002-fault-variant-images.md)) or a one-line values change. The unchanged Ecom-Base test suite passes on every variant |
| A run | `make scenario-run SCENARIO=…`: deploys the change, waits for the outcome, runs the scenario's `check.sh` and writes an evidence bundle. Gitops runs go through `promote`, a PR, the `ci` checks and a merge, as a real change would |
| Evidence | Per run in [`evidence/`](../evidence/): summary, timeline, Rollout, AnalysisRuns, ReplicaSets, Argo CD history, events, Prometheus queries, and in gitops mode the GitHub record. Pod logs stay local |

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

The `cicd-faulty-release` variant (FR-041) was published by Ecom-Base's release workflow from `variant/cicd-faulty-release`, which branches from `base-v1.0.1`: [run 50540414648](https://github.com/mleager/Ecom-Base/actions/runs/50540414648) passed the unchanged test suite (`go`, `integration --race`, `frontend`) and published `ghcr.io/mleager/ecom-cicd-faulty-release:1.0.0@sha256:208eb608…`. `make promote-verify` passed all six checks on it: the fault is in runtime behaviour, so only the canary can catch it.

The variant was first published as `ecom-cicd-errors` and renamed to match its scenario ([ADR-0002](adr/0002-fault-variant-images.md), Update 2026-12-19). The code is the same, and the runs below were re-recorded with the new image; the first runs, on 2026-12-17 and 2026-12-19, are in Git history.

**The fault.** Product detail re-checks the stored description before serving it, through a 512-byte buffer, and returns 500 when the description doesn't fit. 8 of the lab's 42 visible products have one (1,176–1,339 bytes); no Ecom-Base test or fixture reaches the branch. The response is unchanged: the first design added a `summary` field, but the unchanged suite pins the product-detail shape (an integration test decodes it strictly, a frontend test pins its schema), so that version failed.

### Three runs (FR-045, NFR-004, NFR-005)

Each run: `make scenario-run SCENARIO=faulty-release`, on 2026-12-19 (UTC). Evidence in [`evidence/`](../evidence/).

| Run | Mode | `canary-error-ratio` (both failed) | Detection | Canary share before the abort | Checks |
|---|---|---|---|---|---|
| [21:29:28](../evidence/20261219T212928Z-faulty-release/summary.md) | local | 0.097, 0.096 | 90 s | 18.8% | 6 of 6 |
| [21:33:56](../evidence/20261219T213356Z-faulty-release/summary.md) | local | 0.110, 0.102 | 90 s | 18.9% | 6 of 6 |
| [21:40:11](../evidence/20261219T214011Z-faulty-release/summary.md) | gitops | 0.128, 0.099 | 90 s | 19.8% | 6 of 6 |

![Faulty release: canary 5xx ratio against its limit, with the abort marked](images/faulty-release.svg)

- **Detection (NFR-004, ≤ 5 min):** 90 s from the first ready canary pod to the abort in every run: the 1-minute initial delay, then two failed measurements 30 s apart (`failureLimit: 1`).
- **Limited impact (NFR-005, about 20%):** 18.8–19.8% of requests reached the canary before the abort. One pod of five is 20%; Kubernetes balances connections, not requests, so the share varies a little.
- **Containment:** after every abort, all running pods were on 1.0.1 and the stable 5xx ratio was 0 over the next 91–92 s.
- **Service-wide guard:** `service-error-ratio` reached 0.009–0.014 while the canary failed, below its 0.02 limit. The canary's errors alone come close to it, so a faulty release with a higher error rate would trip the service guard too; either aborts.

### Through the real pipeline (gitops run)

| Time (UTC) | Event |
|---|---|
| 21:41:37 | [promote run 50543270187](https://github.com/mleager/CICD-Recovery/actions/runs/50543270187) started; `verify` passed in 24 s |
| 21:42:28 | `production` approved; `open-pr` opened [PR 23](https://github.com/mleager/CICD-Recovery/pull/23) |
| 21:43:23 | PR 23 merged (`4a35df0`) after its `ci` run passed |
| 21:44:49 – 21:44:58 | Argo CD synced `4a35df0` |
| 21:45:00 | First canary pod ready |
| 21:46:00, 21:46:30 | `canary-error-ratio` failed (0.128, 0.099); the Rollout aborted |
| 21:46:40 | `deployment-events` opened revert [PR 24](https://github.com/mleager/CICD-Recovery/pull/24) (milestone 8) |
| 21:58:27 | PR 24 merged (`2daff9e`) after its `ci` run was approved and passed |
| 21:59:50 – 21:59:58 | Argo CD synced the revert; Healthy on 1.0.1 1 s later, since 1.0.1 was still the stable ReplicaSet |

Until the revert merged, `main` named the bad digest and the Application stayed `Degraded` while stable pods served every request. The revert PR opened on its own 10 s after the abort; only the merge waited for a person.

## Milestone 7: failing health checks

A configuration-only change (FR-014) points the API's CA bundle at `lab-untrusted-ca`: a valid CA that `lab-up` creates in cert-manager, which didn't issue PostgreSQL's certificate. The image is unchanged, so no test in either repository sees it. The canary pod starts and `/health/live` returns 200, but `/health/ready` fails `verify-full` and returns 503 (FR-024, FR-042).

### Three runs (FR-042)

Each run: `make scenario-run SCENARIO=failing-health`, on 2026-12-18 (UTC). Evidence in [`evidence/`](../evidence/).

| Run | Mode | Canary pod ready | Requests to the canary | Abort after the pod was created | Stable 5xx ratio | Checks |
|---|---|---|---|---|---|---|
| [22:41:29](../evidence/20261218T224129Z-failing-health/summary.md) | local | never | 0 | 301 s | 0 | 8 of 8 |
| [22:49:57](../evidence/20261218T224957Z-failing-health/summary.md) | local | never | 0 | 301 s | 0 | 8 of 8 |
| [23:01:57](../evidence/20261218T230157Z-failing-health/summary.md) | gitops | never | 0 | 301 s | 0 | 8 of 8 |

![Failing health: requests to the stable pods and none to the canary, until the progress deadline](images/failing-health.svg)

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

With a status-only token in the cluster (SEC-009), Argo CD posts a `deploy/production` commit status on every synced commit, and the `deployment-events` workflow records each one as a GitHub Deployment and opens a revert PR after a failure (FR-026, FR-027, FR-032; [ADR-0010](adr/0010-deployment-events-via-commit-statuses.md)). Two gitops runs on 2026-12-19 (UTC), one per scenario; the faulty-release one is milestone 6's gitops run, re-recorded with the renamed image. Evidence, with the GitHub record in `github.json`: [faulty release](../evidence/20261219T214011Z-faulty-release/summary.md), [failing health](../evidence/20261219T005704Z-failing-health/summary.md).

| | Faulty release | Failing health |
|---|---|---|
| Change | [PR 23](https://github.com/mleager/CICD-Recovery/pull/23), `promote` of `ecom-cicd-faulty-release` 1.0.0 | [PR 20](https://github.com/mleager/CICD-Recovery/pull/20), `databaseCAConfigMap: lab-untrusted-ca` |
| Abort | `canary-error-ratio` 0.128, 0.099; 90 s after the canary was ready | Progress deadline; the canary was never ready and served no requests |
| Statuses on the change | `pending` 21:44:50, `failure` 21:46:30 (same second as the abort) | `pending` 00:59:26, `failure` 01:04:36 |
| Revert PR opened by `github-actions[bot]` | [PR 24](https://github.com/mleager/CICD-Recovery/pull/24), 10 s after the abort | [PR 21](https://github.com/mleager/CICD-Recovery/pull/21), 12 s after the abort |
| Revert merged (by hand) | 11 min 47 s after it opened | 4 min 19 s after it opened |
| Merge to `Healthy` | 92 s | 29 s |
| Statuses on the revert | `pending`, then `success` 28 s after `Healthy` | `pending`, then `success` 65 s after `Healthy` |
| GitHub Deployments | `in_progress` → `failure`; revert `in_progress` → `success` | Same |
| Checks | 6 of 6 | 8 of 8 |

![Sequence from the faulty-release abort to the revert, with the times from the gitops run](images/abort-to-revert.svg)

- **No person was needed until the merge.** The abort, the failure status, the Deployment record and the revert PR all happened on their own within 12 s. The revert PR's `ci` run waits for **Approve workflows to run**, because it was opened with `GITHUB_TOKEN` ([ADR-0005](adr/0005-promotion-approval-and-gitops.md)).
- **The revert covers configuration too.** PR 21 reverted a values-only change, so the workflow reverts any change to the production values, not only `image.*` (ADR-0010, Update).
- **Merge to `Healthy` is mostly Argo CD noticing the merge** (29–92 s): it polls GitHub rather than receiving a webhook, and the sync itself took about 10 s. The stable ReplicaSet was still there, so no canary was needed.
- **`success` arrives up to a minute late** (28–65 s), as the spike found: the trigger waits 10 s after the sync and is then only checked at the next refresh. The export waits for the last Deployment's final status, so the bundles are complete.
- **The scenario checks now count only this run's AnalysisRuns.** The same image always gives the same pod-template hash, and AnalysisRuns from earlier runs stay in the cluster: the first milestone 8 faulty-release snapshot (with `ecom-cicd-errors`) held five failed runs for that hash, four of them from earlier days. Both `check.sh` files now ignore runs created before the scenario started. Against the saved snapshots, the faulty-release assertion still held (the run created at 00:43:38) and the failing-health one too (no run for its hash).
- **The first post with the real token** was a `success` on `a1f0a17`, the commit already deployed, when `lab-up` turned statuses on at 00:35:38; [run 50419187018](https://github.com/mleager/CICD-Recovery/actions/runs/50419187018) recorded it as a Deployment, so GitHub accepts Deployments for the protected `production` environment from the workflow.

## Milestone 9: unsafe migration

The `cicd-unsafe-migration` variant (FR-043) was published from `variant/cicd-unsafe-migration`, branched from `base-v1.0.1`: [run 50546339595](https://github.com/mleager/Ecom-Base/actions/runs/50546339595) passed the unchanged test suite and published `ghcr.io/mleager/ecom-cicd-unsafe-migration:1.0.0@sha256:158a9ab9…`. Migration 17 renames `products.image_url` to `image_location` in one step, with `MinSchemaVersion` 17 and no `breaks-below`, so `make promote-verify` and the contract guard (FR-015) passed it. The API's JSON is unchanged. The incident is written up in the [postmortem](postmortems/2026-12-20-unsafe-migration.md).

### Three runs (FR-016, FR-043, NFR-004, NFR-005)

Each run: `make scenario-run SCENARIO=unsafe-migration`, on 2026-12-20 (UTC). Evidence in [`evidence/`](../evidence/), with the `compat-check` verdict in `compat-check.json`.

| Run | Mode | `service-error-ratio` (both failed) | Detection | Canary share before the abort | Stable 5xx ratio, incident | Outage, migration to roll forward | Checks |
|---|---|---|---|---|---|---|---|
| [01:11:02](../evidence/20261220T011102Z-unsafe-migration/summary.md) | local | 0.459, 0.671 | 90 s | 17.2% | 0.949 | 4 min 20 s | 9 of 9 |
| [01:19:02](../evidence/20261220T011902Z-unsafe-migration/summary.md) | local | 0.459, 0.668 | 90 s | 20.9% | 0.952 | 4 min 12 s | 9 of 9 |
| [01:28:13](../evidence/20261220T012813Z-unsafe-migration/summary.md) | gitops | 0.452, 0.659 | 90 s | 20.7% | 0.951 | 5 min 48 s | 10 of 10 |

![Unsafe migration: stable 5xx ratio near 0.95 from the migration to the roll forward, canary at 0](images/unsafe-migration.svg)

- **The stable pods failed, not the canary.** `canary-error-ratio` was 0 at every measurement, and `error-ratio-delta` (canary minus stable) about −0.5, then −0.8. Only the service-wide guard failed, 90 s after the canary was ready (NFR-004). The traffic is 95% catalog reads, so the stable pods failed about 95% of requests from the migration on.
- **The abort made it worse.** It sent every request to the stable pods, which stayed ready: readiness compares schema numbers (17 ≥ 16). In effect it was the app rollback FR-043 asks about: every request ran on 1.0.1 code again, and the errors stayed until the roll forward. Merging the revert PR would only have replaced those pods with new 1.0.1 pods, which the `compat-check` probe showed failing the same way.
- **A rollback was refused.** `compat-check` against 1.0.1, on the live schema 17, in every run: labels compatible (nothing was declared), the probe pod ready (200), its catalog list 500. Verdict: incompatible.
- **Roll forward:** `kubectl argo rollouts retry rollout ecom`, then `promote ecom --full`. Healthy on the new release 16 s later in every run, and the 5xx ratio was 0 over the next 121–122 s. `--full` skipped the analysis, which would otherwise have seen the broken stable pods and aborted again.
- **The outage** includes the scenario's fixed 120 s watch after the abort, and in the gitops run 88 s waiting for the revert PR to be closed. After each run the lab went back to 1.0.1 and schema 16 with `make lab-reset-db`, which isn't part of the recovery: 37, 43 and 44 s.

### Through the real pipeline (gitops run)

| Time (UTC) | Event |
|---|---|
| 01:31:54 | [PR 27](https://github.com/mleager/CICD-Recovery/pull/27) merged (`0bf52a5`), opened by `promote` |
| 01:32:49 – 01:32:59 | Argo CD synced `0bf52a5`; the PreSync Job applied migration 17. `deploy/production` pending |
| 01:34:32 | The Rollout aborted; `failure` posted, and the Deployment recorded it 11 s later |
| 01:34:46 | `deployment-events` opened revert [PR 28](https://github.com/mleager/CICD-Recovery/pull/28), 14 s after the abort |
| 01:36:50 | `compat-check`: incompatible |
| 01:38:18 | PR 28 closed without merging |
| 01:38:21 – 01:38:37 | Roll forward; Healthy, and `success` posted on `0bf52a5` |
| 01:41:48 | Baseline restore: PR 28 reopened and merged (`fb982bb`) while automated sync was off |
| 01:42:42 | `lab-reset-db` finished syncing `fb982bb` onto a new database, with statuses paused |
| 01:43:28 | `success` on `fb982bb`, recorded as the latest production Deployment |

The automatic revert PR is right after a faulty release and wrong after a schema change: merging it would have deployed 1.0.1 onto schema 17. Only `compat-check` told the two apart.

**`lab-reset-db` posted false failures.** The first two test resets, on 2026-12-19 in gitops mode, stopped the app while statuses were on: `failure` on `2daff9e` and on `f4f5e93`, and a revert PR ([PR 26](https://github.com/mleager/CICD-Recovery/pull/26), closed unmerged). The reset now pauses statuses until the app is healthy again; the restore above posted only the `success`.

## Milestone 10: expand and contract

The rename from milestone 9, split in two (FR-044). Both variants were published from Ecom-Base tags, branched from `base-v1.0.1`:

| Variant | Migration | `MinSchemaVersion` | `breaks-below` | Release run |
|---|---|---|---|---|
| `cicd-expand` 1.0.0 `sha256:2cafaf45…` | 17: adds `image_location`, backfills it, and a trigger keeps it and `image_url` in step whichever one is written | 17 | none | [50689701619](https://github.com/mleager/Ecom-Base/actions/runs/50689701619) |
| `cicd-contract` 1.0.0 `sha256:e67d1fe8…` | 18: drops the trigger and `image_url` | 18 | 17 | [50692656137](https://github.com/mleager/Ecom-Base/actions/runs/50692656137) |

**The first expand build would have broken at contract.** sqlc expands `RETURNING *` and `sqlc.embed(p)` into explicit column lists when it generates code, so queries written with `*` still named `image_url` and would fail once migration 18 dropped it. A new Ecom-Base test, `TestProductsAfterContract`, drops the column under the expand code and calls every product endpoint; on that build the admin `POST` returned 500. The unused package was deleted and the tag rebuilt with explicit column lists, and the test passes on both variants.

### Three runs (FR-044, FR-015)

Each run: `make scenario-run SCENARIO=expand-contract`, on 2026-12-21 (UTC). Four steps: promote expand, roll back to 1.0.1 (in gitops mode a GitHub Revert PR), promote expand again, promote contract. `check.sh` runs after each step; evidence is per step, with every `compat-check` verdict.

| Run | Mode | Steps promoted | Checks | 5xx ratio, every step | Start to end of step 4 |
|---|---|---|---|---|---|
| [18:07:52](../evidence/20261221T180752Z-expand-contract/) | local | 4 of 4 | 23 of 23 | 0 | 44 min |
| [18:52:56](../evidence/20261221T185256Z-expand-contract/) | local | 4 of 4 | 23 of 23 | 0 | 44 min |
| [20:19:16](../evidence/20261221T201916Z-expand-contract/) | gitops | 4 of 4 | 23 of 23 | 0 | 64 min, including the approvals and merges |

![Expand and contract: requests moving between 1.0.1, expand and contract across four promotions](images/expand-contract.svg)

| Step | Schema after it | What the checks showed, in every run |
|---|---|---|
| 1, 3: expand | 17 | A write to `image_url` reached `image_location`, and a write to `image_location` reached `image_url` (in a rolled-back transaction). `compat-check` accepted 1.0.1 |
| 2: rollback to 1.0.1 | 17 | Healthy on 1.0.1, which reads and writes `image_url` through the trigger |
| 4: contract | 18 | `image_url` gone. `compat-check` refused 1.0.1 by its labels (contract breaks below 17; 1.0.1 has 16) **and** by the probe (catalog list 500), and accepted expand |

No AnalysisRun measurement failed in any step; each step's 5xx window, from the change reaching the Rollout to the checks, was 553–560 s. After each run `lab-reset-db` restored 1.0.1 on schema 16 (40–44 s).

### Through the real pipeline (gitops run)

| Time (UTC) | Event |
|---|---|
| 20:21:05 – 20:21:16 | Step 0: `promote` with `cicd-contract` while 1.0.1 was deployed. `verify` failed in 11 s at the contract guard (FR-015); no PR ([run 50890502101](https://github.com/mleager/CICD-Recovery/actions/runs/50890502101)) |
| 20:25:48 | [PR 31](https://github.com/mleager/CICD-Recovery/pull/31) merged: expand. `success` on `15913fd` at 20:35:21 |
| 20:39:39 | [PR 32](https://github.com/mleager/CICD-Recovery/pull/32), GitHub's Revert of PR 31, merged. `success` on `0ee627b` at 20:50:21 |
| 20:57:36 | [PR 33](https://github.com/mleager/CICD-Recovery/pull/33) merged: expand again. `success` on `c5a76ea` at 21:07:23 |
| 21:11:08 | [PR 34](https://github.com/mleager/CICD-Recovery/pull/34) merged: contract, which `verify` now passed because expand had schema 17. `success` on `3145efd` at 21:22:23 |
| 21:24:12 | Baseline restore: [PR 35](https://github.com/mleager/CICD-Recovery/pull/35) set `image.*` back to 1.0.1 with automated sync off, then `lab-reset-db`. `success` on `6beee3b` at 21:26:07 |

Every merge ended with `success`, and no revert PR was opened. The restore had to be a hand-written PR: a revert of PR 34 would have put expand back, not 1.0.1.

### The guards around it

| Check | Result |
|---|---|
| `promote-verify`, every deployed × incoming pair of 1.0.1, expand and contract (deployed release set in a scratch worktree) | 7 of 9 pass. Refused: contract while 1.0.1 is deployed (FR-015), and 1.0.1 while contract is deployed, a rollback past the contract (added in this milestone) |
| Ecom-Base `check-breaks-below.sh` ([PR 8](https://github.com/mleager/Ecom-Base/pull/8)), run locally against each release tag | Refused `cicd-unsafe-migration-v1.0.0` (migration 17 renames without a trailer). Passed `cicd-contract-v1.0.0` (trailer 17), `cicd-expand-v1.0.0`, `cicd-faulty-release-v1.0.0`, `base-v1.0.0` and `base-v1.0.1` |

**`lab-up` posted a false failure.** Switching the lab to local mode before run 1 upgraded the platform charts while statuses were on; the app was briefly Degraded, `failure` was posted on the last synced commit `fb982bb` at 18:06:33, and `deployment-events` opened revert [PR 30](https://github.com/mleager/CICD-Recovery/pull/30), closed unmerged: merging it would have deployed the unsafe-migration variant. `lab-up` now pauses statuses until the app is healthy, as `lab-reset-db` does; three `lab-up` runs after the fix, across both modes, posted nothing.

## Milestone 11: reviewer walkthrough

Run on 2026-12-22 (UTC) from a fresh clone of `3b5bd0c` in a scratch folder, following only the README, with no GitHub token. The file-watcher limits were already raised, and the tool images were cached from earlier runs.

| Step | Result |
|---|---|
| `make lab-down` | Nothing to delete: the previous lab was already gone |
| `make lab-up` | The lab was up in 197 s, deploying `3b5bd0c` from the in-cluster mirror |
| `make scenario-run SCENARIO=faulty-release` | [Passed](../evidence/20261222T214541Z-faulty-release/summary.md), 6 of 6 checks: aborted on `canary-error-ratio` 90 s after the canary was ready, 18.6% of requests to the canary, stable 5xx ratio 0 afterwards. 4 min 46 s from start to the evidence |

No step needed anything the README doesn't say. The one correction: setup takes about 4 minutes once the images are downloaded, not on the first run, which also downloads them.

## Conclusions

- **The canary contained every runtime fault it could see.** Both releases with a ready canary were aborted 90 s after it was ready, with about a fifth of requests exposed, and the failing-health canary never served a request.
- **Promotion refuses what can be known before deploying.** Wrong digests, tag-only references, missing provenance and a contract release before its expand were all stopped in `verify`, with no PR.
- **Rolling back is not always right.** After the unsafe migration, the automatic revert PR would have kept the outage. `compat-check` told the cases apart, and expand and contract removed the problem rather than detecting it.
- **A person is needed only for merges and approvals.** The abort, the failure record and the revert PR took 12 s or less, with no one involved.

## Limitations

| Limitation | Effect |
|---|---|
| One workstation, about 20 requests/s | The thresholds are calibrated for this load. A latency regression below 75 ms passes ([calibration](#thresholds-after-calibration)) |
| Built faults | Each variant has one clear fault. Real releases fail in noisier ways, and the error-ratio limits haven't been tried against a fault rate near them |
| Three runs per scenario | Results are ranges, not statistics |
| kind on one host | No node failures, real load balancers or multiple zones |
| Argo CD polls GitHub | 18–83 s between a merge and the sync. A webhook needs the cluster reachable from GitHub, which this lab avoids |
| Merge times wait for a person | Recovery is measured from the merge; the time the revert PR waited for approval and merge isn't part of it |
| Readiness checks schema numbers, not queries | Pods stayed ready on a schema they couldn't read (milestone 9). The fix belongs in Ecom-Base |

## Improvements

| Improvement | Why | Status |
|---|---|---|
| A `rollbackWindow` on the Rollout, so a rollback to a recent revision skips the canary steps | NFR-006 after a full promotion (10 min 42 s). It trades the analysis of a known release for speed | Proposed; needs an ADR and a run to measure |
| Pause for a person, not abort, when only `service-error-ratio` fails and the canary is better than stable | Milestone 9: the abort sent every request to the broken stable pods | Proposed in the [postmortem](postmortems/2026-12-20-unsafe-migration.md#action-items); changes that scenario's outcome |
| Schema-aware readiness in Ecom-Base | Pods can't be ready on a schema their queries can't use | Proposed for Ecom-Base ([recommendation](postmortems/2026-12-20-unsafe-migration.md#recommendation-for-ecom-base-schema-aware-readiness)) |
| An Argo CD webhook in a real cluster | Removes most of the merge-to-sync delay | Not possible in this lab; see DEPLOYMENT.md |
