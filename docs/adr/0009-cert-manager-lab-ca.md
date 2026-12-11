# ADR-0009: cert-manager issues the lab's certificates

**Status:** Accepted (2026-12-11)

## Context

Production mode ([ADR-0003](0003-production-mode.md)) needs certificates:
- the API, for `localhost` and its Service name
- PostgreSQL, for its Service name, verified with `verify-full`
- Mailpit, for STARTTLS

It also needs a CA bundle that all clients trust. Ecom-Base uses `scripts/certs.sh` with OpenSSL for its Compose deployment.

## Decision

- **cert-manager is installed by `lab-up`, with a self-signed root.** That root signs a lab CA `ClusterIssuer`.
- **Each component requests a `Certificate`.** The CA bundle is shared with the pods through a ConfigMap.

## Alternatives

- **An OpenSSL script that writes the certificates into Secrets.** One less controller, but it reimplements issuing and renewal, which Kubernetes teams normally leave to cert-manager.

## Rationale

cert-manager is the standard tool, renews certificates automatically, and makes the failing-health scenario easy to stage: point a release at the wrong CA bundle.

## Consequences

- One more controller in the cluster.
- The private key of the lab CA lives in a cluster Secret and goes away with `lab-down`.

## Risks

- None significant for a disposable lab.
