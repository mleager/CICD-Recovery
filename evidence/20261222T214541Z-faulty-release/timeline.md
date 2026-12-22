| Time (UTC) | Event |
|---|---|
| 2026-12-22T21:44:47Z | Job/db-bootstrap: Created pod: db-bootstrap-6v6hv |
| 2026-12-22T21:44:59Z | Argo CD sync of 3b5bd0c started |
| 2026-12-22T21:44:59Z | Job/migrate: Created pod: migrate-6mxxk |
| 2026-12-22T21:45:09Z | Argo CD sync of 3b5bd0c finished |
| 2026-12-22T21:45:41Z | scenario started (local mode) |
| 2026-12-22T21:46:20Z | Argo CD sync of b459b73 started |
| 2026-12-22T21:46:21Z | Job/migrate: Created pod: migrate-87qdl |
| 2026-12-22T21:46:33Z | Argo CD sync of b459b73 finished |
| 2026-12-22T21:46:33Z | first canary pod created |
| 2026-12-22T21:46:34Z | change seen on the Rollout: ecom-cicd-faulty-release 1.0.0 |
| 2026-12-22T21:46:40Z | first canary pod ready |
| 2026-12-22T21:47:40Z | analysis canary-error-ratio: Failed ([0.10917842811910715]) |
| 2026-12-22T21:47:40Z | analysis canary-p95: Successful ([0.004819598891367156]) |
| 2026-12-22T21:47:40Z | analysis canary-traffic: Successful ([210.724045]) |
| 2026-12-22T21:47:40Z | analysis error-ratio-delta: Failed ([0.10917842811910715]) |
| 2026-12-22T21:47:40Z | analysis latency-ratio: Successful ([0.09639197782734311]) |
| 2026-12-22T21:47:40Z | analysis service-error-ratio: Successful ([0.010611719882471053]) |
| 2026-12-22T21:48:10Z | analysis canary-error-ratio: Failed ([0.08461229570519015]) |
| 2026-12-22T21:48:10Z | analysis canary-p95: Successful ([0.004801988940802647]) |
| 2026-12-22T21:48:10Z | analysis canary-traffic: Successful ([346.8282860714286]) |
| 2026-12-22T21:48:10Z | analysis error-ratio-delta: Failed ([0.08461229570519015]) |
| 2026-12-22T21:48:10Z | analysis latency-ratio: Successful ([0.09603977881605293]) |
| 2026-12-22T21:48:10Z | analysis service-error-ratio: Successful ([0.012309326340687108]) |
| 2026-12-22T21:48:10Z | Rollout AnalysisRunFailed: Background Analysis Run 'ecom-669bcdd68f-2' Status New: 'Failed' Previous: 'Running' |
| 2026-12-22T21:48:10Z | Rollout RolloutAborted: Rollout aborted update to revision 2: Background analysis phase error/failed: Metric "canary-error-ratio" assessed Failed due to failed (2) > failureLimit (1) |
| 2026-12-22T21:48:10Z | the Rollout aborted |
| 2026-12-22T21:48:11Z | outcome seen: aborted |
| 2026-12-22T21:50:12Z | containment checked |
| 2026-12-22T21:50:13Z | Argo CD sync of 3b5bd0c started |
| 2026-12-22T21:50:13Z | Job/migrate: Created pod: migrate-mj6pv |
| 2026-12-22T21:50:20Z | Argo CD sync of 3b5bd0c finished |
| 2026-12-22T21:50:25Z | recovered: Healthy on the stable release |
