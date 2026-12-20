| Time (UTC) | Event |
|---|---|
| 2026-12-20T01:27:26Z | Job/db-bootstrap: Created pod: db-bootstrap-q85pk |
| 2026-12-20T01:28:13Z | scenario started (gitops mode) |
| 2026-12-20T01:32:49Z | Argo CD sync of 0bf52a5 started |
| 2026-12-20T01:32:50Z | GitHub: deploy/production pending on 0bf52a5 |
| 2026-12-20T01:32:50Z | Job/migrate: Created pod: migrate-gq7px |
| 2026-12-20T01:32:59Z | Argo CD sync of 0bf52a5 finished |
| 2026-12-20T01:32:59Z | first canary pod created |
| 2026-12-20T01:32:59Z | GitHub: Deployment of 0bf52a5 in_progress |
| 2026-12-20T01:33:02Z | first canary pod ready |
| 2026-12-20T01:33:04Z | change seen on the Rollout: ecom-cicd-unsafe-migration 1.0.0 |
| 2026-12-20T01:34:02Z | analysis canary-error-ratio: Successful ([0]) |
| 2026-12-20T01:34:02Z | analysis canary-p95: Successful ([0.0048545215555303965]) |
| 2026-12-20T01:34:02Z | analysis canary-traffic: Successful ([248.62286]) |
| 2026-12-20T01:34:02Z | analysis error-ratio-delta: Successful ([-0.5047708823418794]) |
| 2026-12-20T01:34:02Z | analysis latency-ratio: Successful ([0.09709043111060793]) |
| 2026-12-20T01:34:02Z | analysis service-error-ratio: Failed ([0.45223052896494986]) |
| 2026-12-20T01:34:32Z | analysis canary-error-ratio: Successful ([0]) |
| 2026-12-20T01:34:32Z | analysis canary-p95: Successful ([0.004832352241496994]) |
| 2026-12-20T01:34:32Z | analysis canary-traffic: Successful ([368.25878750000004]) |
| 2026-12-20T01:34:32Z | analysis error-ratio-delta: Successful ([-0.7823586724915663]) |
| 2026-12-20T01:34:32Z | analysis latency-ratio: Successful ([0.09664704482993988]) |
| 2026-12-20T01:34:32Z | analysis service-error-ratio: Failed ([0.6585785764008685]) |
| 2026-12-20T01:34:32Z | GitHub: deploy/production failure on 0bf52a5 |
| 2026-12-20T01:34:32Z | Rollout AnalysisRunFailed: Background Analysis Run 'ecom-5b658b48c4-2' Status New: 'Failed' Previous: 'Running' |
| 2026-12-20T01:34:32Z | Rollout RolloutAborted: Rollout aborted update to revision 2: Background analysis phase error/failed: Metric "service-error-ratio" assessed Failed due to failed (2) > failureLimit (1) |
| 2026-12-20T01:34:32Z | the Rollout aborted |
| 2026-12-20T01:34:36Z | outcome seen: aborted |
| 2026-12-20T01:34:43Z | GitHub: Deployment of 0bf52a5 failure |
| 2026-12-20T01:34:46Z | GitHub: revert PR #28 opened by github-actions[bot] |
| 2026-12-20T01:36:38Z | Job/compat-status-20261220t013637z: Created pod: compat-status-20261220t013637z-h8kr4 |
| 2026-12-20T01:36:50Z | compat-check of the stable release done |
| 2026-12-20T01:38:18Z | automatic revert PR closed unmerged |
| 2026-12-20T01:38:21Z | containment checked |
| 2026-12-20T01:38:21Z | roll forward: retry and promote --full |
| 2026-12-20T01:38:37Z | GitHub: deploy/production success on 0bf52a5 |
| 2026-12-20T01:38:37Z | recovered: Healthy on the new release |
| 2026-12-20T01:38:47Z | GitHub: Deployment of 0bf52a5 success |
