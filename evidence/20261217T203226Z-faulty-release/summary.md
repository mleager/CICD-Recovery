# Scenario faulty-release

| | |
|---|---|
| Mode | `gitops` |
| Stable release | `sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889`, commit `2615657abdfe` |
| Released | `ghcr.io/mleager/ecom-cicd-errors:1.0.0@sha256:86c96d97a25d13ff423f404e256cc32b44eed6e34a539670fa10b99d8665da8c` |
| Staged commit | `the merged p` |
| Outcome | **aborted** (expected aborted) |
| Window | 2026-12-17T20:32:26Z to 2026-12-17T20:52:43Z |

## Targets

| Target | Measured |
|---|---|
| NFR-004 detection | 90 s from the first ready canary pod (2026-12-17T20:39:43Z) to the abort (2026-12-17T20:41:13Z): met (≤ 300 s) |
| NFR-005 limited impact | 21.5% of requests between staging and the abort (91 s) went to the canary: met (about 20%) |

## Checks

```text
PASS  an AnalysisRun of the canary failed, with canary-error-ratio failing
PASS  the Rollout aborted (status.abort is true)
PASS  every running ecom pod runs the stable digest 85aef8f79e4e
      stable 5xx ratio over 91 s after the abort: 0
PASS  the stable 5xx ratio after the abort is below 0.01
PASS  the Rollout is Healthy on the stable digest 85aef8f79e4e
PASS  every running ecom pod runs the stable digest
```

Files: `timeline.md`, `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml`, `argocd-history.json`, `events.json`, `metrics/`. Canary logs are in `raw/`, which is not committed.
