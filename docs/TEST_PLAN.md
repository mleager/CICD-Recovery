# Test plan

**Status:** Design accepted (2026-12-11). Every requirement in [PRD.md](PRD.md) maps to the check that proves it. Outcomes are recorded in RESULTS.md only after a real run (NFR-008).

## Levels

| Level | Where | What it proves |
|---|---|---|
| **Static** | `make test` and the `ci` workflow | Charts render and validate, images are pinned, security settings are present, workflows and scripts lint cleanly |
| **Pipeline** | Real runs of `release`, `promote`, `deployment-events` | Gates block what they should: a bad digest, a missing attestation, a critical CVE, an unapproved run |
| **Lab** | `make lab-up` on kind | The platform and baseline come up healthy; baseline rollouts don't abort falsely |
| **Scenario** | `make scenario-run` | Each failure is contained and recovered as designed; each `check.sh` asserts the outcome |

## Requirement coverage

| Requirement | Verification | Level |
|---|---|---|
| FR-001 – FR-004, FR-006 | A throwaway variant tag (`pipeline-test-v0.0.1`): every job passes; the image has the expected labels and attestation; running the whole workflow again for the same tag fails at `parse`. The test package, release and tag are deleted afterwards | Pipeline |
| FR-002 negative | The job's own scan script, Ecom-Base's `scripts/image-scan.sh`, on a deliberately old image: it fails. Done locally on 2026-12-12 with `debian:11.0` (17 fixable CRITICAL) | Pipeline (run locally) |
| FR-005 | Manual run of `browser-tests`: 348 tests pass | Pipeline |
| FR-010 negative cases | `promote` with: a wrong digest for the tag; a tag-only input; an image without attestation (1.0.0); a mismatched variant label. Each stops in `verify` with a clear message | Pipeline |
| FR-011 – FR-013 | `promote` with a valid variant: pauses for approval; after approval opens a PR touching only `image.*`; the PR's `ci` run starts once approved, and its checks are required | Pipeline |
| FR-014 | A configuration PR runs the same checks and deploys as a canary | Scenario (failing health) |
| FR-015 | `promote` with `cicd-contract` while 1.0.1 is deployed is refused; while `cicd-expand` is deployed it passes. `promote-verify` with 1.0.1 while `cicd-contract` is deployed is refused | Pipeline; the last case locally, with `values.yaml` changed in a scratch worktree |
| FR-016 | `compat-check` returns the verdicts of the compatibility matrix in [RELEASE_STRATEGY.md](RELEASE_STRATEGY.md#compatibility-matrix-release--schema) for each cell the scenarios reach | Scenario |
| FR-020 | A manual `kubectl edit` of the Rollout is reverted by self-heal within one polling interval | Lab |
| FR-021 | A variant with a failing migration (`migrate` exits 1) leaves the Rollout untouched and the sync `Failed` | Lab (one-off negative test) |
| FR-022 – FR-025 | Faulty-release and failing-health scenarios | Scenario |
| FR-023 calibration | **Baseline stability:** 5 consecutive configuration-only rollouts of 1.0.0 (for example, changing a pod annotation) complete with no abort and no inconclusive result | Lab |
| FR-023 inconclusive | Stop the traffic generator during a canary: the analysis becomes inconclusive and the rollout pauses, never promotes | Lab |
| FR-026, FR-027 | After the faulty-release and failing-health aborts in gitops mode: a revert PR opened by the workflow exists, references the failing status and restores the stable release (1.0.1) after merge; `scripts/deployment-event.sh` dry runs cover the cases it must skip | Scenario |
| FR-028, FR-029 | The dashboard shows non-zero canary and stable traffic during every scenario | Lab |
| FR-030 – FR-032 | Each scenario's evidence folder contains every file in TECHNICAL_DESIGN.md's export table; GitHub shows the commit statuses and Deployments (gitops mode only) | Scenario |
| FR-040, NFR-007 | `lab-up` from nothing, `lab-down`, then `docker ps -a`, `docker volume ls`, `docker network ls` show nothing from the lab | Lab |
| FR-041 – FR-045 | `scenarios/<name>/check.sh`, below | Scenario |
| FR-046 | The `scenarios` workflow passes on a GitHub runner | Pipeline (Could) |
| NFR-001, NFR-003 | `lab-up` time and peak cluster memory, measured and recorded | Lab |
| NFR-002 | The `policy` check: digests and exact versions only; `versions.env` holds every pin | Static |
| NFR-004 – NFR-006 | Computed by `evidence.sh` from timestamps and per-hash request counts | Scenario |
| NFR-009 | Every scenario passes in `local` mode with no token set | Scenario |
| SEC-001 | Search the workflows and repo for kubeconfig, cluster endpoints or cluster-credential secrets: none | Static |
| SEC-002, SEC-003, SEC-006 | The `policy` and `lint` checks | Static |
| SEC-004 | The FR-010 negative case without attestation | Pipeline |
| SEC-005 | Search every evidence bundle for each generated secret value, which `evidence.sh` knows: no match | Scenario |
| SEC-006 network | From a debug pod in `lab`, port 9464 and PostgreSQL are unreachable; from Prometheus, 9464 is reachable | Lab |
| SEC-007 | `openssl s_client` against the API and Mailpit; `pg_stat_ssl` shows `ssl = true` for every app connection | Lab |
| SEC-008 | `ecom_app` can't `CREATE TABLE`; the migrate Job's connections use `ecom_migrator` | Lab |
| SEC-009 | The token's permissions page screenshot and a failed attempt to push with it, recorded once | Pipeline |

## Scenario checks

Each `check.sh` reads the cluster and Prometheus, and exits 0 only when every line holds.

| Scenario | Asserts |
|---|---|
| `faulty-release` | An AnalysisRun has phase `Failed` with `canary-error-ratio` failing; Rollout `status.abort == true`; every running `ecom` pod has the stable digest (1.0.1); stable 5xx ratio after the abort is below 0.01; after the revert (gitops) or the mirror reset (local) the Rollout is `Healthy` on the stable digest |
| `failing-health` | No canary pod was ever ready (`kube_pod_status_ready` from kube-state-metrics); canary request count is 0; the abort reason is the progress deadline; no AnalysisRun of the canary failed; every running pod is on the stable template; stable 5xx ratio is below 0.01 |
| `unsafe-migration` | Live schema is 17 after the abort; `service-error-ratio` failed and `canary-error-ratio` never did; the Rollout aborted; the stable 5xx ratio since the migration is above 0.5; `compat-check` against 1.0.1 says incompatible; in gitops mode, the automatic revert PR was closed unmerged. After the roll forward: `Healthy` on the variant, every pod runs it, and the 5xx ratio is below 0.01 |
| `expand-contract` | After each of the four steps: the Rollout is `Healthy` on the step's release, no AnalysisRun of its canary failed, and the 5xx ratio over the step is below 0.01. Expand: schema 17, the trigger copies writes both ways, `compat-check` accepts 1.0.1. Rollback to 1.0.1: schema still 17. Contract: schema 18, `image_url` gone, `compat-check` refuses 1.0.1 by labels and probe and accepts `cicd-expand` |

## What isn't tested here

- **The application's behaviour.** That's Ecom-Base's suite; its release run is linked as evidence.
- **Load beyond the lab traffic level.** That's Project 4.
- **Behaviour on a cloud cluster.** The scenarios assume any conformant Kubernetes, and only kind is exercised.
