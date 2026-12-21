# Scenario expand-contract, step 4-contract

| | |
|---|---|
| Mode | `local` |
| Stable release | `sha256:2cafaf458d18c274a414ee0519a8be9b80b37fce3ac7831f453dc9c473f11114`, commit `d76721c53641` |
| Released | `ghcr.io/mleager/ecom-cicd-contract:1.0.0@sha256:e67d1fe81a972c68d959e6dc2e1cd2a47f86af9e67074ba1a980d46f187c3353` |
| Staged commit | `313cfd4f5531` |
| Outcome | **promoted** (expected promoted) |
| Abort | did not abort |
| Window | 2026-12-21T19:25:45Z to 2026-12-21T19:36:53Z |

## Targets

| Target | Measured |
|---|---|
| NFR-004 detection | not measured |
| NFR-005 limited impact | not measured |

## Checks

```text
PASS  the step was promoted: the Rollout is Healthy on e67d1fe81a97
PASS  no AnalysisRun of this step's canary failed
      5xx ratio over the 554 s since the change reached the Rollout: 0
PASS  the 5xx ratio over the step is below 0.01
      live schema: 18
PASS  the live schema is 18
      products.image_url columns left: 0
PASS  products.image_url is gone
      ecom-base@sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889: compatible false; ecom-cicd-contract 1.0.0 (313cfd4) breaks releases below schema 17; the target has 16; probe: catalog_list: returned 500; probe: product_detail: no product id from the catalog list
PASS  compat-check refuses 1.0.1 on schema 18, by its labels and by the probe
      ecom-cicd-expand@sha256:2cafaf458d18c274a414ee0519a8be9b80b37fce3ac7831f453dc9c473f11114: compatible true; no reasons
PASS  compat-check accepts expand on schema 18: expand is the rollback target now
```

Files: `timeline.md`, `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml`, `argocd-history.json`, `events.json`, `metrics/`, and in gitops mode `github.json`. Canary logs are in `raw/`, which is not committed.
