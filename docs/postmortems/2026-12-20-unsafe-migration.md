# Postmortem: unsafe migration (simulated)

**This incident was simulated in the local kind lab** (master context §2.3) to show when rolling back is unsafe. It was run three times on 2026-12-20, two in local mode and one through the real pipeline. Every figure below comes from those runs; the evidence bundles are linked from [RESULTS.md](../RESULTS.md#milestone-9-unsafe-migration).

| | |
|---|---|
| Release | `ghcr.io/mleager/ecom-cicd-unsafe-migration:1.0.0@sha256:158a9ab9…`, from Ecom-Base `variant/cicd-unsafe-migration` ([release run](https://github.com/mleager/Ecom-Base/actions/runs/50546339595)) |
| Change | [PR 27](https://github.com/mleager/CICD-Recovery/pull/27): promote it over `ecom-base` 1.0.1 |
| Impact | Every catalog read failed on the stable pods, from the migration until the roll forward: 4 min 12 s to 5 min 48 s. The stable 5xx ratio over the incident was 0.949–0.952 |
| Detection | `service-error-ratio`, 60 s and 90 s after the first canary pod was ready |
| Recovery | Roll forward: `retry`, then `promote --full`. Healthy on the new release 16 s later |
| Data loss | None. A rename keeps the data |

## Summary

The release renamed `products.image_url` to `image_location` in one migration, and its code read the new name. Argo CD runs migrations in PreSync, before the canary starts ([ADR-0008](../adr/0008-migrations-as-presync-hook.md)), so the stable 1.0.1 pods lost the column while still serving 80% of traffic. They stayed ready, because readiness only compares schema numbers (17 ≥ their minimum of 16). The canary, running the new code, served without an error.

The service-wide guard aborted the rollout, and the abort sent all traffic to the broken stable pods. The automatic revert PR would have deployed 1.0.1 again onto the same schema. Neither an abort nor an app rollback touches the database, so the release that matched the schema, the new one, was the only fast way back.

## Timeline (gitops run, UTC)

| Time | Event |
|---|---|
| 01:31:54 | [PR 27](https://github.com/mleager/CICD-Recovery/pull/27) merged after `promote` passed its six checks, including the contract guard (FR-015): the release declared no `breaks-below` |
| 01:32:49 | Argo CD sync of `0bf52a5`: the PreSync Job applied migration 17. **The outage starts here** |
| 01:33:02 | First canary pod ready |
| 01:34:02 | `service-error-ratio` 0.452 (limit 0.02): failed. `canary-error-ratio` 0 |
| 01:34:32 | Second failure (0.659); the Rollout aborted, and all traffic went to the stable pods. `deploy/production` failure posted |
| 01:34:46 | `deployment-events` opened revert [PR 28](https://github.com/mleager/CICD-Recovery/pull/28) |
| 01:36:50 | `make compat-check` against 1.0.1: **incompatible**. The labels passed; the probe pod became ready, but its catalog list returned 500 |
| 01:38:18 | PR 28 closed without merging |
| 01:38:21 | Roll forward: `kubectl argo rollouts retry rollout ecom`, then `promote ecom --full` |
| 01:38:37 | Healthy on the new release; every pod on schema 17 code. **The outage ends**. `deploy/production` success posted on the same commit |

The two minutes between the abort and `compat-check` are the scenario's fixed containment watch, not decision time. The 88 s before the PR was closed were the wait for a person.

## Why rolling back failed

| Layer | What it controls | What it did here |
|---|---|---|
| Abort (Argo Rollouts) | Which pods get traffic | Sent 100% of traffic to the stable pods, the ones failing. The stable 5xx ratio stayed at 0.95 |
| App rollback (revert PR) | What Git and the pods run | Would deploy 1.0.1 again onto schema 17. Its PreSync migrate applies nothing, so its pods would fail as before. Not merged: `compat-check` showed the result first |
| Database recovery | Schema and data | Nothing in the pipeline reverses a migration. The options are below |

**The analysis could already tell which side was failing.** `error-ratio-delta` (canary minus stable) was about −0.5 at the first measurement and −0.8 at the second, in every run: the canary was far *better* than stable. Every analysis metric for the canary passed; only the service-wide one failed. The abort is right when the canary is worse, and wrong when the canary is the only part that works.

### Recovery options

| Option | Result | Chosen? |
|---|---|---|
| Roll forward: put every pod on the new release | Works at once on the live schema, with no data change. `--full` skips the analysis, which would otherwise abort again on the broken stable pods | Yes: Healthy 16 s after the command in all three runs; 5xx ratio 0 over the next 121–122 s |
| Forward repair: a migration that renames the column back | Would restore 1.0.1 without data loss, but needs a new release, and breaks the new code | No; documented, not run |
| Database restore (Project 3) | Loses every write since the migration, to undo a change that lost no data | No |
| App rollback (merge the revert PR) | Fails, as `compat-check` showed | No |

## Root causes

1. **A contract migration shipped with the code that needs it.** A rename is an expand and a contract in one step. Split, it would have been safe: add `image_location` and keep both in step, deploy, then drop `image_url` (milestone 10).
2. **No `breaks-below` was declared.** With `Schema-Breaks-Below: 17`, the promotion contract guard (FR-015) and the `compat-check` labels would both have refused. The variant omitted it on purpose, as a careless release would.
3. **Readiness compares schema numbers, not schema contents.** The stable pods stayed ready on a schema they couldn't read, and so did the `compat-check` probe pod running 1.0.1.
4. **PreSync migrations reach every pod at once.** The canary limits how much traffic new *code* gets; it limits nothing about a new *schema*.

## What worked

- **Detection:** the service-wide guard (`service-error-ratio`), added for this case, aborted 90 s after the canary was ready in every run (NFR-004).
- **The probe:** `compat-check` refused 1.0.1 even though its labels said compatible. Labels are only as good as their declarations.
- **The record:** GitHub shows the failure, the revert PR closed unmerged, and a `success` on the same commit after the roll forward.

## Action items

| Action | Where | Status |
|---|---|---|
| Live probe in `compat-check`, because labels miss undeclared contract migrations | here | Done, milestone 9 |
| Split schema changes into expand and contract | Ecom-Base variants, milestone 10 | Done, milestone 10 ([RESULTS.md](../RESULTS.md#milestone-10-expand-and-contract)) |
| Ecom-Base CI fails a release tag whose new migrations drop or rename a column or table, unless the tag has a `Schema-Breaks-Below` trailer ([PIPELINE_DESIGN.md](../PIPELINE_DESIGN.md#schema-labels)). Variants branch from `base-v1.0.1`, so they only get it from a later base release or a cherry-pick | Ecom-Base | Done on Ecom-Base `main`, milestone 10 ([PR 8](https://github.com/mleager/Ecom-Base/pull/8)); run locally against the variant tags, where it refuses `cicd-unsafe-migration` |
| AnalysisTemplate: when `service-error-ratio` fails but the canary is better than stable, pause for a person instead of aborting | here | Proposed, optional after milestone 11: it changes this scenario's outcome and needs an ADR |
| `deployment-events`: when the failed release applied migrations (its `schema.latest` is above the previous release's), say in the revert PR that `compat-check` must pass before merging | here | Done, milestone 9 ([ADR-0010](../adr/0010-deployment-events-via-commit-statuses.md#update-2026-12-20-revert-prs-name-migrations)); not yet seen on a real failure |
| Readiness checks that the release's queries work on the live schema, so pods can't be ready on a schema they can't read ([recommendation](#recommendation-for-ecom-base-schema-aware-readiness)) | Ecom-Base | Proposed for Ecom-Base's own roadmap; application code is out of scope here (master context §2.4) |

## Recommendation for Ecom-Base: schema-aware readiness

A proposal for Ecom-Base to decide on and record in its own `DECISIONS.md`; nothing here changes Ecom-Base.

| | |
|---|---|
| Today | `database.Ready` (`backend/internal/platform/database/database.go`) pings PostgreSQL and checks that the applied `goose_db_version` is at least `MinSchemaVersion`. It never touches the tables the release reads, so 1.0.1 stayed ready on schema 17, and so did the `compat-check` probe pod |
| Proposal | Check the release's own queries against the live schema: `PREPARE` each sqlc query (148 in `backend/internal/db/queries/`), which parses and plans it without running it. PostgreSQL rejects a statement that names a missing column or table (SQLSTATE `42703` or `42P01`) without reading any data. sqlc keeps the query strings unexported, so the build needs a generated list of them |
| When it runs | At startup, and again when the schema version changes. Readiness keeps the result per schema version, so each probe still costs one version query |
| Result | Readiness returns 503 and logs which query failed. A failed connection is reported as today ("database unavailable"), never as an incompatibility |
| Why not `information_schema` | A hand-kept list of tables and columns drifts from the queries; the queries themselves can't |
| Effect on this scenario (to be measured) | After the migration the stable pods would go unready, and the Service would send every request to the canary, the only release that works. Open questions: whether one canary pod can carry all the traffic, and whether the progress deadline then aborts the rollout, which would leave no ready pods at all |
| Risks | A wrong check takes every pod out of the Service, which is worse than serving some errors. So it fails only on a definite incompatibility (`42703`, `42P01` and similar), and the per-schema cache keeps it off the per-probe path |
| Where it lands | A mainline Ecom-Base release, for example 1.1.0, not a variant. Variants branch from `base-v1.0.1` and won't have it unless they are rebuilt from the new release |
| Acceptance | In Ecom-Base: an integration test applies a rename migration and readiness returns 503, naming the failed query. Here: run the unsafe-migration scenario against the new base release and record the new outcome in RESULTS.md, without changing this one |

## Lab findings

Not part of the incident; found while building and running it.

- **A database reset posted false failures.** `lab-reset-db` stops the app, and with statuses on, Argo CD reported it unhealthy: a `failure` on `2daff9e` (2026-12-19 22:27:18), which opened revert [PR 26](https://github.com/mleager/CICD-Recovery/pull/26) (closed unmerged), and another on `f4f5e93` (22:48:59). The reset now pauses statuses and resumes them after a success; in the gitops run it posted nothing until the restored commit `fb982bb` got its `success`.
- **The revert branch must still exist to reopen the PR.** The baseline restore reopens PR 28; its branch had been deleted when it was closed, and had to be restored first. GitHub's **Revert** button on the promotion PR works as well.
- **Switching from local to gitops mode** made Argo CD post a status for the local-only commit it had deployed (`d021507`). GitHub doesn't have that commit (the API answers 422), so nothing was recorded.
