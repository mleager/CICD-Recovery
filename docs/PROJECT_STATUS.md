# Project status

**2026-12-22:** all eleven milestones are done. Every scenario has three recorded runs that passed their checks. Measurements are in [RESULTS.md](RESULTS.md).

## Milestones

| # | Milestone | Status | Merged |
|---|---|---|---|
| 1 | Scaffolding and spikes | Done | [PR 2](https://github.com/mleager/CICD-Recovery/pull/2) |
| 2 | Release workflow | Done, in [Ecom-Base](https://github.com/mleager/Ecom-Base) | |
| 3 | Lab platform and baseline | Done | [PR 4](https://github.com/mleager/CICD-Recovery/pull/4) |
| 4 | Canary analysis | Done | [PR 6](https://github.com/mleager/CICD-Recovery/pull/6) |
| 5 | Promotion | Done | [PR 7](https://github.com/mleager/CICD-Recovery/pull/7), [PR 10](https://github.com/mleager/CICD-Recovery/pull/10) |
| 6 | Faulty release | Done | [PR 13](https://github.com/mleager/CICD-Recovery/pull/13), [PR 25](https://github.com/mleager/CICD-Recovery/pull/25) (rename) |
| 7 | Failing health | Done | [PR 16](https://github.com/mleager/CICD-Recovery/pull/16) |
| 8 | Deployment events | Done | [PR 17](https://github.com/mleager/CICD-Recovery/pull/17), [PR 22](https://github.com/mleager/CICD-Recovery/pull/22) |
| 9 | Unsafe migration | Done | [PR 29](https://github.com/mleager/CICD-Recovery/pull/29) |
| 10 | Expand and contract | Done | [PR 36](https://github.com/mleager/CICD-Recovery/pull/36) |
| 11 | Results and presentation | Done; the reviewer walkthrough passed ([RESULTS](RESULTS.md#milestone-11-reviewer-walkthrough)). The optional FR-046 workflow was not built | |

## What works

| Capability | Requirements | Evidence |
|---|---|---|
| Lab from nothing in under 4 minutes, removed without a trace | NFR-001, NFR-003, NFR-007 | [Milestone 3](RESULTS.md#milestone-3-lab-and-baseline) |
| Promotion of verified digests by approved PR; wrong digests, tags, missing provenance and unsafe schema orders refused | FR-010–FR-015 | [Milestone 5](RESULTS.md#milestone-5-promotion), [10](RESULTS.md#the-guards-around-it) |
| Canary with Prometheus analysis that aborts on its own within 90 s | FR-022–FR-025, NFR-004, NFR-005 | [Milestone 6](RESULTS.md#milestone-6-faulty-release), [9](RESULTS.md#milestone-9-unsafe-migration) |
| Deployment record on GitHub and an automatic revert PR | FR-026, FR-027, FR-032 | [Milestone 8](RESULTS.md#milestone-8-deployment-events) |
| Rollback compatibility check that refuses an unsafe rollback | FR-016 | [Milestone 9](RESULTS.md#milestone-9-unsafe-migration) |
| Every scenario reproducible with no GitHub token | NFR-009 | Local runs of all four scenarios |

## Known limits

| Limit | Where it's discussed |
|---|---|
| A rollback after a full promotion runs through the canary: 10 min 42 s, above NFR-006's 5 minutes | [RESULTS](RESULTS.md#recovery-after-a-revert-nfr-006) |
| Light load (20 requests/s) and three runs per scenario | [RESULTS](RESULTS.md#limitations) |
| The automatic revert PR is wrong after a schema change; only `compat-check` tells the cases apart | [Postmortem](postmortems/2026-12-20-unsafe-migration.md) |
| Readiness doesn't check that the release's queries work on the live schema | Ecom-Base's roadmap ([recommendation](postmortems/2026-12-20-unsafe-migration.md#recommendation-for-ecom-base-schema-aware-readiness)) |

## Not built

| Item | Why |
|---|---|
| FR-046, scenarios in GitHub Actions | A "Could". The walkthrough showed a scenario reproduces locally from the README alone, and a run on a GitHub runner would take 15–45 minutes each time |
| `rollbackWindow`, pausing instead of aborting when only stable fails | Proposed [improvements](RESULTS.md#improvements); each needs an ADR and a run |
