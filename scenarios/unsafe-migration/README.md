# Unsafe migration

A release renames a column in one step. Its migration breaks the stable pods, the abort makes the outage worse, and a rollback is refused. The recovery is a roll forward (FR-043, FR-016).

| | |
|---|---|
| Release | `ecom-cicd-unsafe-migration:1.0.0`, from Ecom-Base `variant/cicd-unsafe-migration` ([ADR-0002](../../docs/adr/0002-fault-variant-images.md)) |
| Fault | Migration 17 renames `products.image_url` to `image_location`, with `MinSchemaVersion` 17 and no `breaks-below` declared. The PreSync Job applies it before the canary starts; stable 1.0.1 stays ready but fails every catalog read |
| Expected | `service-error-ratio` fails and the Rollout aborts, while `canary-error-ratio` passes. After the abort the stable pods serve every request and fail most of them |
| Decision | `compat-check` against 1.0.1: the labels pass (nothing was declared), the live probe's catalog read returns 500, so incompatible. In gitops mode you close the automatic revert PR without merging it |
| Recovery | Roll forward: `kubectl argo rollouts retry rollout ecom`, then `promote ecom --full` |
| Afterwards | Not part of the recovery: Git goes back to 1.0.1 (the mirror in local mode; in gitops mode you reopen and merge the revert PR) with automated sync off, then `make lab-reset-db` |
| Runbook | [ROLLBACK_PLAN.md, Unsafe migration](../../docs/ROLLBACK_PLAN.md#unsafe-migration) |

## Run it

```bash
make lab-up
make scenario-run SCENARIO=unsafe-migration
```

About 10 minutes in local mode. In gitops mode (`LAB_MODE=gitops make lab-up`) the script also waits while you run `promote` and merge its PR, close the revert PR, and later reopen and merge it.

## What check.sh asserts

| Phase | Assertion |
|---|---|
| `contained` | The live schema is 17; an AnalysisRun failed on `service-error-ratio`, and `canary-error-ratio` never failed; `status.abort` is true; the stable 5xx ratio since the migration is above 0.5; `compat-check` refused 1.0.1; in gitops mode, the revert PR is closed unmerged |
| `recovered` | The Rollout is `Healthy` on the new release, every running pod runs it, and the 5xx ratio since the roll forward is below 0.01 |

"contained" is the phase's name in `scenario.sh`; here it checks that the abort did **not** contain the incident. The evidence goes to `evidence/<timestamp>-unsafe-migration/`, with the compat-check verdict in `compat-check.json`. Results: [RESULTS.md](../../docs/RESULTS.md#milestone-9-unsafe-migration); postmortem: [docs/postmortems](../../docs/postmortems/2026-12-20-unsafe-migration.md).
