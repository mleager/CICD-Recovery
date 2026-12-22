# Documentation

**Status:** design accepted (2026-12-11); milestones 1–10 done, milestone 11 in progress ([PROJECT_STATUS.md](PROJECT_STATUS.md)).

## Read in this order

| Document | What it answers |
|---|---|
| [PROJECT_STATUS.md](PROJECT_STATUS.md) | What is built, measured and still open |
| [PROJECT_BRIEF.md](PROJECT_BRIEF.md) | The business problem, the assignment, constraints and scope |
| [PRD.md](PRD.md) | Requirements with stable IDs: FR, NFR, SEC; acceptance criteria per scenario |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Components, delivery flow, cluster, state and rollback, trust boundaries |
| [PIPELINE_DESIGN.md](PIPELINE_DESIGN.md) | Every workflow in both repositories: jobs, permissions, verification, schema labels |
| [RELEASE_STRATEGY.md](RELEASE_STRATEGY.md) | Canary steps, analysis queries and thresholds, lab traffic, the fault-variant catalogue, the compatibility matrix |
| [DEPLOYMENT.md](DEPLOYMENT.md) | Set up, deploy, verify, roll back and tear down the lab; what carries over to production |
| [ROLLBACK_PLAN.md](ROLLBACK_PLAN.md) | Abort vs app rollback vs database recovery; the compatibility check; runbooks per scenario |
| [RUNBOOK.md](RUNBOOK.md) | Signals, diagnostic commands, and symptom → diagnosis → recovery → check for each failure |
| [TECHNICAL_DESIGN.md](TECHNICAL_DESIGN.md) | Repository layout, Make targets, kind, platform, the chart, secrets, seed and traffic, evidence export |
| [SECURITY.md](SECURITY.md) | Assets, threats and controls, network policy, residual risks |
| [TEST_PLAN.md](TEST_PLAN.md) | Each requirement mapped to its verification; scenario checks |
| [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md) | Eleven milestones and their order |
| [RESULTS.md](RESULTS.md) | Measured targets, scenario runs, charts, conclusions and limitations |
| [adr/](adr/) | The decisions and their alternatives |
| [postmortems/](postmortems/) | Write-ups of the simulated incidents: [unsafe migration](postmortems/2026-12-20-unsafe-migration.md) |

## Decisions

| ADR | Decision | Status |
|---|---|---|
| [0001](adr/0001-build-in-ecom-base-deliver-here.md) | Build in Ecom-Base, deliver from this repository | Accepted |
| [0002](adr/0002-fault-variant-images.md) | One image repository per fault variant (`ecom-cicd-faulty-release:1.0.0`) | Accepted |
| [0003](adr/0003-production-mode.md) | Run the image in production mode | Accepted |
| [0004](adr/0004-kind-only.md) | kind as the only runtime | Accepted |
| [0005](adr/0005-promotion-approval-and-gitops.md) | Approval-gated promotion workflow plus a digest pull request | Accepted |
| [0006](adr/0006-replica-canary-with-prometheus-analysis.md) | Replica-based canary; Prometheus analysis, canary vs stable | Accepted |
| [0007](adr/0007-platform-by-script-app-by-argocd.md) | The lab script installs the platform; Argo CD manages only the app | Accepted |
| [0008](adr/0008-migrations-as-presync-hook.md) | Migrations as an Argo CD PreSync hook | Accepted |
| [0009](adr/0009-cert-manager-lab-ca.md) | cert-manager issues the lab's certificates | Accepted |
| [0010](adr/0010-deployment-events-via-commit-statuses.md) | Deployment events as commit statuses; a workflow mirrors them and opens reverts | Accepted |

The portfolio-wide strategy (master context, revision 1.2) is kept outside version control (`docs/PORTFOLIO_MASTER_CONTEXT.md` is gitignored); this project's documents refine it and cite its sections.
