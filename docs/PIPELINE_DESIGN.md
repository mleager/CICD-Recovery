# Pipeline design

**Status:** Design accepted (2026-12-11). This covers every workflow in both repositories. The split between them is [ADR-0001](adr/0001-build-in-ecom-base-deliver-here.md); the promotion model is [ADR-0005](adr/0005-promotion-approval-and-gitops.md); deployment events are [ADR-0010](adr/0010-deployment-events-via-commit-statuses.md).

## Overview

| Workflow | Repository | Trigger | Produces |
|---|---|---|---|
| `release` | Ecom-Base | Tag `base-v*` or `<variant>-v*` | A tested, scanned, attested image in GHCR, plus a GitHub Release with its digest |
| `browser-tests` | Ecom-Base | Manual (`workflow_dispatch`) | The 348 Playwright tests against a real API |
| `promote` | This repo | Manual (`workflow_dispatch`) | A verified, approved pull request that bumps the digest |
| `ci` | This repo | Pull requests, pushes to `main` | The required checks |
| `deployment-events` | This repo | `status` (context `deploy/production`) | GitHub Deployments; a revert PR after a failure |
| `scenarios` | This repo | Manual | Every scenario on a kind cluster in Actions (FR-046, Could) |

Rules for every workflow:
- **Least privilege.** Every workflow sets `permissions: {}` at the top level and grants only what each job needs (SEC-002).
- **Pinned actions.** Every action is pinned to a full commit SHA, with the version in a comment.
- **Timeouts and concurrency.** Every job sets `timeout-minutes`. `promote` and `deployment-events` use a `concurrency` group, so two promotions can never race.
- **Secrets.** The only secret is `GITHUB_TOKEN`. There are no repository secrets and no cloud credentials.

## Ecom-Base: `release`

Trigger: `push: tags: ['*-v*']`. The tag's prefix is the variant (`base` or `cicd-faulty-release`), and the rest is the version. GitHub runs the workflow from the tagged commit, so it only works for commits that contain it ([ADR-0002](adr/0002-fault-variant-images.md#update-2026-12-12-where-variants-branch-from)).

| Job | Steps | Permissions |
|---|---|---|
| `parse` | Split the tag into variant and version. Reject anything that isn't an annotated tag `<variant>-v<major>.<minor>.<patch>`. Fail if `ghcr.io/mleager/ecom-<variant>:<version>` already exists (FR-004). Read the tag annotation's `Description:` trailer, which is required for variants, and `Schema-Breaks-Below:`, which is optional | `contents: read`, `packages: read` |
| `go` | `scripts/dev.sh check` (format, generate check, vet, govulncheck, unit tests) | `contents: read` |
| `integration` | PostgreSQL 16 from Ecom-Base's `compose.yaml` (pinned by digest, with the role setup a service container would lack), then `scripts/dev.sh integration --race` | `contents: read` |
| `frontend` | `npm ci`, `typecheck`, `npm test` | `contents: read` |
| `image` (needs all of the above) | Build with `VERSION`, `REVISION`, `VARIANT` and `DESCRIPTION` build args, plus the schema labels below, and check the result, all in `release-evidence.sh`. Then Trivy (fail on fixable CRITICAL, SARIF to code scanning), push, and `actions/attest` on the pushed digest (`attest-build-provenance` is now only a wrapper around it). The attestation is stored by GitHub, not in GHCR | `contents: read`, `packages: write`, `id-token: write`, `attestations: write`, `security-events: write` |
| `publish` | Create a GitHub Release for the tag: image reference with digest, verify command, Trivy summary, the evidence (labels included) and a link to the run | `contents: write`, `actions: read` |

### Schema labels

The rollback compatibility check ([ROLLBACK_PLAN.md](ROLLBACK_PLAN.md#compatibility-check)) needs each image to say what it does to the schema. `release-evidence.sh` adds the labels with `docker build --label`, so the Dockerfile doesn't change.

| Label | Value | Source |
|---|---|---|
| `io.github.mleager.ecom.schema.latest` | The highest migration number in the image | The highest-numbered file in `backend/migrations/` |
| `io.github.mleager.ecom.schema.minimum` | The oldest schema the build runs against | The `MinSchemaVersion` constant |
| `io.github.mleager.ecom.schema.breaks-below` | After this release's migrations, releases whose `schema.latest` is below this number stop working. Absent for expand-only releases | The tag trailer `Schema-Breaks-Below:`, which the release author declares |

`breaks-below` is a human declaration, and a missing one is exactly how the unsafe-migration incident happens. The `cicd-unsafe-migration` variant is published **without** it, on purpose, as a careless release would be. Its [postmortem](postmortems/2026-12-20-unsafe-migration.md#action-items) proposes that Ecom-Base CI fail a release tag whose new migrations drop or rename a column or table unless it has the trailer; that is an Ecom-Base change, not made here.

Release 1.0.0 was published before these labels existed. `promote` and `compat-check` need its values, so they carry one exception, keyed by its digest: `latest` 16, `minimum` 16, from Ecom-Base's `docs/RELEASE.md`. Any other image without the labels is refused.

### Ecom-Base: `browser-tests`

Manual only (FR-005). It starts PostgreSQL; the test harness starts the API itself. It runs one Playwright group per matrix entry, one at a time. The input is a git ref, defaulting to `main`, resolved once so every group tests the same commit. Each group's report is uploaded as an artifact: a pass/fail log, because Ecom-Base's reporter leaves out page contents and passwords.

## This repo: `promote`

Inputs: `repository` (for example `ecom-cicd-faulty-release`), `version`, `digest` (`sha256:…`).

```mermaid
flowchart LR
  i[inputs] --> v[verify] --> g{{production<br/>environment approval}} --> p[open PR] --> c[maintainer approves<br/>the ci run, then merges]
```

| Job | Steps | Permissions |
|---|---|---|
| `verify` | `scripts/promote-verify.sh` (locally `make promote-verify`), stopping at the first failure: 1. Input format: `repository` matches `^ecom-[a-z0-9-]+$`, `version` is a plain version, `digest` is `sha256:` plus 64 hex characters. 2. `regctl image digest ghcr.io/mleager/<repository>:<version>`: the tag must resolve to `digest`. 3. Labels: `version`, `variant` and `title` match the inputs; `source` is the Ecom-Base repository; read the schema labels (an image without them is refused, except 1.0.0 by its digest). 4. **Contract guard (FR-015):** if `schema.breaks-below` is set and the release now in `values.yaml` has a lower `schema.latest`, stop; also stop if the deployed release sets `schema.breaks-below` above this image's `schema.latest` (a rollback past a contract; for a contract further back, `compat-check` reads the history). It reads the deployed release from `deploy/envs/production/values.yaml` and its labels from GHCR. 5. `gh attestation verify oci://ghcr.io/mleager/<repository>@<digest> --repo mleager/Ecom-Base --signer-workflow mleager/Ecom-Base/.github/workflows/release.yml`. 6. Trivy rescan of the digest, failing on fixable CRITICAL. 7. Write a verification summary to the job summary and as an output | `contents: read`, `packages: read`, `attestations: read` |
| `approve` | `environment: production` (required reviewer: the maintainer). No real steps: the wait for approval is the job | none |
| `open-pr` | `scripts/promote-pr.sh`, from the commit `verify` checked (a dry run outside Actions). Read the approver from the run's Environment approvals, and stop if there is none. Create branch `promote/<repository>-<version>-<short digest>`. Change only the four `image.*` lines in `deploy/envs/production/values.yaml`, checked with yq. Commit as `github-actions[bot]`, push, open the PR with the summary and approver in its body, label it `promotion` | `contents: write`, `pull-requests: write`, `actions: read` (the approvals) |

Because the PR is opened with `GITHUB_TOKEN`, GitHub holds its `ci` run until the maintainer clicks **Approve workflows to run** on the PR. Starting `ci` with `workflow_dispatch` instead doesn't work: those runs don't satisfy required checks ([ADR-0005](adr/0005-promotion-approval-and-gitops.md#spike-result-2026-12-12)). The PR body reminds the maintainer to approve the run.

Repository settings the maintainer sets once, before the first run:

| Setting | Where | Value |
|---|---|---|
| `production` Environment | Settings → Environments | Required reviewer: the maintainer. Deployment branches: `main` only |
| Workflow permissions | Settings → Actions → General | "Allow GitHub Actions to create and approve pull requests" on, so `open-pr` can open the PR with `GITHUB_TOKEN` |
| `promotion` label | Issues → Labels | Created once; `open-pr` adds it and `policy` keys on it |

## This repo: `ci`

Triggers: `pull_request`, `push` to `main`. These are the required checks for `main`. Their names are stable because branch protection refers to them.

| Check | What it runs |
|---|---|
| `lint` | `actionlint` (it also runs shellcheck on `run:` blocks), `shellcheck` on every `*.sh`, and `helm lint` on the charts. YAML syntax is covered by actionlint, helm and kubeconform, so there's no separate yamllint |
| `render` | `helm template` of the `ecom` chart with the production values, the `lab-data`, `git-mirror` and `lab-traffic` charts, the Argo CD Application and the lab's own manifests, validated with `kubeconform`. The custom resource schemas are generated from the platform charts pinned in `versions.env`, so they match the cluster. Unknown fields are errors |
| `policy` | `scripts/policy-check.sh` on the rendered manifests and lab files: every `image:` is pinned by digest (SEC-003), no `latest`, the pod security settings of SEC-006 and a memory limit are present, no chart contains a Secret, and no Service exposes the metrics port. The platform charts are rendered too, for the image rule only. On a promotion PR (branch `promote/…` or label `promotion`) it also checks that the diff touches only `image.*` in the production values, and that `image.*` is a GHCR repository, version, digest and matching variant. The job checks out two commits so it can compare with the base |
| `analysis-queries` | `promtool` checks the PromQL in the AnalysisTemplates and the Grafana dashboards for syntax, and that each template uses only its own arguments. The real test is in the lab ([TEST_PLAN.md](TEST_PLAN.md)) |

Every check runs its tool from an image pinned by digest in `versions.env` (`make test` locally, the same targets in `ci`), so local and CI results match.

Branch protection on `main`: pull requests required; required checks `lint` and `policy` from milestone 1, plus `render` (milestone 3) and `analysis-queries` (milestone 4) once they exist; no force pushes; the rule applies to administrators too. Because there is only one maintainer, approving reviews aren't required: the `promote` Environment approval is the review step ([ADR-0005](adr/0005-promotion-approval-and-gitops.md)).

## This repo: `deployment-events`

Trigger: `on: status`. The workflow runs from `main` and returns at once unless `context == 'deploy/production'`.

| State | Action | Permissions |
|---|---|---|
| `pending`, `success`, `error`, `failure` | Create or update the GitHub Deployment for that commit in the `production` environment, mapping the state | `deployments: write` |
| `failure` | If the failing commit changed `deploy/envs/production/values.yaml`, those values haven't changed on `main` since, and no `revert/<short sha>` branch exists: create that branch, `git revert` the commit (`-m 1` for a merge), and open a PR that names the failed status and shows the diff. The PR also says whether the failed release applied migrations, from both images' `schema.latest` labels, and when it did, warns that merging deploys the previous release onto the new schema and gives the `make compat-check` command to run first. Its `ci` run waits for approval, as in `promote`. The script is `scripts/deployment-event.sh`, a dry run outside Actions | `contents: write`, `pull-requests: write` |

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
