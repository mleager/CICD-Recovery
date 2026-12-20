| Time (UTC) | Event |
|---|---|
| 2026-12-20T01:10:20Z | Job/db-bootstrap: Created pod: db-bootstrap-lh4cs |
| 2026-12-20T01:11:02Z | scenario started (local mode) |
| 2026-12-20T01:11:49Z | Argo CD sync of e05e40d started |
| 2026-12-20T01:11:49Z | Job/migrate: Created pod: migrate-md2tw |
| 2026-12-20T01:12:00Z | Argo CD sync of e05e40d finished |
| 2026-12-20T01:12:00Z | first canary pod created |
| 2026-12-20T01:12:01Z | change seen on the Rollout: ecom-cicd-unsafe-migration 1.0.0 |
| 2026-12-20T01:12:03Z | first canary pod ready |
| 2026-12-20T01:13:03Z | analysis canary-error-ratio: Successful ([0]) |
| 2026-12-20T01:13:03Z | analysis canary-p95: Successful ([0.004851063829787234]) |
| 2026-12-20T01:13:03Z | analysis canary-traffic: Successful ([191.9124]) |
| 2026-12-20T01:13:03Z | analysis error-ratio-delta: Successful ([-0.500673444605852]) |
| 2026-12-20T01:13:03Z | analysis latency-ratio: Successful ([0.09702127659574467]) |
| 2026-12-20T01:13:03Z | analysis service-error-ratio: Failed ([0.45853916857912264]) |
| 2026-12-20T01:13:33Z | analysis canary-error-ratio: Successful ([0]) |
| 2026-12-20T01:13:33Z | analysis canary-p95: Successful ([0.004861764705882353]) |
| 2026-12-20T01:13:33Z | analysis canary-traffic: Successful ([310.6235571428572]) |
| 2026-12-20T01:13:33Z | analysis error-ratio-delta: Successful ([-0.7794299344017189]) |
| 2026-12-20T01:13:33Z | analysis latency-ratio: Successful ([0.09723529411764704]) |
| 2026-12-20T01:13:33Z | analysis service-error-ratio: Failed ([0.67111704429789]) |
| 2026-12-20T01:13:33Z | Rollout AnalysisRunFailed: Background Analysis Run 'ecom-5b658b48c4-2' Status New: 'Failed' Previous: 'Running' |
| 2026-12-20T01:13:33Z | Rollout RolloutAborted: Rollout aborted update to revision 2: Background analysis phase error/failed: Metric "service-error-ratio" assessed Failed due to failed (2) > failureLimit (1) |
| 2026-12-20T01:13:33Z | the Rollout aborted |
| 2026-12-20T01:13:38Z | outcome seen: aborted |
| 2026-12-20T01:15:40Z | Job/compat-status-20261220t011539z: Created pod: compat-status-20261220t011539z-wgs98 |
| 2026-12-20T01:15:52Z | compat-check of the stable release done |
| 2026-12-20T01:15:52Z | containment checked |
| 2026-12-20T01:15:53Z | roll forward: retry and promote --full |
| 2026-12-20T01:16:09Z | recovered: Healthy on the new release |
