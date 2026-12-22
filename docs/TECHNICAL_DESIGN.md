# Technical design

**Status:** Design accepted (2026-12-11). This is how the repository, the lab and the chart are built. Exact tool and chart versions are chosen in the milestone that introduces them, following the pinning rule (NFR-002), and recorded in `versions.env`.

## Repository layout

```text
.github/workflows/      ci.yml, promote.yml, deployment-events.yml, scenarios.yml
deploy/
  charts/ecom/          the application chart (Argo CD manages it)
  charts/lab-data/      PostgreSQL, Mailpit, db-bootstrap, certificates (lab-up installs it)
  charts/lab-traffic/   the catalog seed and the k6 traffic (lab-up installs it)
  charts/git-mirror/    read-only copy of this repository in the cluster (local mode)
  envs/production/
    values.yaml         the desired state; promotions change only image.*
  argocd/
    application.yaml    the one Application and its project
    notifications.yaml  webhook service, templates, triggers (ADR-0010)
lab/
  kind.yaml             cluster definition
  platform/             Helm values for cert-manager, Argo CD, Argo Rollouts, kube-prometheus-stack
  dashboards/           Grafana dashboard JSON
scripts/                lab-up.sh, lab-down.sh, lab-reset-db.sh, scenario.sh, compat-check.sh,
                        evidence.sh, policy-check.sh, lib/
scenarios/              faulty-release/, failing-health/, unsafe-migration/, expand-contract/
                        each: run.sh (stage), check.sh (assert), README.md
evidence/               one folder per scenario run (raw/ is gitignored)
versions.env            every pinned version and digest in one place
Makefile
```

## Make targets

| Target | Does |
|---|---|
| `lab-limits` | Raise the file-watcher limits with `sudo sysctl`, until the next reboot |
| `lab-up` | Check prerequisites ([Docker and kind](#tools)), create the cluster, install the platform and data, deploy the app through Argo CD, seed the catalog, start traffic, wait for `Healthy`. Idempotent. Deployment statuses are paused for the run and turned on again once the app is healthy, in gitops mode with a stored token ([ADR-0010](adr/0010-deployment-events-via-commit-statuses.md#update-2026-12-21-statuses-pause-while-the-lab-changes)). `LAB_MODE=local` (the default) deploys the commit checked out here, so a rerun also undoes changes made only in the mirror; `LAB_MODE=gitops` deploys `main` from GitHub |
| `lab-down` | `kind delete cluster` and delete its kubeconfig, then confirm that no container, volume or network is left (NFR-007). The tool images and downloaded charts are kept; the cluster's own images are downloaded again by the next `lab-up` |
| `test` | The same checks as the `ci` workflow, run locally |
| `scenario-run SCENARIO=<name>` | Reseed the catalog, stage the scenario's change (an image, or one `config.*` value), follow the rollout by its pod-template hash to its outcome (saving the canary's logs), run `check.sh contained`, recover, run `check.sh recovered`, export the evidence. The lab's mode is read from the Application. A non-zero exit means the expected outcome didn't happen. A scenario's `run.sh` can set `RECOVERY=roll-forward`: `compat-check` must refuse the stable release, the automatic revert PR is closed unmerged (gitops mode), and the aborted Rollout is retried and promoted fully. `RESET_DB=true` restores the baseline after the evidence: Git back to it with automated sync off, then `lab-reset-db`. A `run.sh` with `STEPS` instead stages several releases in turn (`NAME promote|revert REPOSITORY VERSION DIGEST`), with `check.sh NAME` and evidence after each, and stops at the first step that isn't promoted (`expand-contract`) |
| `lab-reset-db` | Restore the baseline database ([ROLLBACK_PLAN.md](ROLLBACK_PLAN.md#lab-database-reset)) |
| `compat-check TARGET=<repo>@<digest>` | The rollback compatibility check |
| `evidence SCENARIO=<name>` | Export evidence for the current state without running anything |
| `rollout CMD="<command>"` | Run one Argo Rollouts plugin command by hand, such as `make rollout CMD="get rollout ecom"` |
| `ui` | Port-forward Argo CD (8444), Grafana (8445), Prometheus (8446) and Mailpit to `127.0.0.1` until Ctrl+C, and print the commands that show the passwords |

### Tools

The workstation needs Linux with Docker, kind, and the usual shell tools (`make`, `git`, `jq`, `openssl`). The scripts run every other tool from an image pinned by digest in `versions.env`, or, for `gh`, from a release checked against its checksum there. So they behave the same on any machine and in Actions, whose preinstalled tools are never used.

| Tool | Runs as |
|---|---|
| kind | **Local program**, the version in `versions.env` (0.33.0). It creates the cluster by controlling Docker. In a container it would need the Docker socket, which is effectively root on the workstation |
| `kubectl` | In the scripts: image `registry.k8s.io/kubectl`, in the cluster's minor version. By hand: your own copy, within one minor version of the cluster (1.34 to 1.36 for Kubernetes 1.35) |
| Argo Rollouts plugin | Image `quay.io/argoproj/kubectl-argo-rollouts`, in the controller's version. By hand: `make rollout` |
| Helm | Image `alpine/helm`, a community image, because Helm publishes none of its own |
| k6 | Image, inside the cluster |
| actionlint, shellcheck, kubeconform, yq | Images, through `make test` |
| regctl, Trivy | Images, in the promotion checks. regctl reads a tag's digest and labels from GHCR without pulling the image; Trivy is the version Ecom-Base's release workflow uses |
| Python | Image `python` (Alpine), for `make charts`: `scripts/charts.py` draws the charts in `docs/images/` from the committed evidence, with the standard library only |
| `gh` | The exact release in `versions.env`, downloaded to `.cache/tools/` and checked against its checksum, for `gh attestation verify`. GitHub publishes no image for it |
| Argo CD | Runs in the cluster. Its CLI isn't needed: `kubectl` reads the Application |

- **In the scripts,** helper functions in `scripts/lib/common.sh` wrap the `docker run` commands.
- **By hand,** run `export KUBECONFIG="$PWD/.cache/kubeconfig"` once per terminal, then plain `kubectl`. Where these docs say `kubectl argo rollouts <command>`, use `make rollout CMD="<command>"`.
- **Cluster access:** kind writes the lab's kubeconfig to `.cache/kubeconfig` (gitignored), never to `~/.kube/config`. The containers get it read-only, run as the current user, and use the host's network, because the API server and port-forwards listen on `127.0.0.1`.
- **No Docker socket** is mounted into any container.

### Scenario staging without GitHub

A reviewer without push rights to this repository can't merge PRs, but Argo CD tracks `main` on GitHub. So `lab-up` and `scenario.sh` have two modes:

| Mode | How the change reaches Argo CD | Used by |
|---|---|---|
| `gitops` | Run `promote`, approve it, merge the PR | The real pipeline evidence |
| `local` (the default, and in CI) | Argo CD tracks a copy of this repository inside the cluster, served read-only by Git's own server from the Argo CD image. `lab-up` and `scenario.sh` add commits to it through `kubectl exec`; it accepts no pushes over the network | Reproducing scenarios on any machine (NFR-009) |

Everything downstream of Git (sync, migration, canary, analysis, abort) is identical in both modes. The difference is recorded in each evidence bundle.

## kind cluster

`lab/kind.yaml`: one control-plane node and two workers. `lab-up` passes the node image, which `versions.env` pins by digest.
- **Host port:** `127.0.0.1:8443` maps to NodePort 30443 on the control-plane node.
- **Networking:** the default CNI, kindnet, which enforces NetworkPolicy (confirmed on 2026-12-13 for ingress and egress, on the same node and across nodes). Traffic through the host port reaches a pod on a worker node from the control-plane node's address, so the `ecom` ingress rule allows every caller on 8443 except pods; the `lab` namespace has its own rule. A new pod's first connection to an allowed service takes about a second, until kindnet knows the pod ([SECURITY.md](SECURITY.md#residual-risks)).
- **Storage:** the bundled local-path provisioner.
- **File watchers:** three nodes on one kernel can exhaust the default inotify limits. `make lab-limits` raises them until the next reboot, and `lab-up` stops when they are too low. Docker starts the nodes again after a reboot, but with the default limits `kube-proxy` fails and the cluster has no working network (seen on 2026-12-14).

## Platform (installed by `lab-up`)

Helm itself runs [from its image](#tools). The chart settings are in `lab/platform/`. `scripts/lib/platform.sh` adds each image from `versions.env`, so a digest is written in one place only.

Measured on 2026-12-13, with an empty cluster plus this platform: about 3 GiB of memory for the three nodes, and 2.5 to 3.5 minutes from nothing, including every image download. Adding the data services changed neither noticeably (2.7 GiB and 3 min 14 s).

| Component | Install | Notes |
|---|---|---|
| cert-manager | Helm | `selfsigned` ClusterIssuer, which signs the `lab-ca` Certificate (a CA), which backs the `lab-ca` ClusterIssuer. The CA bundle is copied into the `lab-ca-bundle` ConfigMap in `ecom` and `lab`. A second root, `lab-untrusted-ca`, issues nothing; its certificate goes into the `lab-untrusted-ca` ConfigMap in `ecom` for the failing-health scenario |
| Argo CD | Helm | No Dex and no ApplicationSet controller. The chart can't leave out the ApplicationSet controller, so it has zero replicas. The admin password is generated by Argo CD. Notifications controller on. `lab-up` owns its ConfigMap and Secret: in gitops mode with a status token it applies `deploy/argocd/notifications.yaml`, otherwise the ConfigMap is empty |
| Argo Rollouts | Helm | One controller plus CRDs, with no access to traffic routers. Prometheus scrapes it. The plugin runs [from its image](#tools) |
| kube-prometheus-stack | Helm | Prometheus and Grafana; Alertmanager, node-exporter and the bundled alerts and dashboards are off. Retention is 24 h, which is enough for a scenario and its export. Grafana loads `lab/dashboards/` through a ConfigMap that `lab-up` writes. kube-state-metrics publishes the Rollout's stable and canary hashes (`kube_rollout_hashes`) and current step (`kube_rollout_step`), so the dashboard can split the app's metrics into the two sides |
| lab-data chart | Helm | PostgreSQL 16 StatefulSet with TLS and a persistent volume, `db-bootstrap` Job, Mailpit, Secrets |
| Traffic | Helm, the `lab-traffic` chart | `seed` Job, then a `traffic` Deployment running k6 (FR-028) |

The `ecom` and `lab` namespaces enforce the Kubernetes `restricted` pod security standard, so the API server refuses a pod that breaks SEC-006's non-root, capability or seccomp rules. The standard doesn't cover a read-only root filesystem, which the chart sets.

### Data services (`deploy/charts/lab-data`)

| Part | How it's set up |
|---|---|
| PostgreSQL | Network logins need TLS and a password, only to the `ecom` database, and only as `ecom_app`, `ecom_migrator` or `postgres` (for `db-bootstrap`). Inside the pod, `psql -U postgres` needs no password, so scripts never handle the admin password |
| `db-bootstrap` | A Helm hook that runs on every `lab-up`. It is idempotent: roles are created once and their passwords set again |
| Mailpit | Refuses mail without STARTTLS. Captured mail is lost when its pod restarts |
| Certificates | `ecom-tls`, `postgres-tls` and `mailpit-tls`, valid for 8000 hours, because nothing reloads a renewed one |
| Network rules | The default deny, DNS, and the rules for these pods. The `ecom` chart adds the API's rules |

The network rules select pods by label, so the other charts must use these:

| Pods | Namespace | Labels |
|---|---|---|
| API | `ecom` | `app.kubernetes.io/name: ecom`, `app.kubernetes.io/component: api` |
| migrate Job | `ecom` | `app.kubernetes.io/name: ecom`, `app.kubernetes.io/component: migrate` |
| seed Job | `lab` | `app.kubernetes.io/name: seed` |

## `ecom` chart

### Templates

| Template | Contents |
|---|---|
| `rollout.yaml` | `Rollout`, using the strategy in [RELEASE_STRATEGY.md](RELEASE_STRATEGY.md#rollout): the steps from `canarySteps` and a background analysis referencing `ecom-canary` |
| `analysis-template.yaml` | `AnalysisTemplate ecom-canary`, with the metrics from RELEASE_STRATEGY.md. The thresholds and the Prometheus address are values under `analysis` |
| `service.yaml` | `Service ecom`: NodePort 30443 to 8443. The metrics port is **not** exposed. Also a `PodDisruptionBudget` with `maxUnavailable: 1` |
| `migrate-job.yaml` | PreSync hook, `hook-delete-policy: BeforeHookCreation,HookSucceeded`, `backoffLimit: 0`, runs `migrate up` |
| `podmonitor.yaml` | Scrapes port 9464 every 10 s and copies the pod's hash, version and variant onto every series (`rollouts_pod_template_hash`, `app_kubernetes_io_version`, `ecom_lab_variant`) |
| `networkpolicy.yaml` | The API rules listed under SECURITY.md. The default deny is in the lab-data chart, so an app sync can't remove it. The migrate Job's rule is there too, because the Job runs before a sync applies this chart's rules |
| `values.schema.json` | Refuses to render an image outside `ghcr.io/mleager/ecom-*` or without a digest |

### Values (`deploy/envs/production/values.yaml`)

```yaml
image:
  repository: ghcr.io/mleager/ecom-base   # changed only by promote
  version: 1.0.1
  digest: sha256:85aef8f79e4e00f29e1ef16f3659acd07816c07f15cd940c3e7b7e17f34cf889
  variant: base
config:
  frontendOrigin: https://localhost:8443
  databaseCAConfigMap: lab-ca-bundle      # the failing-health scenario points this at lab-untrusted-ca
  poolMaxConns: 10
replicas: 5
```

The migrate Job has its own CA setting (`migration.caConfigMap`, in the chart's defaults). Otherwise the failing-health scenario would fail the migration first, and no canary would start.

The chart renders `image: <repository>@<digest>`. The version and variant become pod labels and annotations, never part of the image reference. `values.schema.json` rejects a values file without a digest.

### Pod

| Setting | Value |
|---|---|
| Environment | `APP_ENV=production`, `HTTP_ADDR=0.0.0.0:8443`, `FRONTEND_ORIGIN`, `STATIC_DIR=/app/dist`, `TLS_CERT_FILE`/`TLS_KEY_FILE` (from the cert-manager Secret), `SSL_CERT_FILE` (the CA bundle), `MAIL_MODE=smtp`, `SMTP_HOST=mailpit.ecom.svc`, `SMTP_PORT=1025`, `SMTP_TLS_MODE=starttls`, `MAIL_FROM`, `METRICS_ADDR=0.0.0.0:9464`, `RATE_LIMIT_STORE=postgres`, `OTEL_SERVICE_NAME=ecom-api` |
| From Secrets | `DATABASE_URL` (the `ecom_app` role, `sslmode=verify-full`, `sslrootcert=/etc/ecom/ca/ca.crt`; the chart appends `pool_max_conns`), `JWT_SECRET_BASE64`, `SMTP_USERNAME`, `SMTP_PASSWORD` |
| Probes | Readiness: `GET /health/ready`, HTTPS, every 5 s, timeout 3 s, failure threshold 3. Liveness: `GET /health/live`, HTTPS, every 10 s, failure threshold 3. Startup: `/health/live`, up to 30 s. The kubelet doesn't verify the certificate, which is fine for probes |
| Security context | `runAsNonRoot`, UID/GID 65532, `readOnlyRootFilesystem`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault`, `automountServiceAccountToken: false` |
| Resources | Requests 100m CPU and 128 Mi; limit 256 Mi of memory and no CPU limit. Calibrated in Milestone 3 |
| Graceful stop | A 5 s `preStop` sleep, so nodes stop sending new connections before the API stops listening. Then the API drains on SIGTERM, within `terminationGracePeriodSeconds: 30` |

The migrate Job uses the same image and security context, with `DATABASE_URL` for `ecom_migrator`.

## Argo CD Application

[`deploy/argocd/application.yaml`](../deploy/argocd/application.yaml) holds the Application and its project. `lab-up` applies it, and in local mode points it at the in-cluster mirror.

| Setting | Value | Why |
|---|---|---|
| Project `ecom` | One source repository, only the `ecom` namespace, no cluster-wide objects | A commit can't change the platform |
| Sync | Automatic, with prune and self-heal | Git is the only way to change the app (FR-020) |
| Polling | Every 60 s | A merge reaches the cluster within about a minute without an inbound webhook |
| `retry.limit` | 0 | By default Argo CD retries a failed commit 5 times and ignores newer ones meanwhile. In a test, the revert of a bad migration was still waiting after 5 minutes. Without retries it took effect at once |
| `ServerSideApply` | On | |

A failed sync is not retried for the same commit: fix it with a new commit or a revert. The Application tracks only the `ecom` chart. The lab-data release is never part of a sync ([ADR-0007](adr/0007-platform-by-script-app-by-argocd.md)).

## Secrets

| Secret | Keys | Created by | Read by |
|---|---|---|---|
| `postgres-admin` | password | `lab-up` (`openssl rand`) | PostgreSQL, `db-bootstrap` |
| `ecom-db` | `app-url`, `migrator-url`, the role passwords | `lab-up` | API (`app-url`), migrate Job (`migrator-url`), `db-bootstrap` |
| `ecom-app` | `jwt-secret-base64`, `smtp-username`, `smtp-password` | `lab-up` | API |
| `ecom-tls`, `postgres-tls`, `mailpit-tls` | cert, key | cert-manager | Each component |
| `argocd-notifications-secret` | `github-token` | `lab-up`, from `GITHUB_STATUS_TOKEN` (gitops mode, checked with GitHub first); kept by later runs without it | Argo CD notifications |
| `grafana-admin` (`monitoring`) | username, password | `lab-up` | Grafana |
| `seed-admin` (`lab`) | email, password | `lab-up` | The seed Job |
| `seed-db` (`lab`) | `migrator-password`, a copy from `ecom-db` | `lab-up` | The seed Job's `psql` step |

Values are generated once per cluster and never written to disk outside it. `lab-up` never prints them. The evidence exporter excludes `Secret` objects and redacts environment values from pod specs (SEC-005).

## Seed and traffic

The [`lab-traffic` chart](../deploy/charts/lab-traffic/) holds both. `lab-up` installs it once the app is healthy.

- **`seed` Job** ([`seed.js`](../deploy/charts/lab-traffic/files/seed.js)), a Helm hook that finishes before the traffic starts:
  1. Register an operator user through the API.
  2. Promote it with the documented operator SQL, run as `ecom_migrator` by a `psql` step.
  3. Create the 44 products and their stock, and retire the 2 that Ecom-Base marks inactive.

  It is idempotent: products are found by SKU, and it repairs missing products, stock or retirements. `catalog.v1.json` is an unchanged copy of Ecom-Base's fixture catalog; `catalog.long.json` has the 8 products with long descriptions.
- **`traffic` Deployment** ([`traffic.js`](../deploy/charts/lab-traffic/files/traffic.js)): 4 pods at 5 requests per second each, with the mix from [RELEASE_STRATEGY.md](RELEASE_STRATEGY.md#lab-traffic). A pod reads the product IDs from the API when it starts. If a product or its guest session disappears, because the database was replaced, it restarts and reads them again. Every `lab-up` replaces the pods.
- **Client-side metrics** go to Prometheus as `k6_*` through k6's remote-write output, so the dashboard shows the client's view next to the server's. k6 plans to remove that output in version 3, so an upgrade to it means moving to its OpenTelemetry output.

## Evidence export

`scripts/evidence.sh <scenario>` writes to `evidence/<UTC timestamp>-<scenario>/`:

| File | Source |
|---|---|
| `summary.md` | Generated: image digests, versions, Git commits, mode, outcome, and the targets measured (NFR-004/005/006) |
| `timeline.md` | Merged and sorted: PR merge, sync start and end, migration Job, every AnalysisRun measurement, abort or promote, revert merge |
| `rollout.yaml`, `analysisruns.yaml`, `replicasets.yaml` | `kubectl get -o yaml`, with secrets and environment values redacted |
| `argocd-history.json` | The Application's `status.history` and `operationState` |
| `events.json` | Kubernetes events from `ecom`, sorted |
| `metrics/*.json` | Prometheus range queries over the scenario window: error ratio and p95 by pod-template hash, requests by hash, service-wide error ratio |
| `github.json` | Gitops mode with statuses on: each synced commit's `deploy/production` statuses, its Deployment's statuses and any automatic revert PR, from the public GitHub API without a token. The export waits for the last Deployment's final status |
| `raw/` (gitignored) | Pod logs (JSON lines) |

Graphs come from the Grafana dashboard: screenshots taken by hand or a rendering of the metric JSON. They are referenced from RESULTS.md, never invented.
