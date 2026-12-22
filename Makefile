# Commerce Reliability Lab, Project 2. Targets grow with each milestone
# (docs/IMPLEMENTATION_PLAN.md).
.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash

.PHONY: help test lint render policy analysis-queries promote-verify lab-limits lab-up lab-down lab-reset-db compat-check ui rollout scenario-run charts

help: ## List targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-17s %s\n", $$1, $$2}'

test: ## All repository checks (same as the ci workflow)
	@scripts/test.sh all

lint: ## actionlint, shellcheck and helm lint, from pinned images
	@scripts/test.sh lint

render: ## Render the charts and check them against the schemas
	@scripts/test.sh render

policy: ## Pinning, permissions and pod security policy
	@scripts/test.sh policy

analysis-queries: ## Check the PromQL in the canary analysis and the dashboards
	@scripts/test.sh analysis-queries

promote-verify: ## Check an image before promotion, e.g. REPOSITORY=ecom-base VERSION=1.0.1 DIGEST=sha256:…
	@scripts/promote-verify.sh "$(REPOSITORY)" "$(VERSION)" "$(DIGEST)"

lab-limits: ## Raise the file-watcher limits until the next reboot (asks for sudo)
	sudo sysctl fs.inotify.max_user_instances=512 fs.inotify.max_user_watches=524288

lab-up: ## Create the lab (safe to run again)
	@scripts/lab-up.sh

lab-down: ## Delete the lab and check that nothing is left
	@scripts/lab-down.sh

lab-reset-db: ## Put the database back to the baseline release (deletes all data)
	@scripts/lab-reset-db.sh

compat-check: ## Can a rollback target run on the live schema? TARGET=ecom-base@sha256:…
	@scripts/compat-check.sh "$(TARGET)"

ui: ## Open Argo CD, Grafana, Prometheus and Mailpit on localhost until Ctrl+C
	@scripts/lab-ui.sh

scenario-run: ## Run a scenario end to end, e.g. SCENARIO=faulty-release
	@scripts/scenario.sh $(SCENARIO)

charts: ## Redraw the charts in docs/images from the committed evidence
	@scripts/charts.sh

rollout: ## Argo Rollouts command in the lab, e.g. CMD="get rollout ecom"
	@source scripts/lib/common.sh && load_versions && lab_rollouts --namespace ecom $(or $(CMD),--help)
