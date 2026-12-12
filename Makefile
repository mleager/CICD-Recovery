# Commerce Reliability Lab, Project 2. Targets grow with each milestone
# (docs/IMPLEMENTATION_PLAN.md); lab and scenario targets arrive in milestone 3.
.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash

.PHONY: help test lint policy

help: ## List targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-10s %s\n", $$1, $$2}'

test: ## All repository checks (same as the ci workflow)
	@scripts/test.sh all

lint: ## actionlint and shellcheck, from pinned images
	@scripts/test.sh lint

policy: ## Pinning and permissions policy
	@scripts/test.sh policy
