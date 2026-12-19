| Time (UTC) | Event |
|---|---|
| 2026-12-19T21:39:28Z | Job/db-bootstrap: Created pod: db-bootstrap-vtkvc |
| 2026-12-19T21:40:11Z | scenario started (gitops mode) |
| 2026-12-19T21:44:49Z | Argo CD sync of 4a35df0 started |
| 2026-12-19T21:44:50Z | GitHub: deploy/production pending on 4a35df0 |
| 2026-12-19T21:44:50Z | Job/migrate: Created pod: migrate-9mh5j |
| 2026-12-19T21:44:58Z | Argo CD sync of 4a35df0 finished |
| 2026-12-19T21:44:58Z | first canary pod created |
| 2026-12-19T21:45:00Z | first canary pod ready |
| 2026-12-19T21:45:01Z | GitHub: Deployment of 4a35df0 in_progress |
| 2026-12-19T21:45:03Z | change seen on the Rollout: ecom-cicd-faulty-release 1.0.0 |
| 2026-12-19T21:46:00Z | analysis canary-error-ratio: Failed ([0.12798007168570738]) |
| 2026-12-19T21:46:00Z | analysis canary-p95: Successful ([0.004897244978247754]) |
| 2026-12-19T21:46:00Z | analysis canary-traffic: Successful ([245.86904]) |
| 2026-12-19T21:46:00Z | analysis error-ratio-delta: Failed ([0.12798008240484446]) |
| 2026-12-19T21:46:00Z | analysis latency-ratio: Successful ([0.09794489956495507]) |
| 2026-12-19T21:46:00Z | analysis service-error-ratio: Successful ([0.013049345300765066]) |
| 2026-12-19T21:46:30Z | analysis canary-error-ratio: Failed ([0.09860774582821034]) |
| 2026-12-19T21:46:30Z | analysis canary-p95: Successful ([0.004881249809291072]) |
| 2026-12-19T21:46:30Z | analysis canary-traffic: Successful ([346.8835]) |
| 2026-12-19T21:46:30Z | analysis error-ratio-delta: Failed ([0.09860774582821034]) |
| 2026-12-19T21:46:30Z | analysis latency-ratio: Successful ([0.09762499618582145]) |
| 2026-12-19T21:46:30Z | analysis service-error-ratio: Successful ([0.014213065994769864]) |
| 2026-12-19T21:46:30Z | GitHub: deploy/production failure on 4a35df0 |
| 2026-12-19T21:46:30Z | Rollout AnalysisRunFailed: Background Analysis Run 'ecom-669bcdd68f-30' Status New: 'Failed' Previous: 'Running' |
| 2026-12-19T21:46:30Z | Rollout RolloutAborted: Rollout aborted update to revision 30: Background analysis phase error/failed: Metric "canary-error-ratio" assessed Failed due to failed (2) > failureLimit (1) |
| 2026-12-19T21:46:30Z | the Rollout aborted |
| 2026-12-19T21:46:34Z | outcome seen: aborted |
| 2026-12-19T21:46:40Z | GitHub: revert PR #24 opened by github-actions[bot] |
| 2026-12-19T21:46:41Z | GitHub: Deployment of 4a35df0 failure |
| 2026-12-19T21:48:35Z | containment checked |
| 2026-12-19T21:58:27Z | GitHub: revert PR merged |
| 2026-12-19T21:59:50Z | Argo CD sync of 2daff9e started |
| 2026-12-19T21:59:50Z | GitHub: deploy/production pending on 2daff9e |
| 2026-12-19T21:59:50Z | Job/migrate: Created pod: migrate-w7hsn |
| 2026-12-19T21:59:58Z | Argo CD sync of 2daff9e finished |
| 2026-12-19T21:59:59Z | recovered: Healthy on the stable release |
| 2026-12-19T22:00:00Z | GitHub: Deployment of 2daff9e in_progress |
| 2026-12-19T22:00:27Z | GitHub: deploy/production success on 2daff9e |
| 2026-12-19T22:00:39Z | GitHub: Deployment of 2daff9e success |
