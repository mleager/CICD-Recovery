# Scenario failing-health

| | |
|---|---|
| Mode | `gitops` |
| Stable release | `sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889`, commit `744ee7dd96b9` |
| Change | `config.databaseCAConfigMap: lab-untrusted-ca` (configuration only, same image) |
| Staged commit | `the merged P` |
| Outcome | **aborted** (expected aborted) |
| Abort | 2026-12-19T01:04:36Z: RolloutAborted: Rollout aborted update to revision 24: ReplicaSet "ecom-bcb99b8b4" has timed out progressing. (301 s after the first canary pod was created) |
| Window | 2026-12-19T00:57:04Z to 2026-12-19T01:09:38Z |

## Targets

| Target | Measured |
|---|---|
| NFR-004 detection | does not apply: no canary pod became ready, so analysis never ran |
| NFR-005 limited impact | 0% of requests between staging and the abort (301 s) went to the canary: met (about 20%) |

## Checks

```text
      canary pods seen by kube-state-metrics: 1, most ever ready: 0
PASS  no canary pod was ever ready (kube_pod_status_ready)
      requests served by the canary: 0
PASS  the canary served no requests
PASS  the Rollout aborted at its progress deadline
PASS  no AnalysisRun of the canary failed: the deadline, not analysis, stopped it
PASS  every running ecom pod is on the stable template 7c94ff854b
      stable 5xx ratio over the 425 s since the change: 0
PASS  the stable 5xx ratio since the change is below 0.01
PASS  the Rollout is Healthy on the stable template 7c94ff854b
PASS  every running ecom pod is on the stable template
```

Files: `timeline.md`, `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml`, `argocd-history.json`, `events.json`, `metrics/`, and in gitops mode `github.json`. Canary logs are in `raw/`, which is not committed.
