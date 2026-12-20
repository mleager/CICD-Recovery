# Architecture

**Status:** Design accepted (2026-12-11). The requirements are in [PRD.md](PRD.md). The reasoning behind each decision is in [adr/](adr/).

## System context

Two repositories, one registry and one local cluster. Nothing in GitHub can reach the cluster: the cluster pulls everything it runs.

```mermaid
flowchart LR
  dev([Maintainer]) -->|tag| eb
  dev -->|start, approve, merge| cr

  subgraph eb[Ecom-Base repo]
    rel[release workflow<br/>test, build, scan,<br/>attest, push]
  end

  rel -->|image + attestation| ghcr[(GHCR<br/>ecom-&lt;variant&gt;@sha256)]

  subgraph cr[02-cicd-recovery repo]
    promo[promotion workflow<br/>verify, approve] -->|opens| pr[pull request<br/>new digest]
    pr -->|required checks, merge| main[(main)]
  end

  ghcr -.->|verify digest,<br/>labels, provenance| promo

  subgraph kind[kind cluster on the workstation]
    argocd[Argo CD] --> ro[Argo Rollouts]
    ro --> app[ecom pods]
    prom[Prometheus] --> ro
  end

  main -.->|pull| argocd
  ghcr -.->|pull image| app
```

| Element | Responsibility | Owned by |
|---|---|---|
| Ecom-Base release workflow | Turns a tag into a tested, scanned, attested image in GHCR ([ADR-0001](adr/0001-build-in-ecom-base-deliver-here.md)) | Ecom-Base |
| GHCR | Stores every app and fault-variant image, one image repository per variant ([ADR-0002](adr/0002-fault-variant-images.md)) | Ecom-Base publishes; everyone pulls |
| Promotion workflow | Verifies an image, waits for approval, opens the digest pull request ([ADR-0005](adr/0005-promotion-approval-and-gitops.md)) | This repo |
| `main` | The desired state of the cluster: chart, values, image digest | This repo |
| Argo CD | Makes the cluster match `main` | This repo (configuration) |
| Argo Rollouts and Prometheus | Run the canary, measure it, abort it ([ADR-0006](adr/0006-replica-canary-with-prometheus-analysis.md)) | This repo |

## Delivery flow

```mermaid
sequenceDiagram
  autonumber
  actor M as Maintainer
  participant EB as Ecom-Base release
  participant G as GHCR
  participant P as Promotion workflow
  participant R as This repo (main)
  participant A as Argo CD
  participant RO as Argo Rollouts
  participant PR as Prometheus

  M->>EB: push tag cicd-faulty-release-v1.0.0
  EB->>EB: tests, build, release checks, Trivy
  EB->>G: push image, attestation; GitHub Release records digest
  M->>P: start (repository, version, digest)
  P->>G: digest matches tag? labels? provenance? rescan
  P-->>M: waiting for production approval
  M->>P: approve
  P->>R: open PR: values digest bump
  R->>R: required checks (render, schema, digest policy)
  M->>R: merge
  A->>R: detects new commit
  A->>A: PreSync: migrate up (new image)
  A->>RO: apply Rollout with new digest
  loop each canary step
    RO->>PR: analysis queries (canary vs stable)
    PR-->>RO: pass / fail / inconclusive
  end
  alt analysis passes
    RO->>RO: promote to 100%
  else fails or deadline missed
    RO->>RO: abort, stable serves 100%, Rollout Degraded
    A-->>R: commit status failure (ADR-0010)
    R->>R: workflow opens revert PR (FR-027)
    M->>R: merge revert
  end
```

## Cluster

One kind cluster: a control-plane node and two worker nodes. Who installs what is decided in [ADR-0007](adr/0007-platform-by-script-app-by-argocd.md).

```mermaid
flowchart TB
  host([Host: https://localhost:8443]) --> svc

  subgraph ns_app[namespace ecom: application]
    svc[Service ecom] --> stable[stable pods]
    svc --> canary[canary pod]
    mig[[PreSync Job: migrate up]]
  end

  subgraph ns_data[namespace ecom: data, installed by lab-up]
    pg[(PostgreSQL StatefulSet<br/>TLS, PVC)]
    mail[Mailpit]
    boot[[Job: db-bootstrap]]
  end

  subgraph ns_lab[namespace lab]
    traffic[traffic generator]
  end

  subgraph ns_plat[platform namespaces]
    argocd[argocd]
    rollouts[argo-rollouts]
    mon[monitoring: Prometheus, Grafana]
    cm[cert-manager: lab CA]
  end

  traffic --> svc
  stable & canary --> pg
  stable & canary --> mail
  mig --> pg
  boot --> pg
  mon -->|scrape :9464| stable & canary
```

| Component | Role | Managed by |
|---|---|---|
| `ecom` Rollout | The application pods: 5 replicas, production mode, `METRICS_ADDR` on 9464 | Argo CD (app chart) |
| `migrate` Job | `migrate up` with the new image, as a PreSync hook ([ADR-0008](adr/0008-migrations-as-presync-hook.md)) | Argo CD (app chart) |
| AnalysisTemplates | Canary vs stable 5xx ratio and p95 latency, plus a service-wide 5xx guard | Argo CD (app chart) |
| PostgreSQL 16 | Data, TLS with a cert-manager certificate, persistent volume | `lab-up` (data chart), **not** the app |
| `db-bootstrap` Job | Creates the migrator and runtime roles once, using the binary in the release image | `lab-up` |
| Mailpit | Captures all mail over STARTTLS | `lab-up` |
| cert-manager | A lab CA issuing certificates for the API, PostgreSQL and Mailpit ([ADR-0009](adr/0009-cert-manager-lab-ca.md)) | `lab-up` |
| Prometheus, Grafana | Scrape the pods, answer analysis queries, show the dashboard | `lab-up` |
| Traffic generator | Steady browse and guest-cart traffic to the Service | `lab-up` |

Access from the host: kind maps `localhost:8443` to the `ecom` Service, so the browser origin is `https://localhost:8443`, matching `FRONTEND_ORIGIN`. Argo CD, Grafana, Prometheus and Mailpit are reached with `kubectl port-forward` only.

## State: what a rollback changes and what it doesn't

The central idea of the unsafe-migration scenario is that three kinds of state change at different speeds.

| State | Where it lives | Changed by | Undone by an app rollback? |
|---|---|---|---|
| Desired version | Git (`main`): chart, values, digest | Merged pull requests | Yes: the revert is a new commit |
| Running version | Rollout ReplicaSets in the cluster | Argo CD and Argo Rollouts | Yes, within minutes |
| Schema and data | PostgreSQL volume | The `migrate` Job, forward only | **No.** Nothing in this pipeline reverses a migration. That needs a forward migration or a database restore (Project 3). |

So rolling back to release N−1 is safe only if N−1 works against the schema that is now in place. Ecom-Base supports this by design:

- **Readiness accepts a minimum schema version.** The `MinSchemaVersion` of release 1.0.0 is 16, and the release runs against any schema at 16 or above.
- **Migrations are expand-then-contract.**

That same readiness rule is why an unsafe contract migration is dangerous: the old pods still report ready while their queries fail. Health checks can't see the problem; the error-ratio analysis can.

## How each scenario plays out

| Scenario | Fault comes from | What contains it | Recovery |
|---|---|---|---|
| Faulty release | `ecom-cicd-faulty-release`, a fault variant | Canary analysis fails on the 5xx ratio and the rollout aborts | Revert PR; nothing to do in the database |
| Failing health checks | A configuration PR, such as the wrong database CA | Readiness keeps the canary out of the Service and the progress deadline aborts | Revert PR |
| Unsafe migration | `ecom-cicd-unsafe-migration`: a contract migration together with new code | Only the service-wide guard notices, because the *stable* pods are the ones failing; the abort makes it worse | Operational: `compat-check` refuses the rollback, so roll forward ([ROLLBACK_PLAN.md](ROLLBACK_PLAN.md#unsafe-migration)) |
| Expand and contract | `ecom-cicd-expand`, then `ecom-cicd-contract` | Nothing fails; both canaries pass | Rolling back stays safe at each step |

## Trust boundaries

| Boundary | Crossing | Control |
|---|---|---|
| GitHub → cluster | None. The cluster pulls from the public Git repository and public GHCR | No cluster credentials exist outside the workstation (SEC-001) |
| Cluster → GitHub | Commit statuses on this repository (optional) | A fine-grained token that can only write statuses (SEC-009, [ADR-0010](adr/0010-deployment-events-via-commit-statuses.md)) |
| Ecom-Base → this repo | An image digest | Digest, label and provenance verification before approval (SEC-004) |
| Maintainer → `main` | Environment approval, then merge | Required checks; the PR carries the verification summary (FR-011–FR-013) |
| Host → cluster | `localhost:8443` only | TLS from the API itself; the other UIs are reached by port-forward |
| Pods → PostgreSQL | TLS `verify-full` | NetworkPolicy allows only the API and the migrate Job; separate database roles (SEC-006, SEC-008) |

## Architectural trade-offs

| Choice | Why | Trade-off accepted |
|---|---|---|
| Pull-based GitOps (Argo CD) rather than CI running `helm upgrade` | No cluster credentials in CI; Git is the audit log of desired state | A rollback is a commit, so it's slower than `kubectl rollout undo` |
| Canary by replica count rather than through a traffic router | No ingress controller or mesh to install and explain; the analysis is the interesting part | The canary share is coarse (1 pod out of 5 means about 20%) |
| The database is outside the app's Argo CD application | An app sync or rollback can never touch the data | Two install paths: the script and Argo CD |
| One environment (`production`), no staging | The scenarios need only the environment that receives traffic; a staging copy adds little to a single-cluster lab | Promotion isn't shown across environments |

## Resolved questions (2026-12-11)

| Question | Decision |
|---|---|
| Environments | `production` only. A `dev` namespace can be added later with its own values file and the same promotion path |
| Cluster token for automatic revert and GitHub status | Planned now: a fine-grained PAT with Commit statuses: Read and write only, on this repository; optional for reviewers ([ADR-0010](adr/0010-deployment-events-via-commit-statuses.md), SEC-009) |
| CI scope in Ecom-Base | Go checks, unit and integration tests, plus frontend type check and unit tests, on every release tag. The 348 browser tests run from a manual `workflow_dispatch` (FR-005) |
| How the errors variant fails | A **data-dependent bug**: a plausible refactor on a hot read path, such as product detail, fails for catalog data the test fixtures don't contain. The lab catalog includes such products, so the error rate follows the share of traffic that touches them. The exact trigger is chosen in RELEASE_STRATEGY.md after reading Ecom-Base's test coverage, and the variant's release run must pass the full suite unchanged |
