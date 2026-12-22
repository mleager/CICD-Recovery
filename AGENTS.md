# Agent guide

Project 2 of the Commerce Reliability Lab: the delivery pipeline for the Ecom-Base application. That covers promotion of verified image digests, GitOps deployment to a local kind cluster, Argo Rollouts canary analysis, automatic abort, rollback and deployment records. The design is accepted and implementation follows [docs/IMPLEMENTATION_PLAN.md](docs/IMPLEMENTATION_PLAN.md). Start with [docs/README.md](docs/README.md).

## Commands

| Purpose | Command |
|---|---|
| All checks (same as the `ci` workflow) | `make test` |
| One check | `make lint`, `make render`, `make policy`, `make analysis-queries` |
| Create or update the lab, delete it | `make lab-up`, `make lab-down` |
| Check an image before promotion | `make promote-verify REPOSITORY=ecom-base VERSION=… DIGEST=sha256:…` |
| Run a scenario end to end, with its checks and evidence | `make scenario-run SCENARIO=faulty-release` |
| Redraw the charts in `docs/images/` from the committed evidence | `make charts` |

Tools run from images pinned in `versions.env`; only Docker and kind are installed locally ([Tools](docs/TECHNICAL_DESIGN.md#tools)). A new tool, chart or image goes into `versions.env` with its version, release date and digest or checksum.

## Rules that must hold

- **No application code here, and no changes to it** (master context §2.4). The app is consumed as images from `ghcr.io/mleager/ecom-<variant>`. A fault that must live in the code is a variant built from a tag in Ecom-Base ([ADR-0002](docs/adr/0002-fault-variant-images.md)).
- **Images are pinned by digest, everywhere.** No `latest` and no tag-only references, including platform images and the kind node image.
- **Dependencies:** exact versions for charts, CLIs and images, and every GitHub Action pinned to a commit SHA. A new version must be at least two weeks old.
- **Security releases** (a release whose notes list security fixes) may be adopted before they are two weeks old, when the fix applies here. Record the release date, the fixes and the adoption date next to the pin in `versions.env`.
- **The cluster pulls; nothing pushes.** CI never holds a kubeconfig or cluster credentials.
- **Production mode only:** TLS to the API, `verify-full` to PostgreSQL, STARTTLS to Mailpit. Never send real mail.
- **Local only.** Nothing creates cloud resources or costs money.
- **Secrets** are generated into Kubernetes Secrets by `lab-up`. Never commit them, print them, or include them in evidence bundles. Never read token stores (`pass`, credential helpers); the maintainer logs in themselves.
- **Results are real.** Never write measurements, abort times or outcomes that didn't come from an actual run. Label simulations as simulations.
- **Ask first** before pushing, creating repositories, publishing images, merging to `main`, or anything outside the local machine.

## Documentation

- The design docs are in `docs/`. Decisions go in `docs/adr/`, using the template in master context §12.13. Change an ADR's status rather than rewriting its history.
- Requirement IDs (FR, NFR, SEC) in [docs/PRD.md](docs/PRD.md) are stable. Reference them from tests and plans.
- Keep docs proportionate: tables over prose, and no document that only exists for completeness.
