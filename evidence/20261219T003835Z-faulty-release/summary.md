# Scenario faulty-release

| | |
|---|---|
| Mode | `gitops` |
| Stable release | `sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889`, commit `743e55ed257e` |
| Released | `ghcr.io/mleager/ecom-cicd-errors:1.0.0@sha256:86c96d97a25d13ff423f404e256cc32b44eed6e34a539670fa10b99d8665da8c` |
| Staged commit | `the merged P` |
| Outcome | **aborted** (expected aborted) |
| Abort | 2026-12-19T00:45:08Z: RolloutAborted: Rollout aborted update to revision 22: Background analysis phase error/failed: Metric "canary-error-ratio" assessed Failed due to failed (2) > failureLimit (1) (93 s after the first canary pod was created) |
| Window | 2026-12-19T00:38:35Z to 2026-12-19T00:50:38Z |

## Targets

| Target | Measured |
|---|---|
| NFR-004 detection | 90 s from the first ready canary pod (2026-12-19T00:43:38Z) to the abort (2026-12-19T00:45:08Z): met (≤ 300 s) |
| NFR-005 limited impact | 20.4% of requests between staging and the abort (92 s) went to the canary: met (about 20%) |

## Checks

```text
PASS  an AnalysisRun of the canary failed, with canary-error-ratio failing
PASS  the Rollout aborted (status.abort is true)
PASS  every running ecom pod runs the stable digest 85aef8f79e4e
      stable 5xx ratio over 92 s after the abort: 0
PASS  the stable 5xx ratio after the abort is below 0.01
PASS  the Rollout is Healthy on the stable digest 85aef8f79e4e
PASS  every running ecom pod runs the stable digest
```

Files: `timeline.md`, `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml`, `argocd-history.json`, `events.json`, `metrics/`, and in gitops mode `github.json`. Canary logs are in `raw/`, which is not committed.
