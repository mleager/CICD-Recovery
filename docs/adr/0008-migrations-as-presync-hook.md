# ADR-0008: Migrations run as an Argo CD PreSync hook

**Status:** Accepted (2026-12-11)

## Context

Ecom-Base migrations are forward only and run as a separate `migrate up` command. It takes an advisory lock, is idempotent, and exits 0 without changes when an older build meets a newer schema. Readiness requires schema version 16 or higher. The question is *when* the migration runs relative to the canary.

## Decision

The `ecom` chart runs `migrate up` as an Argo CD **PreSync** hook Job, using the new image and the migrator role. If the Job fails, the sync fails and the Rollout is never updated. The hook is deleted once it succeeds, and kept when it fails so it can be inspected.

## Alternatives

- **An init container in each pod.** Every pod would race for the lock, and a failed migration would look like a crashing pod instead of a failed release.
- **A pipeline step before the merge.** CI would then need database access, contrary to SEC-001.
- **A Rollouts pre-promotion analysis Job.** This runs after canary pods exist, which is too late for schema changes the new code needs.

## Rationale

The schema must be in place before any new pod starts, and a failed migration must stop the release cleanly. PreSync does both. It also makes the consequence clear: **the schema changes before the canary even starts, while stable pods are still serving.** This is why every migration must work with the previous release, and why the unsafe-migration scenario hurts the stable pods.

## Consequences

- A canary abort does not undo the migration. The rollback plan has to account for this.
- Argo CD shows the migration as part of every sync, so it appears in the deployment record.

## Risks

- A long migration blocks the sync. Acceptable for this lab, where migrations take seconds.
