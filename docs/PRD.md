# Requirements

**Status:** Design accepted (2026-12-11). The business context is in [PROJECT_BRIEF.md](PROJECT_BRIEF.md).

- **Identifiers are stable.** A requirement is never renumbered. A dropped one is marked *Withdrawn*.
- **Priorities:** **Must** is needed for the project to be complete. **Should** is planned, and dropped only with a recorded reason. **Could** is a stretch goal.
- **"Source"** points at the master context's Project 2 requirements (§6.3), numbered 1–10.

## Functional requirements

### Build and publish (in Ecom-Base, [ADR-0001](adr/0001-build-in-ecom-base-deliver-here.md))

| ID | Requirement | Priority | Source |
|---|---|---|---|
| FR-001 | Pushing an annotated tag `base-v<version>` or `<variant>-v<version>` to Ecom-Base starts a release workflow. The workflow runs the Go checks and unit tests, the Go integration tests against a real PostgreSQL, and the frontend type check and unit tests. Any failure stops the release. | Must | 1 |
| FR-002 | The built image is scanned with Trivy. The release fails on a fixable CRITICAL finding, and the full report is uploaded to GitHub code scanning. | Must | 2 |
| FR-003 | The image is built with the existing Dockerfile and checked by `release-evidence.sh`: user 65532, OCI labels, the `io.github.mleager.ecom.variant` label, and a `DESCRIPTION` for every fault variant. | Must | 3 |
| FR-004 | The image is pushed to `ghcr.io/mleager/ecom-<variant>:<version>`, never as `latest`. The workflow attaches a build-provenance attestation, publishes a GitHub Release that records the digest, and fails if the version tag already exists in GHCR. | Must | 4 |
| FR-005 | The browser test suite (348 tests) runs from a manually triggered workflow (`workflow_dispatch`) in Ecom-Base, not on every release. | Must | 1 |
| FR-006 | The release workflow labels each image with `schema.latest`, `schema.minimum` and, when the author declares it, `schema.breaks-below` ([PIPELINE_DESIGN.md](PIPELINE_DESIGN.md#schema-labels)). | Must | 9 |

### Promote (in this repository)

| ID | Requirement | Priority | Source |
|---|---|---|---|
| FR-010 | A manually started promotion workflow takes an image repository, version and digest. It confirms that the digest exists in GHCR and matches the version tag, that the labels match the inputs, and that the provenance attestation verifies against the Ecom-Base repository. It then scans the image again. It refuses tags without a digest and `latest`. | Must | 5 |
| FR-011 | After verification, the workflow waits for approval through the `production` GitHub Environment (required reviewer) before it changes anything. | Must | 5 |
| FR-012 | After approval, the workflow opens a pull request that changes only the environment's image values (repository, version, digest, variant). The PR body carries the verification summary and the approver. | Must | 5 |
| FR-013 | Pull requests must pass required checks before merge: chart rendering, schema validation, lint, and a policy check that every image is pinned by digest. | Must | 5 |
| FR-014 | A configuration-only change (no new image) goes through the same pull request path and checks. | Must | 5 |
| FR-015 | Promotion refuses an image whose declared `schema.breaks-below` is higher than the `schema.latest` of the release now deployed. A contract migration can't ship before the release that tolerates it. It also refuses an image whose `schema.latest` is below the deployed release's `schema.breaks-below`: a promotion that rolls back past a contract ([ROLLBACK_PLAN.md](ROLLBACK_PLAN.md#compatibility-check)). | Should | 9 |
| FR-016 | `make compat-check` decides whether a rollback target works on the live schema, using image schema labels and the deployment history in Git. | Must | 9 |

### Deploy and observe

| ID | Requirement | Priority | Source |
|---|---|---|---|
| FR-020 | Argo CD keeps the application in the cluster equal to `main`. It syncs automatically and reverts manual drift. | Must | 5 |
| FR-021 | Database migrations run as a one-off Job with the new image before any new pod starts. A failed migration stops the sync, so the new pods never start. | Must | 5, 9 |
| FR-022 | The application is deployed as an Argo Rollouts canary. Traffic moves to the new version in steps, with pauses between them. | Must | 6 |
| FR-023 | During the canary, a background analysis compares canary pods with stable pods using the application's metrics: the 5xx ratio and p95 latency. It also checks a service-wide 5xx ratio. Without a minimum request count, the result is inconclusive, never a pass. | Must | 7 |
| FR-024 | Readiness gates traffic and liveness restarts hung pods, using the release's `/health/ready` and `/health/live`. A canary that isn't ready by its progress deadline aborts the rollout. | Must | 7, 8 |
| FR-025 | A failed analysis or a missed progress deadline aborts the rollout automatically. Traffic returns to the stable version with no person involved. | Must | 8 |
| FR-026 | Rollback is a revert pull request that restores the previous digest. Before merging, the runbook's compatibility check confirms the target release supports the current schema version. | Must | 9 |
| FR-027 | After an abort, the pipeline opens the revert pull request automatically: a workflow reacts to the `failure` commit status ([ADR-0010](adr/0010-deployment-events-via-commit-statuses.md)). | Should | 9 |
| FR-028 | A synthetic traffic generator in the cluster sends steady browse and guest-cart traffic, so canary analysis always has data. | Must | 7 |
| FR-029 | A Grafana dashboard shows canary and stable error ratio and latency, with the rollout's phases marked. | Must | 7 |

### Record

| ID | Requirement | Priority | Source |
|---|---|---|---|
| FR-030 | Every deployment can be traced back to its pull request, approver, image digest, sync time, analysis results and outcome (promoted, aborted or reverted). | Must | 10 |
| FR-031 | A scenario run exports its evidence to a timestamped folder that outlives the cluster: rollout and analysis objects, Argo CD sync history, Kubernetes events, metric snapshots and a generated timeline. | Must | 10 |
| FR-032 | Argo CD notifications post commit statuses (`deploy/production`) on each synced revision, and a workflow mirrors them into GitHub Deployments ([ADR-0010](adr/0010-deployment-events-via-commit-statuses.md)). | Should | 10 |

### Lab and scenarios

| ID | Requirement | Priority |
|---|---|---|
| FR-040 | `make lab-up` creates the kind cluster and platform and deploys the baseline release. `make test` runs this repository's checks. `make scenario-run SCENARIO=<name>` stages one scenario and verifies its outcome. `make lab-down` removes everything. | Must |
| FR-041 | **Faulty release.** Promote the errors variant, whose data-dependent bug passes the unchanged Ecom-Base test suite but fails requests for some lab catalog data. Analysis fails, the rollout aborts and stable keeps serving. | Must |
| FR-042 | **Failing health checks.** Promote a configuration change that makes readiness fail, such as a wrong database CA. The canary never takes traffic, the progress deadline aborts the rollout and stable keeps serving. | Must |
| FR-043 | **Unsafe migration.** Promote the migration variant, whose contract migration breaks the running release. Show that rolling back the code does not restore service, recover operationally, and record why. | Must |
| FR-044 | **Expand and contract.** Promote the expand variant and then the contract variant. The schema changes with no errors on either side, and rolling back is safe at each step. | Must |
| FR-045 | Each scenario has a scripted check that passes only when the expected outcome happened. | Must |
| FR-046 | The scenarios run in GitHub Actions on a kind cluster, on demand. | Could |

## Nonfunctional requirements

The numbers are **targets**, set before any experiment. [RESULTS.md](RESULTS.md) records what was actually measured.

| ID | Requirement | Priority |
|---|---|---|
| NFR-001 | **No cost.** Nothing runs in the cloud. The lab fits on one workstation, with a target of 8 GiB of memory or less for the cluster. | Must |
| NFR-002 | **Reproducible.** Images, including the kind node image, are pinned by digest. Helm charts, CLIs and GitHub Actions are pinned by exact version or commit SHA. New versions must be at least two weeks old. | Must |
| NFR-003 | **Fast setup.** `make lab-up` takes 10 minutes or less once images are cached. | Should |
| NFR-004 | **Detection.** A faulty release is aborted within 5 minutes of its first canary pod becoming ready. | Must |
| NFR-005 | **Limited impact.** Before the abort, the canary receives no more than about 20% of requests. | Must |
| NFR-006 | **Recovery.** After a revert is merged, every pod runs the previous digest within 5 minutes. | Should |
| NFR-007 | **Clean teardown.** `make lab-down` leaves no cluster, container, volume or Docker network behind. | Must |
| NFR-008 | **Honest evidence.** Results come only from real runs. Simulations are labelled as simulations. | Must |
| NFR-009 | **No personal credentials needed to reproduce.** Every scenario runs without a GitHub token; only the GitHub-side record (FR-027, FR-032) needs one. | Must |

## Security requirements

| ID | Requirement | Priority |
|---|---|---|
| SEC-001 | CI never holds cluster credentials. The cluster pulls from Git and GHCR, and nothing pushes into it. | Must |
| SEC-002 | Workflows declare least-privilege `permissions:` and pin every action to a commit SHA. | Must |
| SEC-003 | Only images pinned by digest can be deployed. A required check rejects tags and `latest`. | Must |
| SEC-004 | Provenance is verified before an image is promoted: the image must have been built by the Ecom-Base release workflow. | Must |
| SEC-005 | Secrets (database passwords, JWT key, SMTP password) are generated by `lab-up` into Kubernetes Secrets. They never appear in Git, in logs or in evidence bundles. | Must |
| SEC-006 | Pods run as non-root, with a read-only root filesystem, no capabilities and seccomp `RuntimeDefault`. The metrics port is reachable only from Prometheus, and NetworkPolicies limit database access to the API and the migration Job. | Must |
| SEC-007 | Production mode throughout: TLS to the API, `sslmode=verify-full` to PostgreSQL, STARTTLS to Mailpit. No mail leaves the cluster. | Must |
| SEC-008 | The migration Job uses the migrator role, and the API uses the least-privilege runtime role. | Must |
| SEC-009 | The only GitHub credential in the cluster is a fine-grained token limited to this repository with **Commit statuses: Read and write**. It can't push, open pull requests or start workflows directly. The lab runs without it. | Must |

## Acceptance criteria per scenario

| Scenario | Passes when |
|---|---|
| Faulty release (FR-041) | The AnalysisRun fails on canary 5xx ratio, the Rollout is `Degraded` (aborted), every serving pod runs the stable digest, and the revert PR restores `Healthy`. NFR-004 and NFR-005 are measured. |
| Failing health checks (FR-042) | The canary pods are never ready and receive no requests. The rollout aborts at its progress deadline. Stable error ratio is unchanged. |
| Unsafe migration (FR-043) | The evidence shows stable pods failing after the migration Job, the app rollback leaving the errors in place, the operational recovery restoring service, and the timeline separating app rollback from database recovery. |
| Expand and contract (FR-044) | No 5xx increase during either step. Rolling back from expand to 1.0.1 is shown to be safe. |

## Out of scope

Changing application code, cloud runtimes, multiple clusters or regions, service meshes and traffic routers (see [ADR-0006](adr/0006-replica-canary-with-prometheus-analysis.md)), blue-green deployment, a staging environment, database backup and restore (Project 3), the full observability stack and alerting (Project 4), secret managers and policy engines (Project 5).
