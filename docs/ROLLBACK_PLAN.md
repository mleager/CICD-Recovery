# Rollback plan

**Status:** Design accepted (2026-12-11). This covers how to get back to a working state after a bad release, and when going back is the wrong move. The release mechanics are in [RELEASE_STRATEGY.md](RELEASE_STRATEGY.md).

## Three different things called "rollback"

| Action | What it changes | Speed | Who does it |
|---|---|---|---|
| **Abort** | Running pods: the canary is scaled to 0 and stable takes all traffic | Seconds; automatic | Argo Rollouts, on a failed analysis or a missed deadline |
| **App rollback** | Desired state: a revert PR restores the previous production values. Argo CD syncs it; while the stable ReplicaSet still exists, the Rollout returns to it at once, without a canary | Minutes; needs a merge | The `deployment-events` workflow opens the PR; you merge it |
| **Database recovery** | Schema or data: a forward repair migration, or a restore | Minutes to hours; may lose data | An operator; restores belong to Project 3 |

An abort contains an incident, and an app rollback makes Git match reality again. **Neither touches the database.** A migration that ran in PreSync stays applied after an abort and after a revert. When rolling back gives the wrong result, it's almost always because someone assumed otherwise.

## Decision guide

```mermaid
flowchart TD
  start([Rollout aborted, or a bad release is live]) --> q1{Did the release<br/>apply migrations?}
  q1 -->|no| rb[App rollback:<br/>merge the revert PR]
  q1 -->|yes| q2{Compatibility check:<br/>does the previous release<br/>work on the live schema?}
  q2 -->|yes| rb
  q2 -->|no| q3{Does the new release<br/>work on the live schema?}
  q3 -->|yes| fwd[Roll forward:<br/>promote the new release fully]
  q3 -->|no| q4{Can a forward migration<br/>restore compatibility<br/>without data loss?}
  q4 -->|yes| repair[Forward repair migration,<br/>then app rollback]
  q4 -->|no| restore[Database recovery:<br/>restore, accept data loss<br/>Project 3]
```

## Compatibility check

`make compat-check TARGET=<repository>@<digest>` runs on the workstation, never in Actions (SEC-001).

1. **Live schema.** It runs `migrate status` as a short-lived Job with the *currently deployed* image and the migrator role, and reads `version` from the summary line.
2. **Target labels.** It reads the target image's `schema.minimum` and `schema.latest`. Release 1.0.0 has no labels, so its values come from a [fixed exception](PIPELINE_DESIGN.md#schema-labels).
3. **Releases since the target.** It walks `git log` on `deploy/envs/production/values.yaml` back to the commit that last deployed the target. For every release deployed since then, it reads that image's `schema.breaks-below`.
4. **Labels verdict.** The labels say compatible when:
   - `target.minimum ≤ live`, so the release becomes ready at all; and
   - for every later release R that declares `breaks-below`: `target.latest ≥ R.breaks-below`, so no later migration removed something the target needs.
5. **Live probe.** It starts one pod of the target with the deployed configuration, labelled `compat-probe` so the Service never sends it traffic, and calls it through the API server's pod proxy: `/health/ready`, the catalog list and one product. The pod is deleted afterwards.
6. **Output.** Compatible only when the labels and the probe both say so. It prints the verdict, the reasons and notes as JSON, and keeps a copy in `.cache/compat-check/`.

**Update (2026-12-19):** the labels are only as good as the `breaks-below` declarations, and an undeclared contract migration passes them. The probe was added for that case. With migration 17 applied by hand, 1.0.1 passed the labels and its pod became ready, because readiness only compares schema numbers, but the catalog list returned 500, so the verdict was incompatible. A release whose image can no longer be read (a deleted package) is listed in the notes, and the probe covers it.

## Runbooks per scenario

### Faulty release (`ecom-cicd-faulty-release`)

No migrations, so this is a plain app rollback.

1. Confirm the abort: the Rollout is `Degraded` and the AnalysisRun shows `canary-error-ratio` failing.
2. Confirm containment: stable error ratio is back at baseline, and every serving pod runs the stable digest (1.0.1).
3. Run `make compat-check` against 1.0.1 (milestone 9). It is compatible (live schema 16).
4. Merge the revert PR, which the `deployment-events` workflow opens within seconds of the abort when statuses are on ([milestone 8](RESULTS.md#milestone-8-deployment-events)). Argo CD syncs, the PreSync migration applies nothing, and the Rollout returns to the stable ReplicaSet at once, without a canary: 11 s from sync to `Healthy` in the [gitops run](RESULTS.md#through-the-real-pipeline-gitops-run).
5. Export the evidence, then write the postmortem: the cause is the data-dependent bug; the action item is a test with realistic catalog data (a recommendation for Ecom-Base).

### Failing health checks (configuration)

The bad change is in the values only, so this is a plain app rollback. Scenario: `scenarios/failing-health` (a wrong database CA).

1. The canary pod is `Running` with no restarts but never ready: its events show `Readiness probe failed: HTTP probe failed with statuscode: 503`. The API doesn't say why (`/health/ready` returns only "Service is not ready"), but readiness checks only PostgreSQL, so look at what the change did to the database connection: here, the CA.
2. The progress deadline aborts the rollout 300 s after the canary pod is created ("ReplicaSet … has timed out progressing"). The canary never received traffic, so the stable error ratio is unchanged; no analysis runs.
3. Merge the revert PR. With deployment statuses on, the `deployment-events` workflow has already opened it ([milestone 8](RESULTS.md#milestone-8-deployment-events)). The Rollout returns to the stable ReplicaSet at once: 1 s from sync to `Healthy` in the [gitops run](RESULTS.md#milestone-7-failing-health-checks).

This works because the broken dependency is one readiness rightly checks. Readiness should not check mail: a mail provider's outage would take every pod out of the Service. A mail-only misconfiguration would need a send-failure metric instead.

### Unsafe migration

This is where rolling back goes wrong. Measured in [milestone 9](RESULTS.md#milestone-9-unsafe-migration); the incident is written up in the [postmortem](postmortems/2026-12-20-unsafe-migration.md).

1. **What happened.**
   - The PreSync Job applied migration 17, which renames `image_url` to `image_location`.
   - The *stable* 1.0.1 pods immediately started failing catalog reads: about 95% of requests. Their `/health/ready` still returns 200, because the schema (17) is at or above their minimum (16).
   - The canary, running the new code, works: `canary-error-ratio` 0, and `error-ratio-delta` far below zero (the canary is better than stable).
2. **What the automation did.** `service-error-ratio` failed (0.45, then 0.66), so Argo Rollouts aborted 90 s after the canary was ready. The abort sent 100% of traffic back to the broken stable pods, which made the outage worse. With statuses on, `deployment-events` opened a revert PR 14 s later. The automatic response was correct for releases and wrong for schema problems. That is the central finding of this scenario.
3. **Decision, using the guide above.**
   - **Do not merge the revert PR yet.** The release applied a migration, so run the compatibility check first. The revert PR says so itself: its **Migrations** row shows `16 → 17`, with the `make compat-check` command to run.
   - **Compatibility check against 1.0.1:** `make compat-check TARGET=ecom-base@<1.0.1 digest>` says incompatible. The labels pass, because the variant's `breaks-below` is undeclared; the probe's catalog list returns 500. Close the revert PR without merging it.
   - **Does the new release work on schema 17?** Yes.
   - **Fastest safe recovery: roll forward.** `kubectl argo rollouts retry rollout ecom`, followed at once by `kubectl argo rollouts promote ecom --full` (in the lab: `make rollout CMD='retry rollout ecom'`, then `make rollout CMD='promote ecom --full'`), puts every pod on the variant, which works with the live schema: `Healthy` 16 s later. `--full` skips the remaining steps and the analysis. Otherwise the service-wide guard, still seeing the broken stable pods, would abort the rollout again. This is an operator override, recorded in the evidence with the reason.
   - **Alternative: forward repair.** A migration that renames the column back would restore 1.0.1 without data loss, because a rename keeps the data. It would need its own release, and the variant code would then break, so it isn't the first choice. It is documented as an option, not run.
   - **Not appropriate: a database restore.** Writes since the migration would be lost, and the rename lost no data.
4. **Afterwards.** Git still names the variant's digest, which now matches what's running, and `deploy/production` shows `success` on that commit. In a real system, the variant would be retired with a proper expand and contract (the next scenario). The lab instead goes back to the baseline with automated sync off: Git back to 1.0.1 (reopen and merge the closed revert PR, restoring its branch first if it was deleted), then `make lab-reset-db`. `scenario.sh` does this after the evidence is exported; it isn't part of the recovery.
5. **Postmortem points**, with their action items in the [postmortem](postmortems/2026-12-20-unsafe-migration.md#action-items).
   - Health checks can't detect schema incompatibility.
   - An abort is unsafe once the schema has changed, and so is the automatic revert PR.
   - The migration should have been split into expand and contract.
   - `breaks-below` must be declared.
   - The analysis already reports *which* side is failing (`error-ratio-delta`); the AnalysisTemplate could pause instead of aborting when only the stable side fails.

### Expand and contract

| Step | Live schema after it | Safe rollback target |
|---|---|---|
| Promote `cicd-expand` | 17 (expand) | 1.0.1 ✅: the trigger keeps `image_url` current |
| Promote `cicd-contract` | 18 | `cicd-expand` ✅; 1.0.1 ❌ (`breaks-below: 17` is declared, so `promote-verify` and the compatibility check refuse it) |

The scenario rolls back once from expand to 1.0.1 to show that it's safe, then promotes expand again, then contract. In gitops mode that rollback is GitHub's Revert button on the expand promotion PR. After contract, the only rollback is to expand: a revert of the contract PR does that, and a promotion of 1.0.1 is refused. Measured in [RESULTS.md](RESULTS.md#milestone-10-expand-and-contract).

## Status token

Argo CD posts deployment statuses with a fine-grained token (SEC-009, [ADR-0010](adr/0010-deployment-events-via-commit-statuses.md)). Without it, statuses, Deployments and the automatic revert PR are off; aborts and every scenario still work, and you open revert PRs by hand.

| Task | How |
|---|---|
| Create or renew | GitHub, Settings, Developer settings, Fine-grained tokens: only `CICD-Recovery`, **Commit statuses: Read and write**, 90 days or less. Regenerating an expired token keeps its settings |
| Install | In your own terminal: `read -rs GITHUB_STATUS_TOKEN && export GITHUB_STATUS_TOKEN`, then `LAB_MODE=gitops make lab-up`, then `unset GITHUB_STATUS_TOKEN`. `lab-up` checks it with GitHub and stops if it is refused |
| Notice it expired | No new `deploy/production` statuses after a merge. The notifications controller logs the 401 (`kubectl logs -n argocd deploy/argocd-notifications-controller`); the token is never logged |
| Remove | Delete it on GitHub. In the lab, `make lab-down`, or delete `argocd-notifications-secret` and run `LAB_MODE=gitops make lab-up` |

## Lab database reset

Variant schemas conflict with each other: two different migration 17s. `make lab-reset-db` restores the database to the baseline, in both lab modes:
1. Check that Git names `ecom-base`: the mirror's `main` in local mode, GitHub `main` in gitops mode. Otherwise it stops; in gitops mode, merge a revert first. While the schema is ahead, turn automated sync off **before** Git changes, or Argo CD deploys the baseline onto a schema it can't read; `scenario.sh` does this and hands the setting over.
2. Pause deployment statuses (gitops mode): the stopped app is unhealthy, and a `failure` would open an automatic revert PR, as it did twice on 2026-12-19 ([RESULTS.md](RESULTS.md#through-the-real-pipeline-gitops-run-2)). Turn off Argo CD's automated sync and delete the Rollout.
3. Drop and recreate the database, as the `postgres` system user inside the pod, then run `db-bootstrap` again.
4. Sync the same revision: the PreSync Job runs `migrate up` to 16, and the new Rollout starts at full size. Automated sync is turned back on, also after a failure. Statuses resume once the app is healthy; after a failure they stay paused until `LAB_MODE=gitops make lab-up`.
5. Seed the catalog again and restart the traffic pods, whose guest sessions were in the old database.

It took 37–44 s on the lab (2026-12-19 and 2026-12-20).

This is lab housekeeping, not a recovery procedure, and it is never part of a scenario's recovery steps.
