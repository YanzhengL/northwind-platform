# Northwind Platform - one entry point for every routine action.
# Stub targets print what they will do; replace them as each milestone lands.
SHELL := /bin/bash
ENV ?= dev
TF_DIR := terraform/envs/$(ENV)
# Helm releases have their own stack, because planning them needs a reachable cluster (ADR 0050).
K8S_DIR := terraform/envs/$(ENV)-k8s
# Must match local.cluster_name in both stacks.
CLUSTER := nw-$(ENV)-eks
# The only region the SCPs allow (ADR 0022).
REGION := eu-west-2

# Make ignores an unknown variable, so env=shared would silently run against the default ENV.
ifeq ($(origin env),command line)
$(error Use ENV=$(env), not env=$(env))
endif

.PHONY: help bootstrap bootstrap-plan bootstrap-check env-guard env-init k8s-init up down k8s-down teardown-check plan apply drill-1 drill-2 drill-3 drill-4 drill-5 diagram lint test tools-update

help: ## Show targets
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-14s %s\n", $$1, $$2}'

BOOTSTRAP_DIR := terraform/bootstrap
BOOTSTRAP_PROFILE ?= nw-management

# Bootstrap is applied by a human with SSO, never by CI, so pin the profile for these targets only.
bootstrap bootstrap-plan bootstrap-check: export AWS_PROFILE := $(BOOTSTRAP_PROFILE)

# Fail fast with a clear message instead of a cryptic Terraform/backend error.
bootstrap-check:
	@test -f $(BOOTSTRAP_DIR)/terraform.tfvars || { echo "Missing $(BOOTSTRAP_DIR)/terraform.tfvars - copy terraform.tfvars.example and fill it in."; exit 1; }
	@test -f $(BOOTSTRAP_DIR)/backend.s3.tfbackend || { echo "Missing $(BOOTSTRAP_DIR)/backend.s3.tfbackend - first-ever run? Follow 'First-ever run' in $(BOOTSTRAP_DIR)/README.md."; exit 1; }
	@aws sts get-caller-identity > /dev/null 2>&1 || { echo "No valid AWS session for profile '$(AWS_PROFILE)' - run: aws sso login --profile $(AWS_PROFILE)"; exit 1; }
	terraform -chdir=$(BOOTSTRAP_DIR) init -input=false -backend-config=backend.s3.tfbackend

bootstrap-plan: bootstrap-check ## Plan the bootstrap stack (expect: No changes)
	terraform -chdir=$(BOOTSTRAP_DIR) plan

# Apply prompts for "yes" after showing the plan - that prompt is the review gate.
bootstrap: bootstrap-check ## Apply state bucket + GitHub OIDC roles (after the first-ever run)
	terraform -chdir=$(BOOTSTRAP_DIR) apply

ENV_PROFILE ?= nw-$(ENV)
STATE_PROFILE ?= nw-management

# An allowlist, so a typo or ENV=shared (the DNS stack, ADR 0041) can never reach apply or destroy.
env-guard:
	@case "$(ENV)" in dev|prod) ;; *) echo "Refusing ENV=$(ENV): up, down and teardown-check only accept dev or prod (ADR 0041)."; exit 1 ;; esac

# State and resources use different profiles (ADR 0040), so both sessions are checked.
env-init:
	@for f in backend.s3.tfbackend terraform.tfvars; do test -f $(TF_DIR)/$$f || { echo "Missing $(TF_DIR)/$$f - see the comments in $(TF_DIR)/backend.tf and terraform.tfvars.example."; exit 1; }; done
	@for p in $(STATE_PROFILE) $(ENV_PROFILE); do aws sts get-caller-identity --profile $$p > /dev/null 2>&1 || { echo "No valid AWS session for profile '$$p' - run: aws sso login --profile $$p"; exit 1; }; done
	terraform -chdir=$(TF_DIR) init -input=false -backend-config=backend.s3.tfbackend

plan: env-init ## terraform plan for ENV (default dev)
	terraform -chdir=$(TF_DIR) plan

# Separate from env-init, so `make plan` also works for stacks without a -k8s partner. Runs before any
# apply, so a missing file stops `make up` before the cluster starts costing money.
k8s-init: env-init
	@for f in backend.s3.tfbackend terraform.tfvars; do test -f $(K8S_DIR)/$$f || { echo "Missing $(K8S_DIR)/$$f - see the comments in $(K8S_DIR)/backend.tf and terraform.tfvars.example."; exit 1; }; done
	terraform -chdir=$(K8S_DIR) init -input=false -backend-config=backend.s3.tfbackend

# No -auto-approve: the "yes" prompt after each plan is the review gate, as with bootstrap.
# kubeconfig is refreshed every time: a rebuilt cluster keeps its name but gets a new endpoint and CA.
up: env-guard env-init k8s-init ## Create network + cluster, then the Helm stack, for ENV (Argo CD bootstrap comes in Week 3)
	terraform -chdir=$(TF_DIR) apply
	aws eks update-kubeconfig --name $(CLUSTER) --alias $(CLUSTER) --profile $(ENV_PROFILE) --region $(REGION)
	terraform -chdir=$(K8S_DIR) apply

# Reverse order of up: without its cluster, the Helm stack can't be destroyed (ADR 0050).
down: env-guard env-init k8s-init ## Destroy the Helm stack, then network + cluster, for ENV, then check nothing billable is left
	@$(MAKE) --no-print-directory k8s-down
	terraform -chdir=$(TF_DIR) destroy
	@$(MAKE) --no-print-directory teardown-check

# Refuses while an Ingress or LoadBalancer Service exists: the controller made their load balancers outside
# Terraform, and once it's gone nothing deletes them, so they keep billing and block the VPC destroy.
# A failed kubectl call refuses too, so "can't reach the cluster" never passes as "none".
# Skipped when the cluster is already gone, so a half-finished `make down` can be run again.
# One recipe without $(MAKE): make runs lines containing it even under `make -n`.
# Day 6 replaces the refusal with automatic deletion and waiting.
k8s-down: env-guard
	@found=$$(aws eks list-clusters --profile $(ENV_PROFILE) --region $(REGION) --query "clusters[?@=='$(CLUSTER)']" --output text) || exit 1; \
	if [ -z "$$found" ]; then echo "No cluster $(CLUSTER): skipping $(K8S_DIR). If its state still lists a release, see ADR 0050."; exit 0; fi; \
	aws eks update-kubeconfig --name $(CLUSTER) --alias $(CLUSTER) --profile $(ENV_PROFILE) --region $(REGION) || exit 1; \
	unreachable="Refusing: can't list load balancers in $(CLUSTER). If your IP changed, update public_access_cidrs in $(TF_DIR)/terraform.tfvars and apply that stack first."; \
	ing=$$(kubectl --context $(CLUSTER) --request-timeout=20s get ingress -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{" "}{end}') || { echo "$$unreachable"; exit 1; }; \
	svc=$$(kubectl --context $(CLUSTER) --request-timeout=20s get service -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}/{.metadata.name}{" "}{end}') || { echo "$$unreachable"; exit 1; }; \
	if [ -n "$$ing$$svc" ]; then echo "Refusing: delete these first and wait until they are gone. Ingresses: $${ing:-none}; LoadBalancer Services: $${svc:-none}"; exit 1; fi; \
	terraform -chdir=$(K8S_DIR) destroy

# Asks AWS, not the state file, because a leftover resource may no longer be in state.
# A failed AWS call exits non-zero, so it can't pass as "clean".
# Clusters and load balancers are matched without a tag: only our resources live in this account, and a load
# balancer made outside Terraform may be untagged. elb covers the classic ones Kubernetes can create itself.
# Day 6 replaces this with tools/teardown_verifier.py.
teardown-check: env-guard ## Fail if a cluster, load balancer, NAT gateway or Elastic IP still exists in ENV
	@export AWS_PROFILE=$(ENV_PROFILE) AWS_REGION=$(REGION); \
	nats=$$(aws ec2 describe-nat-gateways --filter Name=tag:env,Values=$(ENV) Name=state,Values=pending,available --query 'NatGateways[].NatGatewayId' --output text) || exit 1; \
	eips=$$(aws ec2 describe-addresses --filters Name=tag:env,Values=$(ENV) --query 'Addresses[].AllocationId' --output text) || exit 1; \
	clusters=$$(aws eks list-clusters --query 'clusters[]' --output text) || exit 1; \
	lbs=$$(aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerName' --output text) || exit 1; \
	clbs=$$(aws elb describe-load-balancers --query 'LoadBalancerDescriptions[].LoadBalancerName' --output text) || exit 1; \
	if [ -n "$$nats$$eips$$clusters$$lbs$$clbs" ]; then echo "Still running and billed in ENV=$(ENV): NAT gateways: $${nats:-none}; Elastic IPs: $${eips:-none}; EKS clusters: $${clusters:-none}; load balancers: $${lbs:-none}; classic load balancers: $${clbs:-none}"; exit 1; fi; \
	echo "Clean: no EKS cluster or load balancer in the account, and no NAT gateway or Elastic IP tagged env=$(ENV)."

drill-1: ## Incident drill: latency spike on orders-api (Week 5)
	@echo "TODO Week 5: enable /chaos/latency, see docs/runbooks/"

drill-2: ## Incident drill: bad deploy / crash loop (Week 6)
	@echo "TODO Week 6"

drill-3: ## Incident drill: node loss (Week 6)
	@echo "TODO Week 6"

drill-4: ## Incident drill: broken IAM permission (Week 6)
	@echo "TODO Week 6"

drill-5: ## Incident drill: SQS backlog (Week 6)
	@echo "TODO Week 6"

diagram: ## Regenerate architecture diagrams from code
	python docs/diagrams/architecture.py

lint: ## Run all pre-commit hooks on every file
	pre-commit run --all-files

test: ## Run Python tests for apps, tools and Checkov policies
	pytest -q apps tools tests

tools-update: ## Update pre-commit hook versions
	pre-commit autoupdate --freeze
