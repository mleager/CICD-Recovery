# Scenario faulty-release

| | |
|---|---|
| Mode | `local` |
| Stable release | `sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889`, commit `0a034959b83d` |
| Released | `ghcr.io/mleager/ecom-cicd-faulty-release:1.0.0@sha256:208eb608b16cc3b5a6f6a4dc2e128eab915f170ac3bf599ff523a6a213b7fb01` |
| Staged commit | `38dda6f033c7` |
| Outcome | **aborted** (expected aborted) |
| Abort | 2026-12-19T21:31:33Z: RolloutAborted: Rollout aborted update to revision 26: Background analysis phase error/failed: Metric "canary-error-ratio" assessed Failed due to failed (2) > failureLimit (1) (93 s after the first canary pod was created) |
| Window | 2026-12-19T21:29:28Z to 2026-12-19T21:33:53Z |

## Targets

| Target | Measured |
|---|---|
| NFR-004 detection | 90 s from the first ready canary pod (2026-12-19T21:30:03Z) to the abort (2026-12-19T21:31:33Z): met (≤ 300 s) |
| NFR-005 limited impact | 18.8% of requests between staging and the abort (93 s) went to the canary: met (about 20%) |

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
