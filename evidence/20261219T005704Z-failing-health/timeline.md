| Time (UTC) | Event |
|---|---|
| 2026-12-19T00:57:04Z | scenario started (gitops mode) |
| 2026-12-19T00:59:25Z | Argo CD sync of 3ad9bc2 started |
| 2026-12-19T00:59:25Z | Job/migrate: Created pod: migrate-5894b |
| 2026-12-19T00:59:26Z | GitHub: deploy/production pending on 3ad9bc2 |
| 2026-12-19T00:59:35Z | Argo CD sync of 3ad9bc2 finished |
| 2026-12-19T00:59:35Z | change seen on the Rollout: config.databaseCAConfigMap: lab-untrusted-ca |
| 2026-12-19T00:59:35Z | first canary pod created |
| 2026-12-19T00:59:35Z | GitHub: Deployment of 3ad9bc2 in_progress |
| 2026-12-19T01:04:36Z | GitHub: deploy/production failure on 3ad9bc2 |
| 2026-12-19T01:04:36Z | Rollout RolloutAborted: ReplicaSet "ecom-bcb99b8b4" has timed out progressing. |
| 2026-12-19T01:04:36Z | Rollout RolloutAborted: Rollout aborted update to revision 24: ReplicaSet "ecom-bcb99b8b4" has timed out progressing. |
| 2026-12-19T01:04:36Z | the Rollout aborted |
| 2026-12-19T01:04:38Z | outcome seen: aborted |
| 2026-12-19T01:04:44Z | GitHub: Deployment of 3ad9bc2 failure |
| 2026-12-19T01:04:48Z | GitHub: revert PR #21 opened by github-actions[bot] |
| 2026-12-19T01:06:39Z | containment checked |
| 2026-12-19T01:09:07Z | GitHub: revert PR merged |
| 2026-12-19T01:09:25Z | Argo CD sync of db90f1c started |
| 2026-12-19T01:09:26Z | GitHub: deploy/production pending on db90f1c |
| 2026-12-19T01:09:26Z | Job/migrate: Created pod: migrate-68pk9 |
| 2026-12-19T01:09:34Z | GitHub: Deployment of db90f1c in_progress |
| 2026-12-19T01:09:35Z | Argo CD sync of db90f1c finished |
| 2026-12-19T01:09:36Z | recovered: Healthy on the stable release |
| 2026-12-19T01:10:41Z | GitHub: deploy/production success on db90f1c |
| 2026-12-19T01:10:51Z | GitHub: Deployment of db90f1c success |
