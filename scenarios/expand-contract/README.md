# Expand and contract

The rename that [unsafe-migration](../unsafe-migration/README.md) does in one step, done in two releases. Each step is a full canary, every one is promoted, and rolling back is safe at each point (FR-044, FR-015, FR-016).

| Step | Release | Schema | What it shows |
|---|---|---|---|
| 1. expand | `ecom-cicd-expand:1.0.0` | 16 → 17 | Migration 17 adds `image_location` next to `image_url`; a trigger copies whichever column a statement writes into the other. 1.0.1 still works, so `compat-check` accepts it |
| 2. rollback | `ecom-base:1.0.1` | 17 | The application rolls back; the schema stays at 17 and 1.0.1 runs on it. In gitops mode, the Revert button on the expand promotion PR |
| 3. expand | `ecom-cicd-expand:1.0.0` | 17 | Forward again; nothing to migrate |
| 4. contract | `ecom-cicd-contract:1.0.0` | 17 → 18 | Migration 18 drops the trigger and `image_url`. The tag declares `Schema-Breaks-Below: 17`, so `promote` accepts it only with expand deployed. Afterwards `compat-check` refuses 1.0.1 and accepts expand |

Both releases come from Ecom-Base `variant/cicd-expand` and `variant/cicd-contract` ([ADR-0002](../../docs/adr/0002-fault-variant-images.md)). The expand release lists its product columns instead of using `*`: sqlc expands `*` when it generates code, so the first build still named `image_url` and failed admin writes on schema 18. `TestProductsAfterContract` in Ecom-Base now covers it.

## Run it

```bash
make lab-up
make scenario-run SCENARIO=expand-contract
```

Four canaries, about 40 minutes. Afterwards `RESET_DB=true` puts the lab back on 1.0.1 with automated sync off, then runs `make lab-reset-db`.

In gitops mode (`LAB_MODE=gitops make lab-up`) the script asks for each step:

| Step | You |
|---|---|
| Before the run (optional, FR-015) | Run `promote` with `cicd-contract`: `verify` refuses it while 1.0.1 is deployed, and no PR is opened |
| 1, 3, 4 | Run `promote` with the step's release, approve production and the PR's `ci` run, merge |
| 2 | Click Revert on the step-1 promotion PR, approve its `ci` run, merge |
| Afterwards | Open a PR that puts the four `image.*` lines back to ecom-base 1.0.1 and merge it; sync is off, so `lab-reset-db` deploys it onto a new database |

Nothing should fail, so `deployment-events` opens no revert PR and every merge ends with a `success` status.

## What check.sh asserts

Every step: the Rollout is `Healthy` on the step's release, no AnalysisRun of its canary failed, and the 5xx ratio over the step is below 0.01.

| Step | Also |
|---|---|
| `1-expand`, `3-expand` | Schema 17; inside a rolled-back transaction, a write to `image_url` shows in `image_location` and the reverse; `compat-check` accepts 1.0.1 |
| `2-rollback` | Schema still 17 |
| `4-contract` | Schema 18; `products.image_url` is gone; `compat-check` refuses 1.0.1 by both its labels and the probe, and accepts expand |

Each step's evidence goes to `evidence/<timestamp>-expand-contract/<step>/`, with the compat-check verdicts in `compat-check*.json`.
