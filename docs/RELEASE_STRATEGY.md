# Release strategy

**Status:** Design accepted (2026-12-11). This document covers how a release reaches traffic, how it's judged, and what each fault variant does. The decisions behind it are [ADR-0006](adr/0006-replica-canary-with-prometheus-analysis.md) (canary and analysis) and [ADR-0008](adr/0008-migrations-as-presync-hook.md) (migration timing).

Every threshold below was calibrated in milestone 4 against six normal releases and kept; the data and the reason for each value are in [RESULTS.md](RESULTS.md#thresholds-after-calibration).

## Release types

| Type | What changes in Git | Goes through |
|---|---|---|
| Image release | `image.repository`, `image.version`, `image.digest` in `deploy/envs/production/values.yaml` | Promotion workflow, then PR, then canary |
| Configuration release | Any other value, such as settings or the CA reference | PR, then canary. Any pod-template change is a new revision |
| Rollback | A revert of an earlier values commit | PR, then canary, after the compatibility check ([ROLLBACK_PLAN.md](ROLLBACK_PLAN.md)) |

Every release gets a canary, including rollbacks. A rollback to a known-good digest passes its analysis quickly. Skipping the canary would need a second code path that is rarely exercised.

## Rollout

| Setting | Value | Why |
|---|---|---|
| Replicas | 5 | One pod is 20% of the replica count |
| `maxSurge` / `maxUnavailable` | 1 / 0 | Capacity never drops below 5 ready pods |
| Steps | `setWeight 20` → pause 3m → `40` → pause 2m → `60` → pause 2m → `80` → pause 2m → 100% | The longest exposure happens at the smallest share. A full rollout takes about 10 minutes |
| `progressDeadlineSeconds` | 300 | A canary that isn't ready within 5 minutes counts as failed |
| `progressDeadlineAbort` | `true` | Missing the deadline aborts the rollout instead of leaving it stuck |
| Background analysis | Starts at step 1, runs until 100% | Detection doesn't wait for the next step |

With replica-based weights, "20%" means one pod out of five behind a single Service. Its real share of traffic is about 20%, and only as even as kube-proxy's balancing. The share actually measured is recorded with each result (NFR-005).

## Analysis

The `ecom-canary` AnalysisTemplate receives two pod-template hashes:
- `canary`, from `podTemplateHashValue: Latest`
- `stable`, from `podTemplateHashValue: Stable`

Prometheus keeps each pod's `rollouts_pod_template_hash` label when it scrapes, so every query can select one side. Health probes are never in these metrics: Ecom-Base excludes `/health/*` from its HTTP instruments.

Queries use a 2-minute window and run every 30 seconds. The first one waits 1 minute after the analysis starts: a canary that has only just started hasn't had 100 requests yet, so measuring at once would pause every release as inconclusive. `$H` below stands for the series selector `http_server_request_duration_seconds_count{namespace="ecom", rollouts_pod_template_hash="<hash>"}`.

| Metric | Query (shortened) | Pass | Fail | Otherwise |
|---|---|---|---|---|
| `canary-traffic` | `sum(increase($H{canary}[2m]))` | ≥ 100 requests | none | Inconclusive: too little data to judge |
| `canary-error-ratio` | 5xx / all, canary pods | < 0.01 | ≥ 0.01 | |
| `error-ratio-delta` | canary ratio − stable ratio | ≤ 0.005 | > 0.005 | |
| `canary-p95` | `histogram_quantile(0.95, …canary…)` | < 0.5 s | ≥ 0.5 s | |
| `latency-ratio` | canary p95 / max(stable p95, 0.05 s) | ≤ 1.5 | > 1.5 | |
| `service-error-ratio` | 5xx / all, **all** `ecom` pods | < 0.02 | ≥ 0.02 | |

Rules:

- **Too little data is never a pass.** Every ratio query is guarded with `or vector(0)` on the numerator only. An empty numerator means zero errors, but the request count is checked separately by `canary-traffic`.
- **`failureLimit: 1` per metric.** Two failed measurements in a row abort the rollout. One noisy sample can't.
- **`consecutiveErrorLimit: 4`.** If Prometheus can't be queried for 2 minutes, the run errors and the rollout aborts. An unobservable canary is not promoted.
- **Inconclusive pauses the rollout** (the Application shows `Suspended`). A person decides with `kubectl argo rollouts promote` or `abort`. That decision is written to the evidence.
- **The service-wide guard exists for the unsafe-migration case**, where the *stable* pods are the ones failing ([ARCHITECTURE.md](ARCHITECTURE.md#how-each-scenario-plays-out)).

### What abort does

1. Argo Rollouts scales the canary ReplicaSet to 0 at once, and all traffic goes back to the stable pods. `abortScaleDownDelaySeconds` would keep the pods for a while, but it only works with a traffic router. So `scenario.sh` must save the canary's logs while the rollout runs, not after the abort.
2. The Rollout becomes `Degraded`, and so does the Argo CD Application.
3. Argo CD posts a `failure` commit status. The `deployment-events` workflow opens the revert PR ([ADR-0010](adr/0010-deployment-events-via-commit-statuses.md)).
4. Until the revert merges, Git still names the bad digest. Argo CD shows the Application out of health but in sync. The Rollout won't retry the aborted revision by itself.

## Lab traffic

Canary analysis is only as good as the traffic it sees. The `lab` namespace runs k6 at a constant arrival rate, spread over 4 pods.

| Share | Requests | Why |
|---|---|---|
| 45% | `GET /api/v1/products` (search and paging) | The hot browse path |
| 50% | `GET /api/v1/products/{id}`, ids chosen evenly from the 42 visible products | Product detail; the errors variant fails here |
| 5% | A guest adds an item to the cart. Each k6 pod keeps one guest session | A write path that uses the database and the rate limiters |

- **Rate:** 20 requests per second in total, so about 4 per second reach a single canary pod: around 480 requests per 2-minute window, well above the 100-request floor.
- **Rate limits:** Ecom-Base limits guests per client address: 5 new sessions an hour and 30 writes a minute. In the cluster the address is the k6 pod's, so one pod could not send 1 write a second. Each of the 4 pods creates one session and writes 15 times a minute. Product reads have no limit. A 429 counts as a 4xx, so it never affects the 5xx ratios, but the dashboard shows it.
- **Connections:** every request opens a new one. Kubernetes balances connections, not requests, so with connections kept open a new canary pod would get almost no traffic.

### Lab catalog

A seed Job builds the catalog through the public API, as an operator would. It registers a user, promotes that user to administrator with the SQL procedure from Ecom-Base's operations runbook, then calls `POST /api/v1/admin/products` and sets stock. The catalog has:

- the 36 products of Ecom-Base's `fixtures/catalog.v1.json`, whose descriptions are 49–73 characters
- **8 extra products with long descriptions (1,000–2,000 characters)**, which is realistic marketing copy

Two of the 36 are retired, so shoppers see 42 products. The 8 long ones get about 19% of product-detail requests, or about 9.5% of all requests.

## Fault-variant catalogue

Each variant is built from a `variant/<name>` branch in Ecom-Base, taken from the latest base release tag and never merged ([ADR-0002](adr/0002-fault-variant-images.md#update-2026-12-17-variants-branch-from-the-base-release)). A variant is named after its scenario, or after its step when a scenario needs two releases ([ADR-0002](adr/0002-fault-variant-images.md#update-2026-12-19-variants-are-named-after-their-scenario)). It is tagged `<name>-v1.0.0` and published as `ecom-<name>:1.0.0`. Its `DESCRIPTION` label states the fault. Every variant release must pass the full, unchanged Ecom-Base test suite in its release workflow. That release run is part of the scenario's evidence, because it shows the fault passing ordinary tests.

**Baseline:** since milestone 5 the deployed release is 1.0.1. It has the same application code and schema (16) as 1.0.0; only Go and `golang.org/x/net` changed (security releases). Where this document and [ROLLBACK_PLAN.md](ROLLBACK_PLAN.md) name 1.0.0 as the stable release, 1.0.1 behaves the same, and each scenario milestone updates the names as it runs.

| Variant | Application change against the base release | Production symptom | Expected analysis result |
|---|---|---|---|
| `cicd-faulty-release` | Product detail re-checks the stored description before serving it, through a 512-byte buffer, and returns 500 when it doesn't fit. The response shape is unchanged, because the Ecom-Base tests pin it | About 19% of product-detail requests fail. Fixtures (at most 73 characters) and existing tests never reach the branch | `canary-error-ratio` of about 0.095, so a fail within about 1–2 minutes. Measured: 0.08–0.10, aborted 90 s after the canary was ready ([RESULTS.md](RESULTS.md#milestone-6-faulty-release)) |
| `cicd-unsafe-migration` | Migration 17 renames `products.image_url` to `products.image_location`, and the code uses the new name. `MinSchemaVersion` becomes 17; no `breaks-below` is declared | After the PreSync migration, **stable 1.0.1 pods** fail every catalog read. The canary works | Canary metrics pass; **`service-error-ratio` fails**, and the abort sends traffic back to the broken stable pods. Measured: 0.45–0.46, then 0.66–0.67, aborted 90 s after the canary was ready ([RESULTS.md](RESULTS.md#milestone-9-unsafe-migration), [ROLLBACK_PLAN.md](ROLLBACK_PLAN.md#unsafe-migration)) |
| `cicd-expand` | Migration 17 adds `image_location`, backfills it, and adds a trigger that keeps both columns in step whichever one is written. The code reads and writes `image_location`, with explicit column lists. `MinSchemaVersion` becomes 17 | None. 1.0.1 still reads and writes `image_url` | Passes. Measured: no measurement failed in 3 runs ([RESULTS.md](RESULTS.md#milestone-10-expand-and-contract)) |
| `cicd-contract` | Built on `cicd-expand`: migration 18 drops the trigger and `image_url`. `MinSchemaVersion` becomes 18; `breaks-below` 17 is declared | None, provided expand is fully deployed first | Passes. Measured: no measurement failed in 3 runs |

Two notes on these variants:
- **The exact errors trigger is checked before it is fixed.** Milestone 6 confirms that no existing Ecom-Base test creates or reads a product description over 512 bytes; the fixtures and validation tests only check the 4,000-character input limit. If that ever changes, the threshold moves above the longest tested description.
- **The migration and expand variants both number their migration 17**, so each scenario starts from a freshly reset lab database (`make lab-reset-db`).
- **An expand release lists its columns.** sqlc expands `*` into the column list when it generates code, so a query written with `*` under expand still names the column that contract drops. The first `cicd-expand` build did, and Ecom-Base's `TestProductsAfterContract` caught it ([RESULTS.md](RESULTS.md#milestone-10-expand-and-contract)).

### Compatibility matrix (release × schema)

| Release ↓ / schema → | 16 (base) | 17 (rename) | 17 (expand) | 18 (contract) |
|---|---|---|---|---|
| `base` 1.0.0, 1.0.1 | ✅ | ❌ catalog reads fail | ✅ (trigger keeps `image_url` current) | ❌ |
| `cicd-unsafe-migration` | ❌ not ready (needs 17) | ✅ | n/a | n/a |
| `cicd-expand` | ❌ not ready (needs 17) | n/a | ✅ | ✅ |
| `cicd-contract` | ❌ not ready | n/a | ❌ not ready (needs 18) | ✅ |

Rolling back is safe when the target release has ✅ in the column of the schema that is currently live. The matrix is what the rollback compatibility check implements ([ROLLBACK_PLAN.md](ROLLBACK_PLAN.md#compatibility-check)).
