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
