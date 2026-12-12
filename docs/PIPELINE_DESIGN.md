# Pipeline design

**Status:** Design accepted (2026-12-11). This covers every workflow in both repositories. The split between them is [ADR-0001](adr/0001-build-in-ecom-base-deliver-here.md); the promotion model is [ADR-0005](adr/0005-promotion-approval-and-gitops.md); deployment events are [ADR-0010](adr/0010-deployment-events-via-commit-statuses.md).

## Overview

| Workflow | Repository | Trigger | Produces |
|---|---|---|---|
| `release` | Ecom-Base | Tag `base-v*` or `<variant>-v*` | A tested, scanned, attested image in GHCR, plus a GitHub Release with its digest |
| `browser-tests` | Ecom-Base | Manual (`workflow_dispatch`) | The 348 Playwright tests against a real API |
| `promote` | This repo | Manual (`workflow_dispatch`) | A verified, approved pull request that bumps the digest |
| `ci` | This repo | Pull requests, pushes to `main`, `workflow_dispatch` | The required checks |
| `deployment-events` | This repo | `status` (context `deploy/production`) | GitHub Deployments; a revert PR after a failure |
| `scenarios` | This repo | Manual | Every scenario on a kind cluster in Actions (FR-046, Could) |

Rules for every workflow:
- **Least privilege.** Every workflow sets `permissions: {}` at the top level and grants only what each job needs (SEC-002).
- **Pinned actions.** Every action is pinned to a full commit SHA, with the version in a comment.
- **Timeouts and concurrency.** Every job sets `timeout-minutes`. `promote` and `deployment-events` use a `concurrency` group, so two promotions can never race.
- **Secrets.** The only secret is `GITHUB_TOKEN`. There are no repository secrets and no cloud credentials.

## Ecom-Base: `release`

Trigger: `push: tags: ['base-v*', '*-v*']`. The tag's prefix is the variant (`base` or `cicd-errors`), and the rest is the version.

| Job | Steps | Permissions |
|---|---|---|
| `parse` | Split the tag into variant and version. Reject anything that doesn't match `^[a-z][a-z0-9-]*-v[0-9]+\.[0-9]+\.[0-9]+$`. Fail if `ghcr.io/mleager/ecom-<variant>:<version>` already exists (FR-004). Read the tag annotation's `Description:` trailer, which is required for variants, and `Schema-Breaks-Below:`, which is optional | `contents: read`, `packages: read` |
| `go` | `scripts/dev.sh check` (format, generate check, vet, govulncheck, unit tests) | `contents: read` |
| `integration` | PostgreSQL 16 service container, pinned by digest, then `scripts/dev.sh integration --race` | `contents: read` |
| `frontend` | `npm ci`, `typecheck`, `npm test` | `contents: read` |
| `image` (needs all of the above) | Build with `VERSION`, `REVISION`, `VARIANT` and `DESCRIPTION` build args, plus the schema labels below. Then run the `release-evidence.sh` checks, Trivy (fail on fixable CRITICAL, SARIF to code scanning), push, and `actions/attest-build-provenance` on the pushed digest | `contents: read`, `packages: write`, `id-token: write`, `attestations: write`, `security-events: write` |
| `publish` | Create a GitHub Release for the tag: image reference with digest, labels, Trivy summary, test job links | `contents: write` |

### Schema labels

The rollback compatibility check ([ROLLBACK_PLAN.md](ROLLBACK_PLAN.md#compatibility-check)) needs each image to say what it does to the schema. The workflow adds the labels with `docker buildx build --label`, so the Dockerfile doesn't change.

| Label | Value | Source |
|---|---|---|
| `io.github.mleager.ecom.schema.latest` | The highest migration number in the image | The highest-numbered file in `backend/migrations/` |
| `io.github.mleager.ecom.schema.minimum` | The oldest schema the build runs against | The `MinSchemaVersion` constant |
| `io.github.mleager.ecom.schema.breaks-below` | After this release's migrations, releases whose `schema.latest` is below this number stop working. Absent for expand-only releases | The tag trailer `Schema-Breaks-Below:`, which the release author declares |

`breaks-below` is a human declaration, and a missing one is exactly how the unsafe-migration incident happens. The `cicd-migration` variant is published **without** it, on purpose, as a careless release would be. Its postmortem decides whether Ecom-Base CI should then require the trailer whenever a migration drops or renames something.

### Ecom-Base: `browser-tests`

Manual only (FR-005). It starts PostgreSQL and the API the way Ecom-Base's `test:e2e` expects, and runs one Playwright group per matrix entry, one at a time, never in parallel with the integration job. The input is a git ref, defaulting to `main`. The report is uploaded as an artifact.

## This repo: `promote`

Inputs: `repository` (for example `ecom-cicd-errors`), `version`, `digest` (`sha256:…`).

```mermaid
flowchart LR
  i[inputs] --> v[verify] --> g{{production<br/>environment approval}} --> p[open PR] --> c[start ci on the PR branch]
```

| Job | Steps | Permissions |
|---|---|---|
| `verify` | 1. Input format: `repository` matches `^ecom-[a-z0-9-]+$`, `version` is a plain version, `digest` is `sha256:` plus 64 hex characters. 2. `docker buildx imagetools inspect ghcr.io/mleager/<repository>:<version>`: the tag must resolve to `digest`. 3. Labels: `version`, `variant` and `title` match the inputs; `source` is the Ecom-Base repository; read the schema labels. 4. `gh attestation verify oci://ghcr.io/mleager/<repository>@<digest> --repo mleager/Ecom-Base --signer-workflow mleager/Ecom-Base/.github/workflows/release.yml`. 5. Trivy rescan of the digest, failing on fixable CRITICAL. 6. **Contract guard (FR-015):** if `schema.breaks-below` is set and the release now in `values.yaml` has a lower `schema.latest`, stop. 7. Write a verification summary to the job summary and as an output | `contents: read`, `packages: read`, `attestations: read` |
| `approve` | `environment: production` (required reviewer: the maintainer). No steps besides recording the approver from the run's metadata | none |
| `open-pr` | Create branch `promote/<repository>-<version>-<short digest>`. Change only `image.*` in `deploy/envs/production/values.yaml`. Commit as `github-actions[bot]`, push, open the PR with the summary and approver in its body, label it `promotion`. Then `gh workflow run ci.yml --ref <branch>` | `contents: write`, `pull-requests: write`, `actions: write` |

The last step exists because a PR opened with `GITHUB_TOKEN` doesn't start `pull_request` workflows. `workflow_dispatch` is the documented exception, so `promote` starts `ci` itself. The check runs attach to the branch's head commit, which is the PR's head, so the required checks are satisfied without a GitHub App. The first milestone checks this before anything depends on it.

## This repo: `ci`

Triggers: `pull_request`, `push` to `main`, `workflow_dispatch`. These are the required checks for `main`. Their names are stable because branch protection refers to them.

| Check | What it runs |
|---|---|
| `lint` | `actionlint` (it also runs shellcheck on `run:` blocks), `shellcheck` on every `*.sh`, and from milestone 3 `helm lint` on every chart. YAML syntax is covered by actionlint, helm and kubeconform, so there's no separate yamllint |
| `render` | `helm template` of the `ecom` chart with the production values, validated with `kubeconform` against Kubernetes and the Argo Rollouts / Argo CD / monitoring CRD schemas |
| `policy` | `scripts/policy-check.sh` on the rendered manifests and lab files: every `image:` is pinned by digest (SEC-003), no `latest`, the pod security settings of SEC-006 are present, and the metrics port isn't exposed by any Service other than the PodMonitor's. On a promotion PR it also checks that the diff touches only `image.*` |
| `analysis-queries` | `promtool` checks the PromQL in the AnalysisTemplates for syntax. The real test is in the lab ([TEST_PLAN.md](TEST_PLAN.md)) |

Every check runs its tool from an image pinned by digest in `versions.env` (`make test` locally, the same targets in `ci`), so local and CI results match.

Branch protection on `main`: pull requests required; required checks `lint` and `policy` from milestone 1, plus `render` (milestone 3) and `analysis-queries` (milestone 4) once they exist; no force pushes; the rule applies to administrators too. Because there is only one maintainer, approving reviews aren't required: the `promote` Environment approval is the review step ([ADR-0005](adr/0005-promotion-approval-and-gitops.md)).

## This repo: `deployment-events`

Trigger: `on: status`. The workflow runs from `main` and returns at once unless `context == 'deploy/production'`.

| State | Action | Permissions |
|---|---|---|
| `pending`, `success`, `error`, `failure` | Create or update the GitHub Deployment for that commit in the `production` environment, mapping the state | `deployments: write` |
| `failure` | If the failing commit changed `image.*` and no open PR already reverts it: create branch `revert/<short sha>`, `git revert` the commit, open a PR labelled `rollback` that links the failed status and the run of the compatibility check, then `gh workflow run ci.yml --ref <branch>` | `contents: write`, `pull-requests: write`, `actions: write` |

A revert PR is never merged automatically. You merge it after the compatibility check ([ROLLBACK_PLAN.md](ROLLBACK_PLAN.md)). In the lab that check needs cluster access, so it runs as `make compat-check` on the workstation, never in Actions (SEC-001).

## This repo: `scenarios` (Could)

On demand: it creates a kind cluster on the runner, runs `make lab-up` with `LAB_PROFILE=ci` (smaller resource requests), then each `make scenario-run`, and uploads the evidence folders as artifacts. Notifications are off (NFR-009). This proves the lab can be reproduced on a machine that isn't the maintainer's.

## Pipeline evidence (FR-030)

| Question | Answered by |
|---|---|
| Which image, and was it trustworthy? | The `release` run in Ecom-Base: tests, Trivy SARIF, attestation, the GitHub Release with its digest |
| Who approved it and when? | The `promote` run's environment approval and the PR body |
| What changed in the desired state? | The merged PR's diff and merge commit |
| When did it deploy, and how did it end? | The commit statuses and GitHub Deployment from `deployment-events`, plus Argo CD sync history |
| Why was it aborted? | The AnalysisRun objects and metric snapshots in the scenario's evidence folder |
