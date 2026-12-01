# Multi-Region Failover & Failback Platform (AWS)

A production-grade, enterprise multi-Region **active-primary (`us-east-1`) / warm-standby (`us-west-2`)** hotel-booking microservices platform on AWS with automated Region impairment detection, statically stable failover, human-gated failback, streaming & Iceberg data lake, Temporal Cloud sagas, Bedrock/AgentCore AI concierge, Amazon Connect voice/chat, and 20 scripted chaos verification scenarios.

---

## Core Architectural Invariants

Every component in this repository enforces six strict architectural guarantees:

1. **DNS Failover via Route 53 Failover Records + Inverted S3 Switch Health Checks Only**
   - Zero Route 53 write API calls during failover or failback (verified via CloudTrail).
   - No Route 53 ARC, Global Accelerator, weighted, latency, or geolocation routing.
   - Primary Region switches live in the **standby** S3 bucket (`us-west-2`) and vice versa; inverted HTTPS health checks match `STATE=OFF` so writing `STATE=OFF` flips Route 53 to `SECONDARY` with `evaluate_target_health = false`.
2. **Three-Layer Static Stability**
   - Failover runs exclusively from `us-west-2` and never touches `us-east-1`, Route 53, ARC, EventBridge, or Step Functions.
   - Enforced simultaneously in code ([lambdas/runbook/aws.py](lambdas/runbook/aws.py)), IAM explicit `Deny` policies ([infra/modules/runbook-lambda/main.tf](infra/modules/runbook-lambda/main.tf)), and CI static analysis ([tools/runbook_lint.py](tools/runbook_lint.py) rules `SS001`–`SS006`).
3. **No EventBridge & No Step Functions**
   - CloudWatch composite alarm invokes the failover Lambda directly.
   - Glue ETL uses a native Glue `SCHEDULED` trigger; durable booking sagas use Temporal Cloud; nightly drill readiness runs on MWAA (Airflow 2.10).
4. **Latch & Human-Gated Failback**
   - APP-scope failover sets `LATCH=SET` in S3 (`latch/<app>`) to prevent automated bounce-back; `STATE=ON` is permitted **only** inside [lambdas/runbook/failback.py](lambdas/runbook/failback.py) (enforced by linter rule `SS004`).
5. **Dual-Region Switch Guard**
   - [lambdas/switch-guard/handler.py](lambdas/switch-guard/handler.py) monitors S3 switch updates in both Regions, immediately pages on-call if both Regions ever read `STATE=OFF`, and holds zero write permissions.
6. **Multi-Account Isolation, Dual State Backends & Zero Committed Secrets**
   - Five isolated AWS accounts (`dev`, `test`, `qa`, `stage`, `prod`) with non-overlapping VPC CIDRs, per-team GitHub OIDC roles, dual Terraform state backend support (**`s3-native`** in `us-west-2` with `use_lockfile = true` by default, or optional **`hcp-terraform`** via `IAC_STATE_BACKEND=hcp-terraform`), and zero real AWS account IDs or credentials in version control.

---

## Documentation Index

| Document | Scope |
| --- | --- |
| [docs/DESIGN.md](docs/DESIGN.md) | Comprehensive full-repository technical design document covering every module, stack, microservice, Lambda, streaming/lake pipeline, AI/Connect flow, runbook engine, CI/CD workflow, and trade-off |
| [docs/TERRAFORM_DESIGN.md](docs/TERRAFORM_DESIGN.md) | Deep-dive Terraform & Terragrunt infrastructure design guide: 4-layer code rationale, file-by-file execution trace, exact 12-wave stack creation order per environment, and DAG cycle-breaking patterns |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | System topology, Route 53 inverted-switch mechanics, Terragrunt DAG & decoupling rules, microservices, data/streaming/lake, Temporal, AI/Connect, and detection architecture |
| [docs/architecture.drawio](docs/architecture.drawio) | Interactive 3-page draw.io diagram (Multi-Region System Architecture, Failover & Failback State Machine, and Terraform & Terragrunt 4-Layer DAG) |
| [docs/RUNBOOK.md](docs/RUNBOOK.md) | Step-by-step operator playbooks for automatic/planned failover (12 steps), service failover (6 steps), human-gated failback (13 steps), break-glass CLIs, incident recovery, and chaos drills |
| [docs/COST.md](docs/COST.md) | Per-environment AWS Budgets, monthly component cost model, active vs warm-standby cost controls, and non-prod FinOps recommendations |

---

## Multi-Account Environment Matrix

| Environment | AWS Account Variable | VPC CIDRs (`use1` / `usw2` / `use2`) | Aurora ACU | ECS Tasks (Pri / Stb) | Optional Suites (`streaming`/`lake`/`ai`/`temporal`/`mwaa`) | FIS / Loadgen | Auto-Failover Armed | Monthly Budget |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `dev` | `AWS_ACCOUNT_ID_DEV` | `10.10.0.0/16` / `10.11.0.0/16` / `10.12.0.0/16` | `0.5–2` | `1 / 1` | Off by default | On / On | No | `$200` |
| `test` | `AWS_ACCOUNT_ID_TEST` | `10.20.0.0/16` / `10.21.0.0/16` / `10.22.0.0/16` | `0.5–2` | `2 / 1` | Off by default | On / On | No | `$400` |
| `qa` | `AWS_ACCOUNT_ID_QA` | `10.30.0.0/16` / `10.31.0.0/16` / `10.32.0.0/16` | `0.5–4` | `2 / 1` | Enabled | On / On | No | `$800` |
| `stage` | `AWS_ACCOUNT_ID_STAGE` | `10.40.0.0/16` / `10.41.0.0/16` / `10.42.0.0/16` | `1–8` | `2 / 1` | Enabled | On / On | Yes | `$1,500` |
| `prod` | `AWS_ACCOUNT_ID_PROD` | `10.50.0.0/16` / `10.51.0.0/16` / *none* | `2–32` | `4 / 2` | Enabled | Off / Off | Yes | `$5,000` |

> Never commit real AWS account IDs or secrets. Supply `AWS_ACCOUNT_ID_<ENV>` and `ALERT_EMAIL_<ENV>` via GitHub Environment Secrets or local environment variables.

---

## Repository Layout

```text
.
├── .github/
│   ├── CODEOWNERS                       # 5-team ownership (platform, data, booking, ai, sre)
│   └── workflows/                       # OIDC pr-ci.yml, build-and-promote.yml, drift-detection.yml
├── infra/
│   ├── bootstrap/<env>/                 # Per-account us-west-2 S3 state bucket + 10 least-privilege OIDC team roles
│   ├── bootstrap/hcp-workspaces/        # Optional HCP Terraform project + per-stack workspaces (hcp-terraform mode)
│   ├── modules/                         # 29 reusable Terraform modules (each with tests/*.tftest.hcl)
│   ├── stacks/                          # 18 composable service/global stacks
│   └── live/                            # Terragrunt root.hcl, org.hcl, _envcommon/, dev..prod/
├── services/                            # 6 Java 21 Spring Boot 3.5 microservices + common + common-db + Dockerfile
├── lambdas/                             # notices, switch-guard, runbook, agent-tools, chat-bridge, memory-replicator
├── runbooks/                            # Regional-STS break-glass CLIs (failover-app, failback-app, lambda-outage)
├── canaries/probe/                      # CloudWatch Synthetics Node.js canaries (S1, S2, self-canary)
├── flink/booking-lake/                  # Managed Flink 1.20 Iceberg v2 upsert pipeline (Java 21 Maven)
├── glue/booking-daily/                  # Glue 5.0 Spark SQL rolling 3-day MERGE INTO + DuckDB/SQLite unit tests
├── ai/kb/ & agents/booking-agent/       # Bedrock S3 Vectors KB docs & AgentCore Nova Micro booking agent
├── airflow/dags/                        # MWAA Airflow 2.10 nightly drill readiness DAG
├── loadgen/                             # k6 hotel-booking load journey (us-east-2 non-prod only)
├── tools/                               # runbook_lint.py, switch.sh, deploy-mark.sh, kafka-failback.sh, lake_catchup.py, readiness.py, agent_chat.py
├── tests/
│   ├── unit/                            # Python unit test suites (governance, linter, lambdas, runbook, scenarios)
│   └── scenarios/                       # Phase 2 + T1–T19 + TP5 dry-run-by-default chaos drivers + run_all.py
├── docs/                                # DESIGN.md, TERRAFORM_DESIGN.md, ARCHITECTURE.md, architecture.drawio, RUNBOOK.md, COST.md
└── Makefile                             # Unified lint, validate, test-tf, test-unit, verify, and Terragrunt helpers
```

---

## Quick Start

### Prerequisites
- **Terraform** `>= 1.11.0`, **Terragrunt** `>= 0.75.0`
- **Python** `>= 3.12` (stdlib `unittest` works with zero external packages; `pytest` and `duckdb` supported when installed)
- **Java 21+** and **Maven** `>= 3.9` (for `services/` and `flink/booking-lake/`)
- **AWS CLI v2** (for live deployments and scenario execution)

### 1. Run Full Local Verification Gate (No AWS Credentials Required)
```bash
make verify
```
`make verify` runs:
1. `make lint` — `terraform fmt -check -recursive infra/`, `python3 tools/runbook_lint.py`, and `bash -n` on all shell scripts in `tools/` and `runbooks/`.
2. `make validate` — `terraform init -backend=false && terraform validate` across all 52 Terraform directories (bootstrap, optional HCP workspaces, modules, and stacks).
3. `make test-tf` — `terraform test` across all 32 module/stack `.tftest.hcl` test suites using `mock_provider`.
4. `make test-unit` — Python unit tests (`tests/unit/`), Glue rolling-3-day SQL test (`glue/booking-daily/test_booking_daily.py`), Java 21 Spring Boot services (`services/pom.xml`), and Flink Iceberg local pipeline (`flink/booking-lake/pom.xml`).

### 2. Bootstrap an AWS Account & Deploy Stacks (Acyclic DAG Order)

#### Option A — `s3-native` Backend (Default, Recommended for Static Stability)
```bash
# Step 0: Bootstrap us-west-2 S3 remote state bucket + 10 GitHub OIDC team roles (once per account)
export AWS_ACCOUNT_ID_DEV=111122223333   # Replace with your real dev account ID
make bootstrap-plan  ENV=dev
make bootstrap-apply ENV=dev

# Step 1..12: Apply stacks in exact acyclic wave order via Terragrunt
# See docs/TERRAFORM_DESIGN.md for all 12 waves & reverse teardown order
make tg-plan  ENV=dev STACK=us-east-1/00-foundation
make tg-apply ENV=dev STACK=us-east-1/00-foundation
```

#### Option B — `hcp-terraform` Backend (Optional)
```bash
export AWS_ACCOUNT_ID_DEV=111122223333   # Replace with your real dev account ID
export TF_TOKEN_app_terraform_io="<your-hcp-token>"

# Step 0a: Create 10 GitHub OIDC team roles in AWS (skips creating S3 state bucket)
make bootstrap-apply     ENV=dev IAC_STATE_BACKEND=hcp-terraform

# Step 0b: Create HCP Terraform Project + per-stack workspaces (26 non-prod / 25 prod)
make hcp-bootstrap-apply ENV=dev HCP_ORGANIZATION=<your-hcp-org>

# Step 1..12: Deploy stacks using HCP Terraform remote state
make tg-plan  ENV=dev STACK=us-east-1/00-foundation IAC_STATE_BACKEND=hcp-terraform HCP_ORGANIZATION=<your-hcp-org>
make tg-apply ENV=dev STACK=us-east-1/00-foundation IAC_STATE_BACKEND=hcp-terraform HCP_ORGANIZATION=<your-hcp-org>
```

### 3. Dry-Run Verification Scenarios
All 20 scenario drivers default to `--dry-run` and require `--confirm` to mutate live AWS resources:
```bash
# Dry-run the entire verification suite (Phase 2, T1–T19, TP5)
python3 tests/scenarios/run_all.py --env dev

# Dry-run a single scenario and write Markdown evidence under reports/
python3 tests/scenarios/t3_planned_switchover.py --env dev
```

---

## CI/CD & Multi-Team Governance

- **Pull Requests ([pr-ci.yml](.github/workflows/pr-ci.yml)):** Path-filtered matrix running Terraform formatting/validation/tests, `tools/runbook_lint.py` on any runbook change, Maven `verify`, Python unit suites, DuckDB SQL test, Flink local test, and `dev` Terragrunt plan comments.
- **Build & Cross-Account Promotion ([build-and-promote.yml](.github/workflows/build-and-promote.yml)):** Builds ARM64 container images (`svc-*`, `booking-agent`), `runbook.zip`, and `booking-lake.jar` once per commit SHA, scans with Trivy, promotes immutable SHA tags through `dev → test → qa → stage → prod`, and emits `deploy-mark` in `us-west-2` before `us-east-1` application rollouts in `stage`/`prod`.
- **Nightly Drift Detection ([drift-detection.yml](.github/workflows/drift-detection.yml)):** Runs scheduled `terragrunt plan -detailed-exitcode` per environment and notifies SRE on drift.
- **Approval Gates ([CODEOWNERS](.github/CODEOWNERS)):** Separates Platform, Data, Booking, AI, and SRE Resiliency ownership across directories and GitHub Environments.
