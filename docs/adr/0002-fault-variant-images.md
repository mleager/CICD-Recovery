# ADR-0002: One image repository per fault variant

**Status:** Accepted (2026-12-11)

## Context

The scenarios need several images with deliberate faults: errors, an unsafe migration, and the expand and contract steps. The master context already sets the pattern (§3.3): `ghcr.io/mleager/ecom-<variant>:<version>`, built from git tag `<variant>-v<version>` in Ecom-Base, labelled `io.github.mleager.ecom.variant`, with a description of what is broken, never `latest`. What's left to decide is how to name variants for this project.

## Decision

- **Each fault gets its own image repository**, prefixed with the scenario project. For example:

  | Image | Git tag | What it is |
  |---|---|---|
  | `ecom-cicd-errors:1.0.0` | `cicd-errors-v1.0.0` | A data-dependent bug: product reads fail for catalog data the test fixtures don't cover, so a share of real traffic gets 500s |
  | `ecom-cicd-migration:1.0.0` | `cicd-migration-v1.0.0` | A contract migration shipped together with the code that needs it |
  | `ecom-cicd-expand:1.0.0` | `cicd-expand-v1.0.0` | The compatible first step: add the new schema, keep the old one working |
  | `ecom-cicd-contract:1.0.0` | `cicd-contract-v1.0.0` | The compatible second step: remove the old schema once nothing uses it |

- **The version is the Ecom-Base version the variant branches from.**
- **Expand and contract are variants too, not mainline 1.1.0 and 1.2.0 releases.** Their schema changes exist only for the demonstration.

## Alternatives

- **One image repository with the fault in the tag**, for example `ecom-cicd:errors-1.0.0`. This means fewer GHCR packages, but the tags are no longer plain versions, so tools that parse versions (Renovate, Argo CD Image Updater) break. One package page would also have to describe every fault, and the git tag would map onto the image name awkwardly.

## Rationale

- The image name alone says which fault is running, in `kubectl`, Argo CD and Grafana.
- Each fault has its own GHCR description.
- This follows §3.3 exactly.
- A diff between `base-v1.0.0` and `cicd-errors-v1.0.0` shows exactly what is broken.

## Consequences

- Four GHCR packages for this project, and each must be made public once.
- Later projects follow the same prefix rule, for example `ecom-perf-slowquery`.

## Update (2026-12-12): where variants branch from

Milestone 2 showed that a variant can't branch from `base-v1.0.0`. GitHub runs a tag's workflow from the tagged commit, and 1.0.0 predates `release.yml`.

**Changed:** variants branch from Ecom-Base `main` once it contains the workflow. Its application code is still that of 1.0.0, so variants keep version 1.0.0. The exact fault is the diff against the variant's branch point on `main`; a diff against `base-v1.0.0` also shows the delivery changes made since.

## Update (2026-12-17): variants branch from the base release

**Changed:** a variant branches from the latest `base-v*` tag, now `base-v1.0.1`, rather than `main`. `main` gains changes that aren't releases (the `ci` workflow, test fixes), and branching from the release keeps `git diff base-v1.0.1 cicd-errors-v1.0.0` to the fault alone. The tag contains `release.yml`, so the release workflow still runs. The variant keeps version 1.0.0, its own first release.

**Learned:** the unchanged suite pins response shapes: an integration test decodes product detail strictly and a frontend test pins its OpenAPI schema. A fault must keep every response the same apart from its failure, or the variant's release fails ([RESULTS.md](../RESULTS.md#milestone-6-faulty-release)).

## Update (2026-12-19): variants are named after their scenario

**Changed:** a variant takes its scenario's name, or its step's name when a scenario needs two releases: `cicd-faulty-release`, `cicd-unsafe-migration`, `cicd-expand` and `cicd-contract`. `cicd-errors` was republished as `ecom-cicd-faulty-release:1.0.0` from the same code (`git diff cicd-errors-v1.0.0 cicd-faulty-release-v1.0.0` is empty), and the old tag, release and package were deleted. A published version never changes, so a rename is a new package, not a retag.

## Risks

- Variant migrations, numbered 17 and up, must never be merged into the Ecom-Base mainline. Mitigation: variants live on `variant/*` branches that are never merged, and the lab database is reset between scenarios.
