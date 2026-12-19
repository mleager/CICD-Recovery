| Time (UTC) | Event |
|---|---|
| 2026-12-19T21:33:39Z | Argo CD sync of 0a03495 started |
| 2026-12-19T21:33:39Z | Job/migrate: Created pod: migrate-gtf5p |
| 2026-12-19T21:33:47Z | Argo CD sync of 0a03495 finished |
| 2026-12-19T21:33:56Z | scenario started (local mode) |
| 2026-12-19T21:34:49Z | Argo CD sync of 05b8923 started |
| 2026-12-19T21:34:49Z | Job/migrate: Created pod: migrate-j2l77 |
| 2026-12-19T21:34:58Z | Argo CD sync of 05b8923 finished |
| 2026-12-19T21:34:58Z | first canary pod created |
| 2026-12-19T21:35:00Z | change seen on the Rollout: ecom-cicd-faulty-release 1.0.0 |
| 2026-12-19T21:35:01Z | first canary pod ready |
| 2026-12-19T21:36:01Z | analysis canary-error-ratio: Failed ([0.11042944785276074]) |
| 2026-12-19T21:36:01Z | analysis canary-p95: Successful ([0.004900316455696203]) |
| 2026-12-19T21:36:01Z | analysis canary-traffic: Successful ([222.54389999999998]) |
| 2026-12-19T21:36:01Z | analysis error-ratio-delta: Failed ([0.11042944785276074]) |
| 2026-12-19T21:36:01Z | analysis latency-ratio: Successful ([0.09800632911392405]) |
| 2026-12-19T21:36:01Z | analysis service-error-ratio: Successful ([0.010214797892729839]) |
| 2026-12-19T21:36:31Z | analysis canary-error-ratio: Failed ([0.10283687943262412]) |
| 2026-12-19T21:36:31Z | analysis canary-p95: Successful ([0.0048709090909090915]) |
| 2026-12-19T21:36:31Z | analysis canary-traffic: Successful ([340.8654857142857]) |
| 2026-12-19T21:36:31Z | analysis error-ratio-delta: Failed ([0.10283687943262412]) |
| 2026-12-19T21:36:31Z | analysis latency-ratio: Successful ([0.09741818181818182]) |
| 2026-12-19T21:36:31Z | analysis service-error-ratio: Successful ([0.014539618161381536]) |
| 2026-12-19T21:36:31Z | Rollout AnalysisRunFailed: Background Analysis Run 'ecom-669bcdd68f-28' Status New: 'Failed' Previous: 'Running' |
| 2026-12-19T21:36:31Z | Rollout RolloutAborted: Rollout aborted update to revision 28: Background analysis phase error/failed: Metric "canary-error-ratio" assessed Failed due to failed (2) > failureLimit (1) |
| 2026-12-19T21:36:31Z | the Rollout aborted |
| 2026-12-19T21:36:32Z | outcome seen: aborted |
| 2026-12-19T21:38:33Z | Argo CD sync of 0a03495 started |
| 2026-12-19T21:38:33Z | containment checked |
| 2026-12-19T21:38:34Z | Job/migrate: Created pod: migrate-n4w7l |
| 2026-12-19T21:38:43Z | Argo CD sync of 0a03495 finished |
| 2026-12-19T21:38:48Z | recovered: Healthy on the stable release |
