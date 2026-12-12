# ADR-0005: Promotion through an approval-gated workflow and a digest pull request

**Status:** Accepted (2026-12-11)

## Context

"Deploys approved versions" (§6.3.5) needs a clear approval step and a durable record. There is one maintainer, who is both author and approver. GitHub's required PR reviews can't be satisfied by the PR's author. Environment required reviewers *can* approve their own runs, unless the "prevent self-review" option is turned on.

## Decision

Combine an approval-gated workflow with a pull request:

1. **`promote` workflow** (`workflow_dispatch`), taking image repository, version and digest:
   1. Verify the image: the digest matches the version tag, the labels match the inputs, the provenance attestation was signed by the Ecom-Base release workflow, and a Trivy rescan passes.
   2. Pause for the `production` Environment's required reviewer.
   3. Open a pull request that changes only the environment's image values. The PR body holds the verification summary and the approver.
2. **Required checks on the PR:** render, schema validation, lint and the digest policy. Merging the PR is the change of desired state.
3. **Argo CD** syncs `main`.

Configuration-only changes skip step 1 and go straight to a pull request with the same checks.

## Alternatives

- **PR only.** Simple, but the person merging is the only approval, and nothing proves the digest was checked.
- **Workflow only, committing straight to `main`.** It has an approval gate, but no reviewable diff, and it needs a bot that can bypass branch protection.
- **Argo CD Image Updater.** Fully automatic, with no approval, which contradicts §6.3.5.
- **CI pushes to the cluster.** It needs cluster credentials in CI (contrary to SEC-001) and leaves Git out of date.

## Rationale

The Environment gate records who approved and when, and works for a single maintainer. The PR gives a reviewable diff, required checks and a revert path. Git history becomes the deployment log of desired state.

## Consequences

- Both repositories must be public: Environment required reviewers are free only on public repositories.
- The workflow needs `contents: write` and `pull-requests: write`. The PR is opened with the workflow's `GITHUB_TOKEN`, so GitHub creates its `ci` run but holds it until someone with write access clicks **Approve workflows to run** on the PR. The maintainer does that before merging (see the spike result below).
- A rollback is a revert PR, so it's slower than `kubectl rollout undo`. Containment doesn't depend on it: Argo Rollouts' abort already returns traffic to stable.

## Spike result (2026-12-12)

The original plan was for `promote` to start the required checks with `gh workflow run ci.yml`. Milestone 1 tested that on [PR 1](https://github.com/mleager/CICD-Recovery/pull/1), and it doesn't work:

| `ci` run on the PR's head commit | Result | Satisfies the required checks |
|---|---|---|
| [`workflow_dispatch`](https://github.com/mleager/CICD-Recovery/actions/runs/49027372535), started by the workflow | `lint` and `policy` passed | No. GitHub [doesn't count dispatched runs](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/collaborating-on-repositories-with-code-quality-features/troubleshooting-required-status-checks) |
| [`pull_request`](https://github.com/mleager/CICD-Recovery/actions/runs/49027375664), created by GitHub | Held as `action_required`; passed after manual approval | Yes |

**Changed:** the dispatch step is dropped, and the maintainer approves the held run. A GitHub App or personal access token would avoid the click, but would add a stored credential that can write to this repository.

## Risks

- Self-approval is weaker than two-person review. The ADR states this openly. A team setup would turn on "prevent self-review" and require PR approvals.
