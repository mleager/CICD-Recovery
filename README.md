# Commerce Reliability Lab: Project 2, CI/CD recovery

A release passes every test, then fails real requests. This project builds the delivery pipeline that catches that on its own: it ships approved image digests through GitOps, exposes each release to a fifth of the traffic first, compares the new pods with the old ones using the application's own metrics, and aborts automatically when the new version is worse. It also shows when rolling back is *not* the answer, because the database has already moved on.

Every incident here is a deliberate simulation in a local kind cluster, and every number below comes from a recorded run. **Status:** milestones 1–10 done, results and documentation in progress ([PROJECT_STATUS.md](docs/PROJECT_STATUS.md)).

![Pipeline from an Ecom-Base release to the cluster and back](docs/images/pipeline.svg)

## Results

Four scenarios, three recorded runs each (two local, one through the real GitHub pipeline). Every run passed its scripted check.

| Scenario | The fault | Caught by | Exposure | Recovery |
|---|---|---|---|---|
| [Faulty release](scenarios/faulty-release/) | A data-dependent bug: product detail returns 500 for 8 of 42 products | Canary 5xx ratio, **90 s** after the canary was ready | 18.8–19.8% of requests | Revert PR opened automatically 10 s after the abort |
| [Failing health](scenarios/failing-health/) | A configuration change trusts the wrong database CA | Readiness: the canary never served a request; aborted after 301 s | 0% | Revert PR opened automatically 12 s after the abort |
| [Unsafe migration](scenarios/unsafe-migration/) | A one-step column rename breaks the *old* pods | Service-wide 5xx guard, 90 s; `compat-check` refused the rollback | The whole service, until the roll forward (4–6 min) | Roll forward; the automatic revert PR would have kept the outage |
| [Expand and contract](scenarios/expand-contract/) | None: the same rename in two releases | Promotion refused contract before expand | No failed request in 4 promotions | Rollback between expand and contract was safe |

![Faulty release: canary 5xx ratio against its limit, with the abort marked](docs/images/faulty-release.svg)

| Target | Measured |
|---|---|
| Detection within 5 min (NFR-004) | 90 s in every run with a ready canary |
| About 20% exposure (NFR-005) | 17.2–20.9% |
| Recovery within 5 min of a revert (NFR-006) | 29–92 s after an abort; **10 min 42 s** after a full promotion, which isn't met ([why](docs/RESULTS.md#recovery-after-a-revert-nfr-006)) |
| Setup within 10 min, cluster within 8 GiB (NFR-003, NFR-001) | 3 min 36 s; 3.5 GiB |

All targets, charts and evidence: [RESULTS.md](docs/RESULTS.md). Raw bundles per run: [`evidence/`](evidence/).

## How it works

| Stage | Where | What happens |
|---|---|---|
| Build | [Ecom-Base](https://github.com/mleager/Ecom-Base) | A release tag runs the tests, builds the image, scans it with Trivy, attests its provenance and pushes it to GHCR |
| Promote | This repo | `promote` verifies the digest, provenance and schema labels, waits for approval, then opens a PR that changes the deployed digest |
| Deploy | kind + Argo CD | Merging changes the desired state. Argo CD pulls it, runs the migration Job, then hands the new version to Argo Rollouts. CI never holds cluster credentials |
| Analyse | Argo Rollouts + Prometheus | Canary against stable every 30 s: 5xx ratio, p95 latency, traffic, and a service-wide error guard |
| Contain | Argo Rollouts | A failed analysis, or a canary that never becomes ready, aborts the release; stable keeps serving |
| Record and recover | GitHub | Argo CD posts the outcome as a commit status; a workflow records a GitHub Deployment and, after a failure, opens the revert PR. `compat-check` says whether that revert is safe |

![Canary steps and outcomes](docs/images/canary-states.svg)

## Run it

You need Linux with Docker, kind (the version in [versions.env](versions.env)), `make`, `git`, `jq`, `openssl` and `curl`. Everything else runs from images pinned by digest. **No GitHub account or token is needed.**

```bash
make lab-limits                              # once after each reboot; asks for sudo
make lab-up                                  # about 4 minutes; the store, its database, and steady test traffic
make scenario-run SCENARIO=faulty-release    # about 5 minutes; writes a bundle to evidence/
make lab-down                                # removes everything
```

The other scenarios are `failing-health` (about 9 minutes), `unsafe-migration` (about 7) and `expand-contract` (about 45). `make ui` opens Argo CD, Grafana and Prometheus; the store is at https://localhost:8443. `make test` runs this repository's checks, the same as CI, without a lab.

By default Argo CD deploys the commit you have checked out, from a Git mirror inside the cluster. `LAB_MODE=gitops` deploys `main` from GitHub instead, which is how the maintainer recorded the pull requests and deployments in this repository's history. Details: [DEPLOYMENT.md](docs/DEPLOYMENT.md).

## Documentation

| Read | For |
|---|---|
| [RESULTS.md](docs/RESULTS.md) | Every target, measurement and chart, with conclusions and limitations |
| [DEPLOYMENT.md](docs/DEPLOYMENT.md) | Setup, deploy, rollback, teardown, and what carries over to a real cluster |
| [ARCHITECTURE.md](docs/ARCHITECTURE.md) | Components, delivery flow, trust boundaries, trade-offs |
| [ROLLBACK_PLAN.md](docs/ROLLBACK_PLAN.md) | Abort, app rollback and database recovery, and when each is wrong |
| [RUNBOOK.md](docs/RUNBOOK.md) | Signals, commands, and recovery for each failure |
| [Postmortem](docs/postmortems/2026-12-20-unsafe-migration.md) | The unsafe-migration incident |
| [docs/](docs/README.md) | Requirements, design, test plan, security, and the ADRs |

## Limitations

- One workstation and about 20 requests/s: the thresholds are calibrated for that load.
- Faults are built for the purpose, one clear fault per variant.
- A rollback after a full promotion takes the whole canary, about 10 minutes.
- Argo CD polls GitHub (no webhook), adding up to a minute after each merge.

More in [RESULTS.md](docs/RESULTS.md#limitations), with proposed improvements.

## Stack

GitHub Actions · GHCR · Trivy · kind · Helm · Argo CD · Argo Rollouts · Prometheus · Grafana · cert-manager · PostgreSQL · k6

## Related projects

- **Project 1, [Ecom-Base](https://github.com/mleager/Ecom-Base):** the application and its release images.
