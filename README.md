# Commerce Reliability Lab: Project 2, CI/CD recovery

> **Status: design accepted, implementation in progress.** `make lab-up` brings up the store on the release `main` names (1.0.1) through Argo CD, with a catalog and steady test traffic. Every release goes out as a canary that Prometheus analysis promotes, pauses or aborts, and a Grafana dashboard shows it. Releases reach production through `promote`: verification, an approval, then a PR; 1.0.1 went that way. **Faulty release:** `make scenario-run SCENARIO=faulty-release` sends a release with a data-dependent bug through the canary; the analysis aborted it 90 s after the canary was ready in all three recorded runs, with the canary taking about 20% of requests. **Failing health checks:** `make scenario-run SCENARIO=failing-health` sends a configuration-only change with the wrong database CA; the canary was never ready and served no requests, and the progress deadline aborted it 301 s after the pod was created in all three recorded runs. **Deployment events:** in gitops mode, Argo CD posts each deployment's outcome to GitHub as a commit status, a workflow records it as a GitHub Deployment, and after an abort it opens the revert PR within 15 s. The unsafe-migration scenario is next. [RESULTS.md](docs/RESULTS.md) has the lab's measurements. See [docs/](docs/README.md).

A release passes every test, then fails real requests. This project builds the delivery pipeline that catches that on its own: it ships approved image digests through GitOps, exposes each release to a small share of traffic first, compares the new pods with the old ones using the application's own metrics, and aborts automatically when the new version is worse. It also shows when rolling back is *not* enough, because the database has already moved on.

Every incident here is a deliberate simulation in a local kind cluster.

## How it works

| Stage | Where | What happens |
|---|---|---|
| Build | [Ecom-Base](https://github.com/mleager/Ecom-Base) | A release tag runs the tests, builds the image, scans it with Trivy, attests its provenance and pushes it to GHCR |
| Promote | This repo | A workflow verifies the digest, waits for approval, then opens a pull request that changes the deployed digest |
| Deploy | kind + Argo CD | Merging the PR changes the desired state. Argo CD runs the migration Job, then hands the new version to Argo Rollouts |
| Analyse | Argo Rollouts + Prometheus | Canary vs stable: 5xx ratio and p95 latency, plus a service-wide error guard |
| Contain | Argo Rollouts | A failed analysis or a canary that never becomes ready aborts the rollout; stable keeps serving |
| Recover | This repo | A revert PR restores the previous digest, after a schema compatibility check |

## Scenarios

| Scenario | Fault | Expected outcome |
|---|---|---|
| Faulty release | `ecom-cicd-faulty-release` variant image | Analysis fails and the rollout aborts automatically |
| Failing health checks | A configuration change: the wrong database CA | The canary never becomes ready and the progress deadline aborts |
| Unsafe migration | `ecom-cicd-unsafe-migration` variant image | Rolling back the code doesn't help; the recovery is operational |
| Expand and contract | `ecom-cicd-expand`, then `ecom-cicd-contract` | The schema changes with no errors, and rolling back stays safe |

## Run the lab

You need Linux with Docker, kind (the version in [versions.env](versions.env)), `make`, `git`, `jq`, `openssl` and `curl`. Every other tool runs from a pinned image. Your own `kubectl` is optional.

```bash
make lab-limits                        # once after each reboot; asks for sudo
make lab-up                            # create everything, deploy the store and start test traffic; safe to run again
make ui                                # open Argo CD, Grafana, Prometheus and Mailpit
export KUBECONFIG="$PWD/.cache/kubeconfig"
kubectl get nodes
make lab-down                          # removes the whole lab
make test                              # this repository's checks; needs no lab
```

`make lab-limits` raises two Linux file-watcher limits, because the three nodes share the machine's limits and can run out ("too many open files"). It writes no file, so a reboot restores the defaults and breaks a lab that is still there: run `make lab-limits`, `make lab-down` and `make lab-up`. `make lab-up` stops when the limits are too low.

**No GitHub account or token is needed.** By default the lab deploys the checked-out commit from a Git mirror inside the cluster, and every scenario, check and evidence export works. `LAB_MODE=gitops` deploys `main` from GitHub instead, for the maintainer: with a status-only token (`GITHUB_STATUS_TOKEN`, see [ROLLBACK_PLAN.md](docs/ROLLBACK_PLAN.md#status-token)) it also produces the commit statuses, GitHub Deployments and automatic revert PRs that you can see in this repository's history.

The store is at https://localhost:8443. Its certificate comes from the lab's own CA, so the browser warns about it. Argo CD deploys the **commit you have checked out**, so uncommitted changes to the app's chart or values don't count.

## Planned commands

```bash
make scenario-run SCENARIO=faulty-release
make scenario-run SCENARIO=failing-health
```

## Stack

GitHub Actions · GHCR · Trivy · kind · Helm · Argo CD · Argo Rollouts · Prometheus · Grafana · cert-manager

## Related projects

- **Project 1, [Ecom-Base](https://github.com/mleager/Ecom-Base):** the application and its release images.
