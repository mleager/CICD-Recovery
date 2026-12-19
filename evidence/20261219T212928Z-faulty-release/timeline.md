| Time (UTC) | Event |
|---|---|
| 2026-12-19T21:28:30Z | Job/db-bootstrap: Created pod: db-bootstrap-65l75 |
| 2026-12-19T21:29:28Z | scenario started (local mode) |
| 2026-12-19T21:29:49Z | Argo CD sync of 38dda6f started |
| 2026-12-19T21:29:49Z | Job/migrate: Created pod: migrate-7x5qv |
| 2026-12-19T21:30:00Z | Argo CD sync of 38dda6f finished |
| 2026-12-19T21:30:00Z | change seen on the Rollout: ecom-cicd-faulty-release 1.0.0 |
| 2026-12-19T21:30:00Z | first canary pod created |
| 2026-12-19T21:30:03Z | first canary pod ready |
| 2026-12-19T21:31:03Z | analysis canary-error-ratio: Failed ([0.09748653257427077]) |
| 2026-12-19T21:31:03Z | analysis canary-p95: Successful ([0.004845649163737648]) |
| 2026-12-19T21:31:03Z | analysis canary-traffic: Successful ([230.06624]) |
| 2026-12-19T21:31:03Z | analysis error-ratio-delta: Failed ([0.09748653257427077]) |
| 2026-12-19T21:31:03Z | analysis latency-ratio: Successful ([0.09691298327475295]) |
| 2026-12-19T21:31:03Z | analysis service-error-ratio: Successful ([0.009303607488760685]) |
| 2026-12-19T21:31:33Z | analysis canary-error-ratio: Failed ([0.09646643017643143]) |
| 2026-12-19T21:31:33Z | analysis canary-p95: Successful ([0.004841836916345659]) |
| 2026-12-19T21:31:33Z | analysis canary-traffic: Successful ([346.06080000000003]) |
| 2026-12-19T21:31:33Z | analysis error-ratio-delta: Failed ([0.09646642665374425]) |
| 2026-12-19T21:31:33Z | analysis latency-ratio: Successful ([0.09683673832691317]) |
| 2026-12-19T21:31:33Z | analysis service-error-ratio: Successful ([0.013806980231019483]) |
| 2026-12-19T21:31:33Z | Rollout AnalysisRunFailed: Background Analysis Run 'ecom-669bcdd68f-26' Status New: 'Failed' Previous: 'Running' |
| 2026-12-19T21:31:33Z | Rollout RolloutAborted: Rollout aborted update to revision 26: Background analysis phase error/failed: Metric "canary-error-ratio" assessed Failed due to failed (2) > failureLimit (1) |
| 2026-12-19T21:31:33Z | the Rollout aborted |
| 2026-12-19T21:31:37Z | outcome seen: aborted |
| 2026-12-19T21:33:38Z | containment checked |
| 2026-12-19T21:33:39Z | Argo CD sync of 0a03495 started |
| 2026-12-19T21:33:39Z | Job/migrate: Created pod: migrate-gtf5p |
| 2026-12-19T21:33:47Z | Argo CD sync of 0a03495 finished |
| 2026-12-19T21:33:51Z | recovered: Healthy on the stable release |
