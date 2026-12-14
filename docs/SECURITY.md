# Security

**Status:** Design accepted (2026-12-11). This covers the threat model and controls behind SEC-001 to SEC-009 in [PRD.md](PRD.md). The application's own security (authentication, roles, rate limits) is Ecom-Base's and is documented there. This project must not weaken it.

## Assets

| Asset | Why it matters |
|---|---|
| The deployed digest (`main`) | Whoever controls it controls what runs |
| Release images in GHCR | A swapped image runs with the app's database credentials |
| Cluster Secrets | Database roles, the JWT signing key, the SMTP password |
| The GitHub status token | It can write deployment records (only that) |
| Evidence bundles | Public; they must contain no secret or personal data |

## Threats and controls

| Threat | Control | Requirement |
|---|---|---|
| A compromised CI run changes what's deployed by pushing to the cluster | The cluster pulls. No kubeconfig or cluster credential exists in GitHub | SEC-001 |
| A malicious or vulnerable action steals the workflow token | Actions are pinned to SHAs, top-level `permissions: {}`, and job-level grants are minimal | SEC-002 |
| A tag is moved to a different image after approval | Only digests are deployed. The `policy` check rejects tags, and `verify` confirms the tag resolves to the given digest | SEC-003 |
| An image is built outside the release workflow, or by a fork | `gh attestation verify` with the signer workflow pinned to Ecom-Base's `release.yml` | SEC-004 |
| An image with a known critical vulnerability is promoted | Trivy at build time and again at promotion | FR-002, FR-010 |
| A secret leaks through Git, logs or evidence | Generated in-cluster by `lab-up`, never printed. The exporter drops Secrets and redacts env values. `.gitignore` covers lab state | SEC-005 |
| A compromised app pod moves laterally | Non-root, read-only root filesystem, no capabilities, no service-account token; default-deny NetworkPolicies | SEC-006 |
| Credentials or data are read on the wire | TLS to the API, `verify-full` to PostgreSQL, STARTTLS to Mailpit | SEC-007 |
| The app changes the schema | The API uses `ecom_app`, which can't run DDL; only the migrate Job uses `ecom_migrator` | SEC-008 |
| The cluster's GitHub token leaks | It can only write commit statuses on one repository, expires within 90 days, and is optional | SEC-009 |
| A self-approved promotion slips a bad change through | Recorded and accepted for a single-maintainer lab; a team setup would turn on "prevent self-review" and require PR approvals ([ADR-0005](adr/0005-promotion-approval-and-gitops.md)) | — |
| Fault-variant images run where they shouldn't | Variants are separate image repositories with a `variant` label and a description; they exist only for this lab | — |

## Network policy (`ecom` namespace)

The default is to deny all ingress and egress. Then:

| From | To | Port |
|---|---|---|
| API pods | PostgreSQL | 5432 |
| API pods | Mailpit | 1025 |
| migrate Job, `db-bootstrap`, seed `psql` step | PostgreSQL | 5432 |
| `lab` namespace (traffic, seed), NodePort traffic from the host | API pods | 8443 |
| `monitoring` namespace (Prometheus) | API pods | 9464 |
| All pods in `ecom` | kube-dns | 53 |

No rule lets a pod in `ecom` reach the internet, apart from the start-up gap below. Image pulls are done by the node, not by pods.

## Residual risks

- **Network rules start late for a new pod.** kindnet begins filtering a pod's outgoing traffic up to about 0.8 s after it starts (measured on 2026-12-13), and lets it through until then. Once, a pod that had been running for a few seconds also reached an internet address; that could not be reproduced in 400 rapid attempts. PostgreSQL wasn't exposed: pods without permission never reached it, even in that gap. Acceptable here, because only pinned images run. A production cluster would use a network plugin that blocks a pod until its rules are in place.

- **Self-approval.** One person can promote anything that passes verification.
- **`breaks-below` is a declaration.** A wrong or missing one defeats the compatibility check. That gap is the subject of the unsafe-migration scenario.
- **The schema owner's database password is also in the `lab` namespace,** so that the seed Job can make its user an administrator. Only pods labelled as the seed Job can reach PostgreSQL from there. Pods in `lab` can reach the internet, unlike those in `ecom`.
- **The lab CA's key lives in a cluster Secret.** Acceptable for a disposable cluster, not for production.
- **The local Git mirror in `local` mode** has no authentication. It is read-only over the network, and only Argo CD's repo server can reach it. Adding a commit needs `kubectl exec`, so cluster administrator access.
