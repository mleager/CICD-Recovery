# Scenario expand-contract, step 2-rollback

| | |
|---|---|
| Mode | `local` |
| Stable release | `sha256:2cafaf458d18c274a414ee0519a8be9b80b37fce3ac7831f453dc9c473f11114`, commit `1b834f9c7711` |
| Released | `ghcr.io/mleager/ecom-base:1.0.1@sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889` |
| Staged commit | `ae70e50079ff` |
| Outcome | **promoted** (expected promoted) |
| Abort | did not abort |
| Window | 2026-12-21T18:18:45Z to 2026-12-21T18:29:27Z |

## Targets

| Target | Measured |
|---|---|
| NFR-004 detection | not measured |
| NFR-005 limited impact | not measured |

## Checks

```text
PASS  the step was promoted: the Rollout is Healthy on 85aef8f79e4e
PASS  no AnalysisRun of this step's canary failed
      5xx ratio over the 553 s since the change reached the Rollout: 0
PASS  the 5xx ratio over the step is below 0.01
      live schema: 17
PASS  the live schema is still 17: the rollback kept the expand migration
```

Files: `timeline.md`, `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml`, `argocd-history.json`, `events.json`, `metrics/`, and in gitops mode `github.json`. Canary logs are in `raw/`, which is not committed.
