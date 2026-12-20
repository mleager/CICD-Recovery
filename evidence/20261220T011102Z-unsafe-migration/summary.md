# Scenario unsafe-migration

| | |
|---|---|
| Mode | `local` |
| Stable release | `sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889`, commit `d0215070bae4` |
| Released | `ghcr.io/mleager/ecom-cicd-unsafe-migration:1.0.0@sha256:158a9ab9894bb3d52794863b43b90b9d746f7d88af5dcf38c3c49a4f496d61af` |
| Staged commit | `e05e40de4ae9` |
| Outcome | **aborted** (expected aborted) |
| Abort | 2026-12-20T01:13:33Z: RolloutAborted: Rollout aborted update to revision 2: Background analysis phase error/failed: Metric "service-error-ratio" assessed Failed due to failed (2) > failureLimit (1) (93 s after the first canary pod was created) |
| Window | 2026-12-20T01:11:02Z to 2026-12-20T01:18:10Z |

## Targets

| Target | Measured |
|---|---|
| NFR-004 detection | 90 s from the first ready canary pod (2026-12-20T01:12:03Z) to the abort (2026-12-20T01:13:33Z): met (≤ 300 s) |
| NFR-005 limited impact | 17.2% of requests between staging and the abort (92 s) went to the canary: met (about 20%) |

## Checks

```text
      live schema: 17
PASS  the live schema is 17: the migration stayed applied after the abort
PASS  an AnalysisRun of the canary failed, with service-error-ratio failing
PASS  canary-error-ratio never failed: the canary worked
PASS  the Rollout aborted (status.abort is true)
      stable 5xx ratio over the 232 s since the migration: 0.9490543572182184
PASS  the stable 5xx ratio since the migration is above 0.5
      compat-check: probe: catalog_list: returned 500; probe: product_detail: no product id from the catalog list
PASS  compat-check refused the stable release on schema 17
PASS  the Rollout is Healthy on the new release 158a9ab9894b
PASS  every running ecom pod runs the new release
      5xx ratio over the 121 s since the roll forward: 0
PASS  the 5xx ratio since the roll forward is below 0.01
```

Files: `timeline.md`, `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml`, `argocd-history.json`, `events.json`, `metrics/`, and in gitops mode `github.json`. Canary logs are in `raw/`, which is not committed.
