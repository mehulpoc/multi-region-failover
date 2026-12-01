SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

ENV ?= dev
STACK ?= us-east-1/00-foundation
IAC_STATE_BACKEND ?= s3-native
HCP_ORGANIZATION ?= acme
PYTHON ?= python3
TERRAFORM ?= terraform
TERRAGRUNT ?= terragrunt

.PHONY: help fmt fmt-check validate test-tf lint-runbook lint-shell lint test-unit verify \
        bootstrap-plan bootstrap-apply hcp-bootstrap-plan hcp-bootstrap-apply tg-plan tg-apply switch-status deploy-mark

help: ## Show available Makefile targets
	@awk 'BEGIN {FS = ":.*##"; printf "\nMulti-Region Failover Platform — Make Targets\n\n"} \
	  /^[a-zA-Z0-9_-]+:.*?##/ { printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

fmt: ## Format all Terraform files recursively
	$(TERRAFORM) fmt -recursive infra/

fmt-check: ## Check Terraform formatting without modifying files
	$(TERRAFORM) fmt -check -recursive infra/

validate: ## Run terraform init -backend=false && terraform validate on every non-empty root/module
	@set -euo pipefail; \
	found=0; \
	for dir in infra/bootstrap/modules/* infra/bootstrap/hcp-workspaces infra/bootstrap/dev infra/bootstrap/test infra/bootstrap/qa infra/bootstrap/stage infra/bootstrap/prod infra/modules/* infra/stacks/*; do \
	  if [ -d "$$dir" ] && ls "$$dir"/*.tf >/dev/null 2>&1; then \
	    if grep -q "configuration_aliases" "$$dir"/*.tf 2>/dev/null; then \
	      echo "==> Skipping standalone validate on multi-provider child module $$dir (validated via calling stack & test-tf)"; \
	      continue; \
	    fi; \
	    found=$$((found + 1)); \
	    echo "==> Validating $$dir"; \
	    (cd "$$dir" && $(TERRAFORM) init -backend=false -input=false >/dev/null && $(TERRAFORM) validate); \
	  fi; \
	done; \
	echo "Validated $$found Terraform directorie(s)."

test-tf: ## Run terraform test on all modules containing tests/*.tftest.hcl
	@set -euo pipefail; \
	found=0; \
	for dir in infra/bootstrap/modules/* infra/bootstrap/hcp-workspaces infra/modules/* infra/stacks/*; do \
	  if [ -d "$$dir/tests" ] && ls "$$dir/tests"/*.tftest.hcl >/dev/null 2>&1; then \
	    found=$$((found + 1)); \
	    echo "==> Testing Terraform module $$dir"; \
	    (cd "$$dir" && $(TERRAFORM) init -backend=false -input=false >/dev/null && $(TERRAFORM) test); \
	  fi; \
	done; \
	echo "Tested $$found Terraform module(s)."

lint-runbook: ## Run static-stability linter on runbook Python & shell code
	$(PYTHON) tools/runbook_lint.py

lint-shell: ## Syntax-check all shell scripts (and run shellcheck if installed)
	@set -euo pipefail; \
	shopt -s nullglob; \
	for f in tools/*.sh runbooks/*.sh; do \
	  echo "==> bash -n $$f"; \
	  bash -n "$$f"; \
	done; \
	if command -v shellcheck >/dev/null 2>&1; then \
	  for f in tools/*.sh runbooks/*.sh; do shellcheck "$$f"; done; \
	fi

lint: fmt-check lint-runbook lint-shell ## Run all formatting and static-stability linters

test-unit: ## Run all unit test suites (Python, plus Java/DuckDB/Flink when present)
	@set -euo pipefail; \
	if command -v pytest >/dev/null 2>&1; then \
	  pytest -v tests/unit; \
	else \
	  $(PYTHON) -m unittest discover -s tests/unit -p "test_*.py" -v; \
	fi
	@if [ -f glue/booking-daily/test_booking_daily.py ]; then $(PYTHON) -m unittest glue/booking-daily/test_booking_daily.py -v; fi
	@if [ -f services/pom.xml ]; then (cd services && mvn -B test); fi
	@if [ -f flink/booking-lake/pom.xml ]; then (cd flink/booking-lake && mvn -B test); fi

verify: lint validate test-tf test-unit ## Full local verification gate

bootstrap-plan: ## Plan per-account bootstrap stack (usage: make bootstrap-plan ENV=dev IAC_STATE_BACKEND=s3-native)
	cd infra/bootstrap/$(ENV) && $(TERRAFORM) init && $(TERRAFORM) plan -var="iac_state_backend=$(IAC_STATE_BACKEND)"

bootstrap-apply: ## Apply per-account bootstrap stack (usage: make bootstrap-apply ENV=dev IAC_STATE_BACKEND=s3-native)
	cd infra/bootstrap/$(ENV) && $(TERRAFORM) init && $(TERRAFORM) apply -var="iac_state_backend=$(IAC_STATE_BACKEND)"

hcp-bootstrap-plan: ## Optional: plan HCP Terraform project & workspaces (only when IAC_STATE_BACKEND=hcp-terraform)
	cd infra/bootstrap/hcp-workspaces && $(TERRAFORM) init && $(TERRAFORM) plan -var="env=$(ENV)" -var="hcp_organization=$(HCP_ORGANIZATION)"

hcp-bootstrap-apply: ## Optional: create HCP Terraform project & workspaces (only when IAC_STATE_BACKEND=hcp-terraform)
	cd infra/bootstrap/hcp-workspaces && $(TERRAFORM) init && $(TERRAFORM) apply -var="env=$(ENV)" -var="hcp_organization=$(HCP_ORGANIZATION)"

tg-plan: ## Terragrunt plan a single stack (usage: make tg-plan ENV=dev STACK=us-east-1/00-foundation [IAC_STATE_BACKEND=s3-native|hcp-terraform])
	IAC_STATE_BACKEND=$(IAC_STATE_BACKEND) HCP_ORGANIZATION=$(HCP_ORGANIZATION) $(TERRAGRUNT) --working-dir infra/live/$(ENV)/$(STACK) plan

tg-apply: ## Terragrunt apply a single stack (usage: make tg-apply ENV=dev STACK=us-east-1/00-foundation [IAC_STATE_BACKEND=s3-native|hcp-terraform])
	IAC_STATE_BACKEND=$(IAC_STATE_BACKEND) HCP_ORGANIZATION=$(HCP_ORGANIZATION) $(TERRAGRUNT) --working-dir infra/live/$(ENV)/$(STACK) apply

switch-status: ## Inspect primary-Region APP switch status (usage: make switch-status ENV=dev)
	./tools/switch.sh status --env $(ENV) --target-region us-east-1

deploy-mark: ## Dry-run deploy-guard metric emission in us-west-2 (usage: make deploy-mark ENV=stage)
	./tools/deploy-mark.sh --env $(ENV)
