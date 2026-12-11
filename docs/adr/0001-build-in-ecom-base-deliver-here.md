# ADR-0001: Build in Ecom-Base, deliver from this repository

**Status:** Accepted (2026-12-11)

## Context

The master context asks the Project 2 pipeline to test, scan, build and publish images, and also to deploy, analyse and roll back (§6.3). It also says scenario projects never change application code, and that scenario tooling, pipelines included, lives in the scenario repositories (§2.4). Every scenario project (2–6) will need app and fault-variant images, so they should come from one consolidated place.

## Decision

- **Ecom-Base gets a tag-triggered release workflow.** Tags `base-v*` and `<variant>-v*` run the tests, build the image, run the release checks and Trivy, push to GHCR, and attach a provenance attestation (FR-001–FR-004).
- **This repository owns everything after the image exists:** verification, approval, promotion, GitOps deployment, canary analysis, abort, rollback and event records.
- **The contract between the two is a GHCR image digest plus its attestation.**

## Alternatives

- **This repository checks out Ecom-Base and builds it.** This follows §2.4 to the letter, but every scenario repository would need its own copy of the build pipeline, and the images would no longer come from one place.
- **Everything in Ecom-Base**, deployment included. This mixes application and operations, and Project 2's main work would no longer be in Project 2.

## Rationale

This is how most teams split it: the service repository builds artifacts, and a delivery or GitOps repository deploys them. The release workflow is tooling, not application code, so the scenario rule still holds. Variant tags give one place where every scenario image is built and documented.

## Consequences

- Ecom-Base gains `.github/workflows/release.yml`. That work is done in the Ecom-Base repository, as a delivery change, with no application code involved.
- A reviewer of Project 2 has to look at two repositories to see the whole pipeline. The README links both halves.

## Risks

- Changing the Ecom-Base workflow can break promotion here. Mitigation: the attestation's signer workflow path is pinned in the promotion workflow's verification step, so a change in Ecom-Base fails promotion visibly instead of silently.
