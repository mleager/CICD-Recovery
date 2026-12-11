# ADR-0007: The lab script installs the platform; Argo CD manages only the application

**Status:** Accepted (2026-12-11)

## Context

The cluster needs Argo CD, Argo Rollouts, cert-manager, Prometheus and Grafana, PostgreSQL, Mailpit and a traffic generator, plus the application itself. Everything could be managed by Argo CD ("app of apps"), or only the application.

## Decision

- **`make lab-up` installs the platform and data with Helm,** using pinned chart versions and images pinned by digest: kind, cert-manager and the lab CA, Argo CD, Argo Rollouts, Prometheus and Grafana, PostgreSQL with `db-bootstrap`, Mailpit and the traffic generator.
- **Argo CD manages exactly one Application:** the `ecom` chart, with the `production` values from `main`.
- **PostgreSQL is deliberately outside that Application.**

## Alternatives

- **App of apps.** Fully GitOps, but setup is slower and harder to debug. Platform changes would then go through the same PRs as app releases, which muddies the deployment record the scenarios depend on.

## Rationale

- The scenarios are about application releases, so Argo CD's history should contain only those.
- Keeping the database out of the app sync makes the "app rollback is not database recovery" point structural: no sync, prune or rollback can touch the data.

## Consequences

- Platform upgrades are a script change, not a pull request.
- `lab-up` must be idempotent: rerunning it converges, and never recreates the database.

## Risks

- The platform could drift from the script. Mitigation: `lab-up` uses `helm upgrade --install` with pinned versions, and `make test` checks the rendered output.
