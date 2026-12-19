| Time (UTC) | Event |
|---|---|
| 2026-12-19T00:38:35Z | scenario started (gitops mode) |
| 2026-12-19T00:43:25Z | Argo CD sync of c8c9526 started |
| 2026-12-19T00:43:25Z | Job/migrate: Created pod: migrate-55s8z |
| 2026-12-19T00:43:26Z | GitHub: deploy/production pending on c8c9526 |
| 2026-12-19T00:43:35Z | Argo CD sync of c8c9526 finished |
| 2026-12-19T00:43:35Z | first canary pod created |
| 2026-12-19T00:43:36Z | change seen on the Rollout: ecom-cicd-errors 1.0.0 |
| 2026-12-19T00:43:38Z | first canary pod ready |
| 2026-12-19T00:43:39Z | GitHub: Deployment of c8c9526 in_progress |
| 2026-12-19T00:44:38Z | analysis canary-error-ratio: Failed ([0.10290153202515645]) |
| 2026-12-19T00:44:38Z | analysis canary-p95: Successful ([0.0048753559651577615]) |
| 2026-12-19T00:44:38Z | analysis canary-traffic: Successful ([258.01404]) |
| 2026-12-19T00:44:38Z | analysis error-ratio-delta: Failed ([0.10290153202515645]) |
| 2026-12-19T00:44:38Z | analysis latency-ratio: Successful ([0.09750711930315523]) |
| 2026-12-19T00:44:38Z | analysis service-error-ratio: Successful ([0.010994744434494602]) |
| 2026-12-19T00:45:08Z | analysis canary-error-ratio: Failed ([0.09426384462804119]) |
| 2026-12-19T00:45:08Z | analysis canary-p95: Successful ([0.0048599900112027425]) |
| 2026-12-19T00:45:08Z | analysis canary-traffic: Successful ([371.37396249999995]) |
| 2026-12-19T00:45:08Z | analysis error-ratio-delta: Failed ([0.09426384462804119]) |
| 2026-12-19T00:45:08Z | analysis latency-ratio: Successful ([0.09719980022405485]) |
| 2026-12-19T00:45:08Z | analysis service-error-ratio: Successful ([0.014481210498430352]) |
| 2026-12-19T00:45:08Z | GitHub: deploy/production failure on c8c9526 |
| 2026-12-19T00:45:08Z | Rollout AnalysisRunFailed: Background Analysis Run 'ecom-6f744bbf9-22' Status New: 'Failed' Previous: 'Running' |
| 2026-12-19T00:45:08Z | Rollout RolloutAborted: Rollout aborted update to revision 22: Background analysis phase error/failed: Metric "canary-error-ratio" assessed Failed due to failed (2) > failureLimit (1) |
| 2026-12-19T00:45:08Z | the Rollout aborted |
| 2026-12-19T00:45:13Z | outcome seen: aborted |
| 2026-12-19T00:45:17Z | GitHub: Deployment of c8c9526 failure |
| 2026-12-19T00:45:23Z | GitHub: revert PR #19 opened by github-actions[bot] |
| 2026-12-19T00:47:14Z | containment checked |
| 2026-12-19T00:50:09Z | GitHub: revert PR merged |
| 2026-12-19T00:50:25Z | Argo CD sync of 744ee7d started |
| 2026-12-19T00:50:25Z | GitHub: deploy/production pending on 744ee7d |
| 2026-12-19T00:50:25Z | Job/migrate: Created pod: migrate-kjgxp |
| 2026-12-19T00:50:35Z | Argo CD sync of 744ee7d finished |
| 2026-12-19T00:50:35Z | GitHub: Deployment of 744ee7d in_progress |
| 2026-12-19T00:50:37Z | recovered: Healthy on the stable release |
| 2026-12-19T00:51:41Z | GitHub: deploy/production success on 744ee7d |
| 2026-12-19T00:51:53Z | GitHub: Deployment of 744ee7d success |
