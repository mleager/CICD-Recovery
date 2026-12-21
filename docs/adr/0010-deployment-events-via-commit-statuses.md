# ADR-0010: Deployment events go to GitHub as commit statuses; a workflow reacts to them

**Status:** Accepted (2026-12-11)

## Context

Two requirements need the cluster to tell GitHub what happened:
- the deployment record in GitHub (FR-032)
- an automatic revert pull request after an abort (FR-027)

The cluster pulls and is never reached from outside (SEC-001), so it needs a credential that can write to GitHub. If that credential leaks, it must not be able to change what gets deployed.

Some facts that shape the design:

- **Argo CD notifications know the synced Git revision** (`app.status.operationState.syncResult.revision`). They have triggers for sync running, sync failed, deployed (synced and healthy) and health degraded. An aborted Rollout makes the Application `Degraded`.
- **Argo CD's built-in `github` notification service only accepts GitHub App credentials.** Its generic `webhook` service can call any REST endpoint with a token header. The Argo CD documentation shows this for setting a commit status.
- **A commit status is addressed by commit SHA.** No lookup is needed, unlike a deployment status, which needs a deployment ID.
- **GitHub starts workflows for `status` events that a personal access token creates.** It doesn't for events created by `GITHUB_TOKEN`.

## Decision

- **Argo CD notifications use the `webhook` service** to post commit statuses on the synced revision of this repository, under the context `deploy/production`:

  | Argo CD trigger | Commit status | Meaning |
  |---|---|---|
  | `on-sync-running` | `pending` | Migration and rollout started |
  | `on-sync-failed` | `error` | For example, the migration Job failed |
  | `on-deployed` | `success` | Synced and healthy: the canary was promoted |
  | `on-health-degraded` | `failure` | The rollout aborted, or a deployed version became unhealthy |

- **A `deployment-events` workflow in this repository runs `on: status`.** It handles only the `deploy/production` context, and runs with its own `GITHUB_TOKEN`:
  - For every status, it mirrors the event into a GitHub Deployment for the `production` environment. This gives the Environments page a history (`deployments: write`).
  - On `failure`, it opens a revert pull request for the commit that introduced the failing digest (FR-027). The revert goes through the same required checks, and you merge it.
- **The cluster's token is a fine-grained personal access token** with exactly:

  | Setting | Value |
  |---|---|
  | Resource owner | `mleager` |
  | Repository access | Only `CICD-Recovery` |
  | Repository permissions | **Commit statuses: Read and write**. Metadata: Read is added automatically |
  | Account permissions | None |
  | Expiration | 90 days or less |

- **The lab works without the token.** `lab-up` reads it once from an environment variable, if one is set, into the `argocd-notifications-secret` Secret. Without it, notifications are off, and rollouts, aborts and the evidence export still work. A reviewer can run every scenario without one.

## Alternatives

- **`repository_dispatch` from the cluster.** This works, but the token needs **Contents: write**, which can also push branches and tags.
- **GitHub Deployments written from the cluster.** Each deployment status needs the deployment ID, which a notification template can't look up.
- **A GitHub App.** Short-lived installation tokens and no personal token at all, but more setup: create, install and store a private key. It could replace the PAT later without changing the flow.
- **Argo Rollouts notifications.** They see abort events directly, but the Rollout doesn't carry the Git revision, so the status couldn't be attached to the right commit without an extra annotation.

## Rationale

The token can't change code, configuration or deployments; it can only label commits. Everything that does change something (the revert PR, GitHub Deployments) runs in a workflow with its own scoped `GITHUB_TOKEN`, and still goes through review. A leaked token could write misleading statuses, but couldn't deploy anything.

## Consequences

- Statuses and Deployments give a GitHub-side record of every sync: what was deployed, when, and how it ended. This complements the evidence export (FR-031).
- A revert PR is opened with `GITHUB_TOKEN`, so its `ci` run waits until the maintainer clicks **Approve workflows to run**, as in [ADR-0005](0005-promotion-approval-and-gitops.md#spike-result-2026-12-12). Containment doesn't wait for it: the abort has already returned traffic to stable.
- `on-health-degraded` also fires for problems that aren't rollouts, for example PostgreSQL going down. Before it opens a revert, the workflow checks that the failing commit changed the image values.

## Risks

- **The token expires** and notifications stop silently. Mitigation: `lab-up` warns when the token is missing or invalid, and the runbook lists how to renew it.
- **The trigger behaviour is GitHub's** (workflows started by statuses a PAT creates) and Argo CD's (the webhook template). Both halves are confirmed below.

## Spike result: GitHub (2026-12-12)

**Kept.** The maintainer posted a `deploy/production` status on `84a62ba` through the REST API with a fine-grained personal access token. It started an [`on: status` run](https://github.com/mleager/CICD-Recovery/actions/runs/49028297325) on `main` one second later.

## Spike result: Argo CD (2026-12-13)

**Kept.** In the lab, Argo CD 3.6.3 posted statuses to a local stand-in for GitHub's endpoint, which checked the path, the bearer token and GitHub's documented rules for the body. Nothing was sent to GitHub, so a post from the cluster to `api.github.com` is still untested. The settings are in [`deploy/argocd/notifications.yaml`](../../deploy/argocd/notifications.yaml); milestone 8 installs them.

| Deployment | Statuses on its commit |
|---|---|
| Good release | `pending`, `success` |
| Failing migration | `pending`, `error` |
| Aborted rollout | `pending`, `failure` |
| Revert of the aborted rollout | `pending`, `success` |
| Revert of the failing migration | None: the cluster already matches it, so nothing is synced |
| Commit that doesn't change the app | None |

What milestone 8 must allow for:

- **Stale health.** Just after a sync, Argo CD still shows the previous release's health for a moment. In 2 releases it reported `success` before the rollout had finished. The triggers for `success` and `failure` now wait until 10 s after the sync. The 5 good releases and 2 aborts run since then were all reported correctly.
- **A `success` can be about a minute late** when the app is healthy within those 10 s, because the trigger is only checked again at the next refresh (53 s and 77 s in two tests).
- **A commit can stay `pending`** if a newer one replaces it before it finishes.
- **Lost statuses.** When GitHub answers 503, Argo CD tries 4 times over about 7 s, and tries again when the Application next changes. A `pending` was lost this way. When the token is rejected (401) it doesn't retry. Both appear only in the notifications controller's log, which never contained the token.

## Update (2026-12-19): built in milestone 8

| Point | As built |
|---|---|
| Which failures are reverted | Any commit that changed `deploy/envs/production/values.yaml`, not only `image.*`: a bad configuration needs the same revert (the failing-health scenario). The workflow skips a commit whose values have changed on `main` since, and refuses a revert that would touch any other file |
| The token in the cluster | `lab-up` checks it against the repository before storing it and stops if GitHub refuses it, rather than warning. Later runs without `GITHUB_STATUS_TOKEN` keep the stored one. Statuses are only on in gitops mode, because local-mode commits exist only in the in-cluster mirror |
| Posts to `api.github.com` | Confirmed: Argo CD posted every status of two gitops runs, and GitHub started the workflow for each ([RESULTS.md](../RESULTS.md#milestone-8-deployment-events)) |
| Deployments in a protected environment | The workflow creates Deployments for `production`, which has a branch policy and a required reviewer: those rules apply to jobs, not to the Deployments API |
| Label | The revert PR has no `rollback` label: `gh pr create` fails on a label that doesn't exist, and the title already says what it is |

## Update (2026-12-20): revert PRs name migrations

The unsafe-migration scenario showed the automatic revert PR is wrong after a schema change: merging it would have deployed 1.0.1 onto schema 17 ([postmortem](../postmortems/2026-12-20-unsafe-migration.md)). The PR now has a **Migrations** row, from the `schema.latest` labels of the failed and the previous image. When the failed release applied migrations, or the labels can't be read, a warning says the revert doesn't undo them and gives the `make compat-check` command to run before merging. The workflow still opens the PR: the check needs the cluster, which Actions never reaches (SEC-001). Dry runs gave `16 → 17` with the warning for PR 27, `16 → 16` for PR 23, and "the image is unchanged" for PR 20.

## Update (2026-12-21): statuses pause while the lab changes

`on-health-degraded` reports any moment the app is Degraded as a failed deploy of the last synced commit, also when no deploy is happening. A `lab-up` that switched to local mode upgraded the platform while statuses were on, the app was briefly Degraded, and `failure` on `fb982bb` opened revert [PR 30](https://github.com/mleager/CICD-Recovery/pull/30), closed unmerged ([RESULTS.md](../RESULTS.md#milestone-10-expand-and-contract)). `lab-up` now removes the notification subscriptions for its run and applies them again once the app is healthy, as `lab-reset-db` already did. The trigger itself is unchanged: a time limit after the sync would also hide a real abort that comes late, such as one a person decides after an inconclusive pause.
