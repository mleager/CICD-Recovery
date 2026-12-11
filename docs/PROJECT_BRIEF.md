# Project brief

**Status:** Design accepted (2026-12-11).

## Company context

The fictional company runs the Commerce Reliability Lab store: customer accounts, guest checkout, a catalog with limited stock, and order history. The application is Project 1, [Ecom-Base](https://github.com/mleager/Ecom-Base). It ships as one container image that holds the Go API, the built React app, and the `migrate`, `db-bootstrap`, `reconcile` and `maintain` commands. Release 1.0.0 is `ghcr.io/mleager/ecom-base:1.0.0`, pinned by digest.

The engineering team releases often. Each release passes unit, integration and browser tests before it ships.

## The problem

Tests prove that the code does what its authors expected. They don't prove that a release behaves under real traffic, real configuration and a real database schema. In practice that gap lets through:

- **Faulty releases**: some requests fail, or get slower, only under production conditions.
- **Configuration that breaks health**: a release with wrong settings never becomes ready.
- **Unsafe migrations**: a schema change breaks the release that is already running. After that, rolling the code back no longer restores service.

At the moment a deploy replaces every instance at once, and only a person watching graphs can notice a regression and decide what to do. The impact of a bad release is therefore 100% of traffic for as long as detection and a manual rollback take.

## Business impact

- A faulty release that fails checkout requests loses orders and damages trust. Unlike a failed browse, a failed checkout costs money.
- A rollback done without understanding the schema can turn a partial outage into a total one.
- Nobody can reconstruct after the fact who approved a release, what exactly was deployed, or when the system noticed a regression. Postmortems turn into guesswork.

## Engineering assignment

Build a delivery pipeline that:

1. **Only deploys approved, verified artifacts.** That means an exact image digest from GHCR, with provenance and a security scan, approved by a person before it can reach the cluster.
2. **Releases gradually.** A new version gets a small share of traffic first.
3. **Detects regressions automatically**, using the metrics built into the application release: error ratio and latency, canary compared with stable.
4. **Contains bad releases by itself.** It aborts the rollout and keeps the previous version serving, with no person in the loop.
5. **Supports rollback to a compatible version**, and explains when a rollback is unsafe because the database has moved on.
6. **Records every deployment event**, so an incident can be reconstructed from evidence.

Each part is demonstrated with deliberately staged failures in a local lab.

## Constraints

- **No application code changes** (master context §2.4). Faults come from configuration first. When a fault has to live in the code, it ships as a prebuilt fault-variant image, built from a tag in Ecom-Base (see [ADR-0002](adr/0002-fault-variant-images.md)).
- **Local only, no cloud cost.** Kubernetes runs in kind on one workstation ([ADR-0004](adr/0004-kind-only.md)).
- **Production mode.** The image runs exactly as it would in production: TLS to the API, verified TLS to PostgreSQL, SMTP over STARTTLS to a local Mailpit ([ADR-0003](adr/0003-production-mode.md)).
- **Pinned everything.** Images are pinned by digest, and charts and tools by exact version.
- **Proportionate scope.** The project includes only what rollout analysis needs: Prometheus, plus Grafana for the failure graphs. The full observability stack belongs to Project 4.

## Assumptions

- Ecom-Base 1.0.0's telemetry is sufficient: `http_server_request_duration_seconds` with route and status-class labels, `/health/live` and `/health/ready`. These are defined by its observability contract version 1.
- GitHub (Actions, Environments, GHCR) is available, and both repositories are public. Public repositories get Environment required reviewers for free.
- One person is both author and approver. The approval design has to work for a single maintainer ([ADR-0005](adr/0005-promotion-approval-and-gitops.md)).

## Expected outcome

A reviewer can clone this repository and run four commands: `make lab-up`, `make test`, `make scenario-run SCENARIO=<name>` and `make lab-down`. For each scenario they then see:

- the bad release reaching only a fraction of traffic
- automatic detection and abort
- the recovery
- an evidence bundle: pipeline logs, digests, analysis results, graphs and a timeline

## Scope boundaries

| In scope | Out of scope (and where it belongs) |
|---|---|
| A release workflow in Ecom-Base (test, scan, build, attest, publish) | Changing Ecom-Base application code; faults live only in variant images |
| Promotion, GitOps deployment, canary analysis, abort, rollback, event records | EKS or any cloud runtime |
| Prometheus and Grafana for rollout analysis | Tempo, Loki, alerting and SLOs (Project 4) |
| Explaining app rollback vs database recovery | Backups and point-in-time restore (Project 3) |
| Kubernetes secrets generated by the lab | Secret managers, policy engines, security audit (Project 5) |
| A synthetic traffic generator so canaries see traffic | Load testing and capacity work (Project 4) |
