# Implementation plan

**Status:** Design accepted (2026-12-11). These are small, verifiable milestones in order. Each one ends with its checks passing and a commit you review. Milestones in Ecom-Base are done in that repository, on a branch, with your go-ahead.

| # | Milestone | Repository | Requirements | Done when |
|---|---|---|---|---|
| 1 | **Scaffolding and spikes.** Layout, `Makefile`, `versions.env`, the `ci` workflow and `make test`, branch protection. Check tools run from digest-pinned images, the same locally and in CI. Spikes: (a) a PR opened by `GITHUB_TOKEN` gets required checks through `gh workflow run ci.yml`; (b) a commit status created with a fine-grained PAT starts an `on: status` workflow | here | FR-013, SEC-002, NFR-002; checks ADR-0005 and ADR-0010 | `lint` and `policy` are required on `main`; each spike's result is recorded in its ADR (kept, or changed), and the spike workflows are removed |
| 2 | **Release workflow.** `release.yml` (tests, build, labels, Trivy, attestation, GitHub Release) and `browser-tests.yml` | Ecom-Base | FR-001–FR-006 | A test variant tag publishes a labelled, attested image; republishing the same tag fails |
| 3 | **Lab platform and baseline.** Spike (c), moved here from milestone 1 because it needs Argo CD: the notifications webhook can post a commit status. kind, cert-manager and CA, lab-data chart (PostgreSQL TLS, `db-bootstrap`, Mailpit), Prometheus and Grafana, Argo CD, Argo Rollouts, the `ecom` chart with PreSync migrate, probes, PodMonitor and NetworkPolicies; seed and traffic; `lab-up`/`lab-down`; the local Git mirror | here | FR-020, FR-021, FR-028, FR-040, SEC-005–SEC-008, NFR-001, NFR-003, NFR-007 | `lab-up` from nothing reaches `Healthy` on 1.0.0 with traffic flowing; `lab-down` leaves nothing; NetworkPolicy enforcement is confirmed |
| 4 | **Canary analysis.** AnalysisTemplate, rollout steps, dashboard; calibrate thresholds | here | FR-022–FR-025, FR-029 | 5 baseline rollouts pass with no abort; stopping traffic makes the analysis inconclusive; thresholds are recorded in RESULTS.md |
| 5 | **Promotion.** `promote.yml` with verification, approval, PR, the contract guard; the `policy` check for promotion PRs | here | FR-010–FR-015, SEC-003, SEC-004 | Every FR-010 negative case stops in `verify`; a valid promotion produces a PR that is mergeable once its `ci` run is approved and green |
| 6 | **Faulty release.** The `cicd-faulty-release` variant (check its test coverage first), `scenario.sh`, `evidence.sh`, the faulty-release scenario | Ecom-Base (variant), here | FR-030, FR-031, FR-041, FR-045, NFR-004, NFR-005 | The variant's release passes the unchanged suite; the scenario's `check.sh` passes in both modes; the evidence bundle is complete |
| 7 | **Failing health.** Configuration fault, scenario and check | here | FR-014, FR-024, FR-042 | `check.sh` passes |
| 8 | **Deployment events.** Notifications config, `deployment-events.yml`, automatic revert PR | here | FR-026, FR-027, FR-032, SEC-009 | A faulty-release run in gitops mode produces statuses, a Deployment history and a revert PR that restores 1.0.1 |
| 9 | **Unsafe migration.** The `cicd-unsafe-migration` variant, `compat-check`, the scenario, the roll-forward runbook, postmortem | Ecom-Base (variant), here | FR-016, FR-043 | `check.sh` passes; the postmortem separates app rollback from database recovery |
| 10 | **Expand and contract.** The `cicd-expand` and `cicd-contract` variants and scenario | Ecom-Base (variants), here | FR-044 | `check.sh` passes, including the safe rollback and the refused one |
| 11 | **Results and presentation.** RESULTS.md with measured targets, DEPLOYMENT.md (with a "From lab to production" table: what carries over, what is lab-only, what changes shape), RUNBOOK.md, PROJECT_STATUS.md, README with real graphs; optional `scenarios` workflow | here | FR-046, NFR-008 | A reviewer can go from the README to a reproduced scenario using only the docs |

## Dependencies

```mermaid
flowchart LR
  m1[1 scaffolding] --> m3[3 lab]
  m2[2 release workflow] --> m5[5 promotion]
  m3 --> m4[4 analysis] --> m6[6 faulty release]
  m1 --> m5 --> m6
  m6 --> m7[7 failing health]
  m6 --> m8[8 events]
  m6 --> m9[9 unsafe migration] --> m10[10 expand/contract]
  m7 & m8 & m10 --> m11[11 results]
```

Milestones 2 and 3 can proceed side by side: 2 is in Ecom-Base, 3 is here.

## Before milestone 1

- Create the GitHub repository `02-cicd-recovery` (public), with your go-ahead.
- Make the variant GHCR packages public as each is first published (milestones 6, 9, 10).
- The fine-grained status token is created by you in milestone 8, not earlier.

## Baseline exception

Release 1.0.0 was published before the release workflow existed, so it has no provenance attestation. It is the only digest written into `values.yaml` by hand (milestone 3) and the only one that skips `promote` verification. It also has no schema labels, so the contract guard and `compat-check` use fixed values for its digest ([PIPELINE_DESIGN.md](PIPELINE_DESIGN.md#schema-labels)). Rolling back to it is allowed, since reverts don't re-verify. RESULTS.md states this exception.
