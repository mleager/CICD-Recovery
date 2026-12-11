# ADR-0004: kind as the only runtime

**Status:** Accepted (2026-12-11). Resolves master context §21.4 for Project 2.

## Context

The project needs Kubernetes for Argo CD and Argo Rollouts. The master context prefers local environments (§19.1) and kind (§4.2). Project 1 already proved AWS deployment, including automatic rollback with the ECS deployment circuit breaker (M17).

## Decision

The lab runs only in a local kind cluster with one control-plane node and two workers. There is no EKS path.

## Alternatives

- **EKS.** Real cloud evidence, but it costs a few dollars a day, takes longer to set up and tear down, and shows nothing about canary analysis that kind doesn't.
- **k3d or minikube.** These would work as well. kind is the master context's choice and is common in CI, including GitHub Actions (FR-046).

## Rationale

The engineering content here is analysis, abort and rollback, which behave the same on any conformant cluster. Running at no cost lets a reviewer reproduce every scenario.

## Consequences

- Images are pulled from public GHCR; nothing extra is needed for kind.
- Storage is kind's local-path provisioner, so PostgreSQL data lives inside the node container and goes away with `lab-down`.

## Risks

- Resource limits on smaller machines. Mitigation: a memory target (NFR-001) is measured and documented.
