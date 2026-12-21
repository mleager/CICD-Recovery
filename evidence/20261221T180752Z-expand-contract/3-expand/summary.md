# Scenario expand-contract, step 3-expand

| | |
|---|---|
| Mode | `local` |
| Stable release | `sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889`, commit `ae70e50079ff` |
| Released | `ghcr.io/mleager/ecom-cicd-expand:1.0.0@sha256:2cafaf458d18c274a414ee0519a8be9b80b37fce3ac7831f453dc9c473f11114` |
| Staged commit | `274e0bbb1227` |
| Outcome | **promoted** (expected promoted) |
| Abort | did not abort |
| Window | 2026-12-21T18:29:30Z to 2026-12-21T18:40:36Z |

## Targets

| Target | Measured |
|---|---|
| NFR-004 detection | not measured |
| NFR-005 limited impact | not measured |

## Checks

```text
PASS  the step was promoted: the Rollout is Healthy on 2cafaf458d18
PASS  no AnalysisRun of this step's canary failed
      5xx ratio over the 553 s since the change reached the Rollout: 0
PASS  the 5xx ratio over the step is below 0.01
      live schema: 17
PASS  the live schema is 17
      product 06e47a5b-7787-46c1-bf4b-4a744928c1ca: image_url write gave image_location https://example.com/old-column.png; image_location write gave image_url https://example.com/new-column.png
PASS  the trigger copies image_url to image_location and back
      ecom-base@sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889: compatible true; no reasons
PASS  compat-check accepts 1.0.1 on schema 17: rolling back is safe
```

Files: `timeline.md`, `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml`, `argocd-history.json`, `events.json`, `metrics/`, and in gitops mode `github.json`. Canary logs are in `raw/`, which is not committed.
