# Faulty release

A release with a data-dependent bug reaches production as a canary, the analysis aborts it, and stable keeps serving (FR-041).

| | |
|---|---|
| Release | `ecom-cicd-faulty-release:1.0.0`, from Ecom-Base `variant/cicd-faulty-release` ([ADR-0002](../../docs/adr/0002-fault-variant-images.md)) |
| Fault | Product detail returns 500 for descriptions over 512 bytes: 8 of the lab's 42 visible products. The Ecom-Base tests never reach it |
| Expected | `canary-error-ratio` fails twice and the Rollout aborts within about 2 minutes; stable pods serve every request |
| Recovery | Local mode: the mirror goes back to the deployed commit. Gitops mode: a revert PR of the promotion |
| Runbook | [ROLLBACK_PLAN.md, Faulty release](../../docs/ROLLBACK_PLAN.md#faulty-release-ecom-cicd-faulty-release) |

## Run it

```bash
make lab-up
make scenario-run SCENARIO=faulty-release
```

About 5 minutes in local mode. In gitops mode (`LAB_MODE=gitops make lab-up`), the script waits while you run `promote` with the inputs it prints, approve it and merge the PR, then while you merge a revert PR.

## What check.sh asserts

| Phase | Assertion |
|---|---|
| `contained` | An AnalysisRun of the canary failed with `canary-error-ratio` failing; `status.abort` is true; every running pod runs the stable digest; the stable 5xx ratio after the abort is below 0.01 |
| `recovered` | The Rollout is `Healthy` on the stable digest, and every running pod runs it |

The evidence goes to `evidence/<timestamp>-faulty-release/`, with NFR-004 and NFR-005 measured in `summary.md`. Results: [RESULTS.md](../../docs/RESULTS.md#milestone-6-faulty-release).
