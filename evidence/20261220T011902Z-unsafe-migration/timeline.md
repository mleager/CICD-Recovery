| Time (UTC) | Event |
|---|---|
| 2026-12-20T01:18:21Z | Job/db-bootstrap: Created pod: db-bootstrap-p2db4 |
| 2026-12-20T01:18:25Z | Argo CD sync of d021507 started |
| 2026-12-20T01:18:26Z | Job/migrate: Created pod: migrate-9x8j2 |
| 2026-12-20T01:18:35Z | Argo CD sync of d021507 finished |
| 2026-12-20T01:19:02Z | scenario started (local mode) |
| 2026-12-20T01:19:49Z | Argo CD sync of bb8d21d started |
| 2026-12-20T01:19:49Z | Job/migrate: Created pod: migrate-rxnh9 |
| 2026-12-20T01:19:59Z | Argo CD sync of bb8d21d finished |
| 2026-12-20T01:19:59Z | first canary pod created |
| 2026-12-20T01:20:01Z | change seen on the Rollout: ecom-cicd-unsafe-migration 1.0.0 |
| 2026-12-20T01:20:01Z | first canary pod ready |
| 2026-12-20T01:21:01Z | analysis canary-error-ratio: Successful ([0]) |
| 2026-12-20T01:21:01Z | analysis canary-p95: Successful ([0.004898115414320636]) |
| 2026-12-20T01:21:01Z | analysis canary-traffic: Successful ([239.07128000000003]) |
| 2026-12-20T01:21:01Z | analysis error-ratio-delta: Successful ([-0.5126806425957379]) |
| 2026-12-20T01:21:01Z | analysis latency-ratio: Successful ([0.09796230828641271]) |
| 2026-12-20T01:21:01Z | analysis service-error-ratio: Failed ([0.4594799458903298]) |
| 2026-12-20T01:21:31Z | analysis canary-error-ratio: Successful ([0]) |
| 2026-12-20T01:21:31Z | analysis canary-p95: Successful ([0.004858904311145458]) |
| 2026-12-20T01:21:31Z | analysis canary-traffic: Successful ([363.62739285714287]) |
| 2026-12-20T01:21:31Z | analysis error-ratio-delta: Successful ([-0.7957499516822147]) |
| 2026-12-20T01:21:31Z | analysis latency-ratio: Successful ([0.09717808622290916]) |
| 2026-12-20T01:21:31Z | analysis service-error-ratio: Failed ([0.6678896891744978]) |
| 2026-12-20T01:21:31Z | Rollout AnalysisRunFailed: Background Analysis Run 'ecom-5b658b48c4-2' Status New: 'Failed' Previous: 'Running' |
| 2026-12-20T01:21:31Z | Rollout RolloutAborted: Rollout aborted update to revision 2: Background analysis phase error/failed: Metric "service-error-ratio" assessed Failed due to failed (2) > failureLimit (1) |
| 2026-12-20T01:21:31Z | the Rollout aborted |
| 2026-12-20T01:21:32Z | outcome seen: aborted |
| 2026-12-20T01:23:34Z | Job/compat-status-20261220t012333z: Created pod: compat-status-20261220t012333z-g95qd |
| 2026-12-20T01:23:44Z | compat-check of the stable release done |
| 2026-12-20T01:23:44Z | containment checked |
| 2026-12-20T01:23:45Z | roll forward: retry and promote --full |
| 2026-12-20T01:24:01Z | recovered: Healthy on the new release |
