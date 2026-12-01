# Terraform & Terragrunt Infrastructure Design Document

**Audience:** Platform Engineers, SREs, Cloud Architects, and Contributors  
**Scope:** End-to-end design of `infra/` — from zero-state account bootstrap to multi-Region, multi-account, multi-team Terragrunt orchestration across 5 AWS accounts (`dev`, `test`, `qa`, `stage`, `prod`), 29 Terraform modules, 18 composable stacks, and up to 25 isolated state files per environment.

---

## Table of Contents

1. [Why This Infrastructure Architecture Was Selected](#1-why-this-infrastructure-architecture-was-selected)
2. [Four-Layer Code Architecture (Written From Scratch)](#2-four-layer-code-architecture-written-from-scratch)
3. [File-by-File Execution Trace: Which File Gets Processed First?](#3-file-by-file-execution-trace-which-file-gets-processed-first)
4. [Exact Environment Stack Creation Order (Waves 0–12)](#4-exact-environment-stack-creation-order-waves-012)
5. [How Circular Dependencies Were Eliminated (DAG Patterns)](#5-how-circular-dependencies-were-eliminated-dag-patterns)
6. [Provider Generation, Multi-Region Aliases & State Locking](#6-provider-generation-multi-region-aliases--state-locking)
7. [Environment Differences (`dev`, `test`, `qa`, `stage`, `prod`)](#7-environment-differences-dev-test-qa-stage-prod)
8. [Local Validation, Testing & CI/CD Execution Model](#8-local-validation-testing--cicd-execution-model)

---

## 1. Why This Infrastructure Architecture Was Selected

Building a multi-Region failover platform across 5 AWS accounts and 5 autonomous teams (`platform`, `data`, `booking`, `ai-cx`, `sre`) breaks down quickly with naive Terraform layouts. Every structural decision in `infra/` solves a concrete operational failure mode:

| Anti-Pattern Avoided | Problem It Causes | Pattern Selected in This Repo |
| --- | --- | --- |
| **Single Monolithic Terraform Root** | All 5 teams contend on one state lock; a typo in AI breaks VPC or DNS; 20+ minute `terraform plan` times; single mega-IAM role has admin over everything. | **Directory-per-Service State Isolation:** Every `<env>/<region>/<layer>` directory gets its own state file (`<region>/<layer>/terraform.tfstate`) and team-scoped OIDC IAM role. |
| **Terraform Workspaces for `dev`..`prod`** | Easy to apply `dev` variables into `prod` workspace; all accounts share one backend config; hard to diff environments in PRs. | **Explicit Account Directories (`infra/live/{dev,test,qa,stage,prod}/`)** with `allowed_account_ids` enforced on every generated AWS provider. |
| **Copy-Pasted HCL Across 5 Accounts × 25 Stacks** | 124 near-duplicate `main.tf` / `backend.tf` / `provider.tf` files drift rapidly. | **DRY Terragrunt Hierarchy:** `root.hcl` + `org.hcl` + `_envcommon/*.hcl` + `<env>/env.hcl` + `<region>/region.hcl` so each live leaf `terragrunt.hcl` is just **8 lines**. |
| **Terragrunt-Coupled Modules** | Modules cannot be tested with native `terraform test` or reused outside Terragrunt. | **100% Pure Terraform Modules (`infra/modules/`) & Stacks (`infra/stacks/`):** Terragrunt only orchestrates live inputs, state, providers, and dependencies. |
| **Remote State Stored in Primary Region (`us-east-1`)** | If `us-east-1` fails, operators cannot inspect state or run emergency plans. | **Remote State in Standby/Control-Plane Region (`us-west-2`)** with Terraform `>= 1.11` native S3 lockfiles (`use_lockfile = true`, zero DynamoDB dependency). |
| **Circular Cross-Stack Dependencies** | `terragrunt run-all` aborts on cycles (e.g., `application` ↔ `switches-dns` or `ai-platform` ↔ `application`). | **Strict Acyclic DAG (4 Decoupling Patterns):** SSM wiring contracts, pre-created log groups, symmetric SSM peer discovery, and 4-way split `global/` stacks. |

---

## 2. Four-Layer Code Architecture (Written From Scratch)

The `infra/` directory is structured into **four strictly separated layers**, built bottom-up:

```text
infra/
├── bootstrap/                  # LAYER 1: Pure Terraform (run ONCE per AWS account before Terragrunt)
│   ├── modules/account-bootstrap/   # Creates us-west-2 S3 state bucket + KMS + 10 GitHub OIDC team roles
│   ├── dev/ ... prod/               # One thin root per account (local/bootstrapped state)
│
├── modules/                    # LAYER 2: 29 Pure Reusable Terraform Modules (building blocks)
│   ├── network/                     # Each module has main.tf, variables.tf, outputs.tf, versions.tf,
│   ├── aurora-global/               #   and tests/*.tftest.hcl (mock_provider unit tests)
│   └── ... (29 total)
│
├── stacks/                     # LAYER 3: 18 Pure Composable Service Stacks (domain compositions)
│   ├── foundation/                  # Calls 1..N modules from Layer 2, publishes outputs + SSM contracts,
│   ├── application/                 #   and contains a standalone provider.tf for offline terraform validate
│   └── ... (18 total)
│
└── live/                       # LAYER 4: Terragrunt Multi-Account / Multi-Region Orchestration
    ├── org.hcl                      # Global project defaults (org, app, regions, 6 service names)
    ├── root.hcl                     # Generates backend.tf, provider.tf, versions_override.tf & common inputs
    ├── _envcommon/                  # 18 shared per-stack Terragrunt configs (source, dependencies, inputs)
    └── {dev,test,qa,stage,prod}/    # 5 isolated accounts
        ├── env.hcl                  # Account ID, CIDRs, sizing, feature toggles, budget
        ├── global/                  # 4 cross-Region global stacks + region.hcl
        ├── us-east-1/               # 9 primary-Region stacks + region.hcl
        ├── us-west-2/               # 11 standby/control-plane stacks + region.hcl
        ├── us-east-2/               # loadgen stack + region.hcl (absent in prod!)
        └── temporal/                # temporal-namespace stack + region.hcl
```

### Why Four Layers Instead of Two or Three?
1. **`bootstrap/` is separate from `live/`** because Terragrunt's `root.hcl` expects an S3 state bucket and GitHub OIDC IAM roles to already exist. `bootstrap/` breaks that chicken-and-egg problem using plain `terraform init && terraform apply`.
2. **`modules/` is separate from `stacks/`** so atomic primitives (`kms-mrk`, `r53-switch-check`, `secrets-replica`) can be reused across multiple stacks and unit-tested in isolation with `terraform test`.
3. **`stacks/` is separate from `live/`** so domain compositions (e.g., `foundation` combining `network` + `kms-mrk` + `ecr-replication` + `dns-probe` + SNS + pre-created log groups) stay **pure Terraform**, validating independently via `make validate` without requiring Terragrunt.
4. **`_envcommon/` is separate from `<env>/`** so wiring rules (`dependency "foundation"`, `skip_outputs = !enable_streaming`, `mock_outputs`) are written **once** and inherited identically across all 5 accounts.

---

## 3. File-by-File Execution Trace: Which File Gets Processed First?

Understanding **exact file processing order** removes all mystery from Terragrunt + Terraform execution.

### 3.1 Phase A — Per-Account Bootstrap (`infra/bootstrap/<env>/`)
Before any Terragrunt command can run in an account (e.g., `dev`), an administrator runs:
```bash
make bootstrap-plan ENV=dev
make bootstrap-apply ENV=dev
```
This runs plain Terraform inside `infra/bootstrap/dev/`. Terraform loads **all `*.tf` files in that directory as a single unordered compilation unit**, then resolves the module graph:

1. **`infra/bootstrap/dev/versions.tf`** — Pins Terraform `>= 1.11.0` and `hashicorp/aws >= 5.80.0, < 6.0.0`.
2. **`infra/bootstrap/dev/providers.tf`** — Configures the AWS provider in `us-west-2` (so the remote-state bucket and KMS key are created in the standby/control-plane Region).
3. **`infra/bootstrap/dev/variables.tf` + `terraform.tfvars`** (copied from `terraform.tfvars.example`, gitignored) — Supplies `org`, `app`, `github_org`, `github_repo`, `iac_state_backend`.
4. **`infra/bootstrap/dev/main.tf`** — Invokes `module "bootstrap"` pointing to `../modules/account-bootstrap` with environment-specific guardrails (e.g., `env = "dev"`, `state_force_destroy = true`; in `prod`: `state_force_destroy = false`, `allow_main_branch_apply = false`).
5. **`infra/bootstrap/modules/account-bootstrap/main.tf` & `iam_oidc.tf`** — Creates:
   - Encrypted, versioned S3 state bucket in `us-west-2`: `<org>-<app_short>-<env>-tfstate-<account_id>`
   - Dedicated state KMS key
   - GitHub Actions OIDC Identity Provider (optional if already present in account)
   - **10 least-privilege OIDC IAM roles**: `ci-{platform,data,booking,ai,sre}-{plan,apply}` with explicit permission boundaries
6. **`infra/bootstrap/dev/outputs.tf`** — Outputs the state bucket name and all 10 OIDC role ARNs (wired into GitHub Environment Secrets).

---

### 3.2 Phase B — Live Stack Execution (`infra/live/<env>/<region>/<layer>/`)
Now trace what happens **file by file** when you run a live stack, for example:
```bash
make tg-apply ENV=dev STACK=us-east-1/40-application
# executes: terragrunt --working-dir infra/live/dev/us-east-1/40-application apply
```

```mermaid
sequenceDiagram
    autonumber
    participant TG as Terragrunt CLI
    participant Leaf as live/dev/us-east-1/40-application/terragrunt.hcl
    participant Root as live/root.hcl
    participant Vars as org.hcl + dev/env.hcl + us-east-1/region.hcl
    participant Common as live/_envcommon/application.hcl
    participant State as S3 State Bucket (us-west-2)
    participant Cache as .terragrunt-cache/ (stacks/application)
    participant TF as Terraform Engine

    TG->>Leaf: 1. Read leaf terragrunt.hcl FIRST
    Leaf->>Root: 2. Evaluate include "root" (find_in_parent_folders)
    Root->>Vars: 3. Read org.hcl, dev/env.hcl, us-east-1/region.hcl
    Leaf->>Common: 4. Evaluate include "envcommon" (_envcommon/application.hcl)
    Common->>Vars: 5. Read env.hcl, region.hcl, org.hcl + resolve source = ../stacks/application
    TG->>State: 6. Resolve 6 dependency blocks (00-foundation, 10-database, 30-messaging, 20-streaming*, 35-ai-platform*, global/10-switches-dns)
    TG->>Cache: 7. Copy infra/stacks/application -> .terragrunt-cache/
    TG->>Cache: 8. Generate backend.tf, provider.tf (overwrite), versions_override.tf
    TG->>TF: 9. Run terraform init & apply with merged inputs as TF_VAR_*
    TF->>State: 10. Acquire .tflock, load modules/acm-certificate + modules/ecs-application, apply, write state, release .tflock
```

#### Exact Step-by-Step File Processing Order

1. **File #1 (Entrypoint): `infra/live/dev/us-east-1/40-application/terragrunt.hcl`**
   Every leaf file is intentionally minimal (8 lines):
   ```hcl
   include "root" {
     path = find_in_parent_folders("root.hcl")
   }

   include "envcommon" {
     path   = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/application.hcl"
     expose = true
   }
   ```
   Terragrunt always starts by parsing this leaf file.

2. **File #2: `infra/live/root.hcl`** (discovered by walking parent folders upward)
   Immediately reads three configuration files in order:
   - **File #3: `infra/live/org.hcl`** — Project-wide constants (`org = "acme"`, `app_short = "app1"`, `primary_region = "us-east-1"`, `standby_region = "us-west-2"`, `services = [...]`).
   - **File #4: `infra/live/dev/env.hcl`** — Environment-specific account ID (`AWS_ACCOUNT_ID_DEV`), VPC CIDRs, Aurora ACU limits, ECS desired counts, feature flags (`enable_streaming`, `enable_ai_platform`, etc.), and monthly budget.
   - **File #5: `infra/live/dev/us-east-1/region.hcl`** — Region identity (`region = "us-east-1"`, `region_short = "use1"`, `region_role = "primary"`, `peer_region = "us-west-2"`).

   From those 3 files + the relative directory path (`dev/us-east-1/40-application`), `root.hcl` dynamically computes:
   - `owner_team` = `"booking"` (via regex on `stack_path`)
   - `state_key` = `"us-east-1/40-application/terraform.tfstate"`
   - `state_bucket` = `"acme-app1-dev-tfstate-<account_id>"` (always in `us-west-2`)
   - `name_prefix` = `"acme-app1-dev-use1"`
   - `ssm_prefix` = `"/acme/app1/dev/us-east-1"`
   - `inputs = { ... }` (18 standard inputs automatically available to every stack)

3. **File #6: `infra/live/_envcommon/application.hcl`** (loaded via `include "envcommon"`)
   - Sets `terraform { source = ".../../stacks/application" }`.
   - Declares all upstream `dependency` blocks (`foundation`, `database`, `messaging`, `streaming`, `ai_platform`, `switches_dns`).
   - Evaluates feature-flag gating: for optional stacks like `streaming` and `ai_platform`, `skip_outputs = !local.env_vars.locals.enable_streaming` tells Terragrunt **not to read upstream state** when that suite is turned off in `dev/env.hcl`, returning `mock_outputs = { service_wiring = {} }` instead!
   - Merges stack-specific `inputs` on top of `root.hcl`'s common `inputs`.

4. **Upstream State Reads (Dependencies):**
   - For each active `dependency` block, Terragrunt reads the upstream stack's remote state file in `us-west-2` S3 (or uses `mock_outputs` during `init`/`validate`/`plan` if the upstream stack hasn't been applied yet).

5. **Code Staging & File Generation into `.terragrunt-cache/`:**
   - Terragrunt copies `infra/stacks/application/` into a local `.terragrunt-cache/` working folder.
   - Terragrunt **generates 3 files** inside that cache folder:
     - **`backend.tf`** — Configures `backend "s3"` pointing to `us-west-2` with `encrypt = true` and `use_lockfile = true`.
     - **`provider.tf`** — Overwrites the stack's minimal standalone `provider.tf` with the full 3-provider config (`default`, `alias = "primary"`, `alias = "standby"`), each enforcing `allowed_account_ids` and the 6 mandatory `default_tags`.
     - **`versions_override.tf`** — Pins `required_version = ">= 1.11.0"`.

6. **Terraform Execution (`infra/stacks/application/*.tf` → `infra/modules/*/*.tf`):**
   - Terragrunt exports merged `inputs` as `TF_VAR_*` environment variables and invokes `terraform init` followed by `terraform apply`.
   - Terraform reads **all `.tf` files** in the staged stack (`versions.tf`, `versions_override.tf`, `backend.tf`, `provider.tf`, `variables.tf`, `main.tf`, `outputs.tf`).
   - `infra/stacks/application/main.tf` instantiates child modules `../../modules/acm-certificate` and `../../modules/ecs-application`.
   - Terraform acquires the native S3 lockfile (`us-east-1/40-application/terraform.tfstate.tflock`), creates/updates AWS resources in topological order, publishes `application` NLB/ALB endpoints to SSM Parameter Store, writes the new state file to S3, and releases the lockfile.

---

## 4. Exact Environment Stack Creation Order (Waves 0–12)

Because every layer is decoupled into an acyclic DAG, an entire environment (all 25 stacks in `dev`/`test`/`qa`/`stage`, or 24 in `prod`) is brought up in **12 deterministic waves**. Stacks inside the same wave have no mutual dependencies and can be applied in parallel.

| Wave | Live Stack Directory (`infra/live/<env>/...`) | Backing Stack (`infra/stacks/`) | Modules Called | S3 State Key (in `us-west-2`) | Depends On | Owner Team |
| --- | --- | --- | --- | --- | --- | --- |
| **0** | *(Bootstrap)* `infra/bootstrap/<env>` | *(standalone)* | `account-bootstrap` | *(local / bootstrap)* | None (AWS account only) | Platform + SRE |
| **1a** | `us-east-1/00-foundation` | `foundation` | `network`, `kms-mrk`, `ecr-replication`, `dns-probe` | `us-east-1/00-foundation/terraform.tfstate` | Wave 0 | Platform |
| **1b** | `us-west-2/00-foundation` | `foundation` | `network`, `kms-mrk` (replica), `ecr-replication`, `dns-probe` | `us-west-2/00-foundation/terraform.tfstate` | Wave 1a (MRK primary ARN) | Platform |
| **2** | `global/00-peering-iam` | `global-peering-iam` | `vpc-peering`, `budget` | `global/00-peering-iam/terraform.tfstate` | Wave 1a, 1b | Platform |
| **2** | `global/10-switches-dns` *(pass 1: `enable_application_dns = false`)* | `global-switches-dns` | `switch-store`, `r53-switch-check`, `r53-failover-record`, `application-dns` | `global/10-switches-dns/terraform.tfstate` | Wave 1a, 1b | Platform |
| **2** | `global/15-documents-crr` | `global-documents-crr` | `s3-crr` | `global/15-documents-crr/terraform.tfstate` | Wave 1a, 1b | Data |
| **2** | `global/25-switch-guard` | `global-switch-guard` | `switch-guard` (×2) | `global/25-switch-guard/terraform.tfstate` | Wave 1a, 1b, `10-switches-dns` | SRE |
| **3** | `temporal/namespace` *(optional)* | `temporal-namespace` | *(temporalcloud resources)* | `temporal/namespace/terraform.tfstate` | Wave 0 | Booking |
| **4a** | `us-east-1/10-database` | `database` | `aurora-global` (primary), `secrets-replica` | `us-east-1/10-database/terraform.tfstate` | Wave 1a | Data |
| **4b** | `us-west-2/10-database` | `database` | `aurora-global` (secondary + write fwd) | `us-west-2/10-database/terraform.tfstate` | Wave 1b, 4a (`global_cluster_id`) | Data |
| **5** | `us-east-1/20-streaming` & `us-west-2/20-streaming` *(optional)* | `streaming` | `msk-cluster`, `msk-replicator`, `opensearch-domain`, `elasticache-global` | `<reg>/20-streaming/terraform.tfstate` | Wave 1, (`usw2` joins `use1` global cache & MSK) | Data |
| **5** | `us-east-1/30-messaging` & `us-west-2/30-messaging` | `messaging` | `app-messaging` | `<reg>/30-messaging/terraform.tfstate` | Wave 1, `global/15-documents-crr` | Booking |
| **5** | `us-east-1/35-ai-platform` & `us-west-2/35-ai-platform` *(optional)* | `ai-platform` | `ai-region` | `<reg>/35-ai-platform/terraform.tfstate` | Wave 1 (uses pre-created `/svc-api` log group!) | AI & CX |
| **6** | `us-east-1/25-data-lake` & `us-west-2/25-data-lake` *(optional)* | `data-lake` | `flink-lake`, `glue-lake-etl` | `<reg>/25-data-lake/terraform.tfstate` | Wave 1, Wave 5 (`20-streaming`) | Data |
| **7** | `us-east-1/40-application` & `us-west-2/40-application` | `application` | `acm-certificate`, `ecs-application` | `<reg>/40-application/terraform.tfstate` | Wave 1, 2 (`10-switches-dns`), 4, 5 | Booking |
| **8** | `us-east-1/45-booking-agent` & `us-west-2/45-booking-agent` *(optional)* | `booking-agent` | `booking-agent` | `<reg>/45-booking-agent/terraform.tfstate` | Wave 1, 5 (`35-ai-platform`), 7 | AI & CX |
| **9** | **Second pass:** `us-east-1/20-streaming` & `us-east-1/35-ai-platform` | `streaming`, `ai-platform` | *(SSM peer discovery)* | *(updates existing state)* | Wave 5 (`us-west-2` SSM published) | Data / AI |
| **10** | **Second pass:** `global/10-switches-dns` *(`enable_application_dns = true`)* | `global-switches-dns` | `application-dns` (reads ALB/NLB from SSM) | `global/10-switches-dns/terraform.tfstate` | Wave 7 (SSM `/application/*` published) | Platform |
| **11** | `us-east-1/50-fis-drills` *(off in `prod`)* | `fis-drills` | `fis-drill` | `us-east-1/50-fis-drills/terraform.tfstate` | Wave 1a, 4a, 5 (`30-messaging`), 7 | SRE |
| **11** | `us-west-2/50-failover` | `failover` | `runbook-lambda`, `failover-detection` | `us-west-2/50-failover/terraform.tfstate` | Wave 1b, 2 (`10-switches-dns`), 4b, 5, 7 | SRE |
| **11** | `us-west-2/55-dashboard` | `dashboard` | *(CW dashboard)* | `us-west-2/55-dashboard/terraform.tfstate` | Wave 11 (`50-failover`) | SRE |
| **11** | `us-west-2/60-drill-readiness` *(optional)* | `drill-readiness` | `mwaa-drill-readiness` | `us-west-2/60-drill-readiness/terraform.tfstate` | Wave 1b, 2 (`10-switches-dns`) | SRE |
| **12** | `us-east-2/loadgen` *(absent in `prod`)* | `loadgen` | `network`, `dns-probe`, k6 ECS | `us-east-2/loadgen/terraform.tfstate` | Wave 10 | Platform |

### Teardown Order
Destroy runs in **exact reverse order (Wave 12 → Wave 1)**, first setting `enable_application_dns = false` in `global/10-switches-dns` before destroying `40-application`, and destroying `us-west-2/10-database` (secondary) before `us-east-1/10-database` (primary global cluster). In `stage`/`prod`, `aurora_deletion_protection = true` blocks accidental DB destruction until explicitly disabled.

---

## 5. How Circular Dependencies Were Eliminated (DAG Patterns)

Multi-Region Terraform architectures commonly hit four classic dependency cycles. Below is how each cycle was explicitly broken in this codebase:

### Cycle 1: `40-application` ↔ `global/10-switches-dns`
- **The Problem:** `40-application` needs Hosted Zone IDs (for ACM TLS validation) and Switch Bucket names from `global/10-switches-dns`. Conversely, `global/10-switches-dns` needs ALB/NLB DNS names and Hosted Zone IDs from `40-application` to create Route 53 failover Alias records!
- **The Solution (Two-Phase Apply + SSM Read):**
  1. Wave 2 applies `global/10-switches-dns` with `enable_application_dns = false` (creates Hosted Zones, Switch Buckets, and Phase 2 probes).
  2. Wave 7 applies `40-application` in both Regions; `infra/stacks/application` publishes its ALB/NLB DNS names and zone IDs to SSM under `/<org>/<app_short>/<env>/<region>/application/*`.
  3. Wave 10 re-applies `global/10-switches-dns` with `enable_application_dns = true`, reading those ALB/NLB endpoints from SSM — **with zero Terragrunt `dependency` block pointing back to `40-application`** (see comment in `infra/live/_envcommon/global-switches-dns.hcl`).

### Cycle 2: `35-ai-platform` ↔ `40-application` (CloudWatch Log Group)
- **The Problem:** `35-ai-platform` must attach a `bedrock_errors` log metric filter to `/svc-api`, while `40-application` needs `35-ai-platform`'s Bedrock IAM policy and Guardrail/KB IDs.
- **The Solution (Pre-Creation in `00-foundation`):** `infra/stacks/foundation` pre-creates the CloudWatch Log Groups for all 6 microservices (`/<org>/<app_short>/<env>/<service>`). Both `35-ai-platform` (Wave 5) and `40-application` (Wave 7) depend strictly downward on `00-foundation` (Wave 1).

### Cycle 3: `40-application` ↔ Optional Capability Stacks (`20-streaming`, `35-ai-platform`)
- **The Problem:** In `dev` and `test`, `enable_streaming = false` and `enable_ai_platform = false`, meaning those stacks are never applied and have no remote state files. A hard Terragrunt `dependency` would fail `terragrunt apply` on `40-application`.
- **The Solution (`skip_outputs` + Capability Wiring Contract):**
  - Each capability stack outputs a uniform `service_wiring` map (`env_vars`, `secret_arns`, `managed_policy_arns` per service) AND writes it to SSM `/<org>/<app_short>/<env>/<region>/service-wiring/<capability>/<service>`.
  - In `_envcommon/application.hcl`, optional dependencies set `skip_outputs = !local.env_vars.locals.enable_streaming` and `mock_outputs = { service_wiring = {} }`, so `40-application` cleanly attaches only the enabled capabilities' policies without ever needing a monolithic merge file.

### Cycle 4: Symmetric Cross-Region Peer Discovery (`us-east-1` ↔ `us-west-2`)
- **The Problem:** `us-east-1/20-streaming` needs `us-west-2`'s MSK bootstrap (for reverse replication readiness), and `us-east-1/35-ai-platform` needs `us-west-2`'s AgentCore Memory ID (for short-term memory dual-write) — and vice versa.
- **The Solution (SSM Peer Lookup + Wave 9 Second Pass):** Each Region writes its own metadata to its own Region's SSM Parameter Store and reads the peer Region via `data.aws_ssm_parameters_by_path` (gracefully returning `null` if the peer hasn't run yet). On initial bring-up: apply `us-east-1` (Wave 5) → apply `us-west-2` (Wave 5) → re-apply `us-east-1` (Wave 9) so `us-east-1` picks up `us-west-2`'s published SSM values.

---

## 6. Provider Generation, Multi-Region Aliases & State Locking

### Why Stacks Have a `provider.tf` That Terragrunt Overwrites
You will notice two `provider.tf` definitions:
1. Inside `infra/stacks/<stack>/provider.tf` (checked into Git) — a minimal declaration (`provider "aws" { region = var.region }`, plus `primary`/`standby` aliases on `global-*` stacks). This allows **standalone `terraform init -backend=false && terraform validate`** in CI and `make validate` without needing Terragrunt.
2. Inside `infra/live/root.hcl` (`generate "provider" { path = "provider.tf", if_exists = "overwrite_terragrunt" }`) — when Terragrunt stages the stack into `.terragrunt-cache/`, it overwrites `provider.tf` with the production provider block containing:
   - `allowed_account_ids` (blocks applying `dev` into `prod`)
   - All 6 mandatory `default_tags` (`project`, `app`, `env`, `team`, `region-role`, `managed-by`)
   - Explicit `primary` (`us-east-1`) and `standby` (`us-west-2`) aliased providers for cross-Region stacks (`global-peering-iam`, `global-switches-dns`, `global-documents-crr`, `global-switch-guard`).

### Why `s3-crr` and `vpc-peering` Declare `configuration_aliases`
Multi-Region child modules (`infra/modules/s3-crr` and `infra/modules/vpc-peering`) must operate in both `us-east-1` and `us-west-2` simultaneously. In Terraform, child modules must never declare `provider` blocks directly; instead they declare:
```hcl
required_providers {
  aws = {
    source                = "hashicorp/aws"
    version               = ">= 5.80.0, < 6.0.0"
    configuration_aliases = [aws.primary, aws.standby]
  }
}
```
The calling global stacks pass `providers = { aws.primary = aws.primary, aws.standby = aws.standby }`.

### Dual Remote State Backends (`s3-native` Default & `hcp-terraform` Optional)
`infra/live/org.hcl` and `infra/live/root.hcl` support **both** remote state backends out of the box via a single toggle (`IAC_STATE_BACKEND`, defaulting to `"s3-native"`):

| Mode | Trigger | Generated `backend.tf` | Bootstrap Needed |
| --- | --- | --- | --- |
| **`s3-native` *(default)*** | `IAC_STATE_BACKEND=s3-native` (or unset) | `backend "s3"` in **`us-west-2`** with `encrypt = true` and `use_lockfile = true` (zero DynamoDB dependency; zero external SaaS dependency during `us-east-1` outages) | `make bootstrap-apply ENV=dev` (creates `us-west-2` state bucket + KMS + 10 OIDC roles) |
| **`hcp-terraform` *(optional)*** | `IAC_STATE_BACKEND=hcp-terraform` + `HCP_ORGANIZATION=<org>` + `TF_TOKEN_app_terraform_io` | `cloud { organization = ... workspaces { name = "<org>-<app_short>-<env>-<region>-<layer>" } }` | `make bootstrap-apply ENV=dev IAC_STATE_BACKEND=hcp-terraform` (skips S3 state bucket, creates 10 OIDC roles) **+** `make hcp-bootstrap-apply ENV=dev HCP_ORGANIZATION=<org>` (`infra/bootstrap/hcp-workspaces/`, creates HCP Project + 26 non-prod / 25 prod workspaces in `local` execution mode) |

```bash
# Default (s3-native in us-west-2 with native S3 lockfile):
make tg-plan  ENV=dev STACK=us-east-1/00-foundation
make tg-apply ENV=dev STACK=us-east-1/00-foundation

# Optional (HCP Terraform workspaces with Terragrunt + GitHub/local execution):
export TF_TOKEN_app_terraform_io="<your-hcp-token>"
make hcp-bootstrap-apply ENV=dev HCP_ORGANIZATION=my-org
make tg-plan  ENV=dev STACK=us-east-1/00-foundation IAC_STATE_BACKEND=hcp-terraform HCP_ORGANIZATION=my-org
make tg-apply ENV=dev STACK=us-east-1/00-foundation IAC_STATE_BACKEND=hcp-terraform HCP_ORGANIZATION=my-org
```

---

## 7. Environment Differences (`dev`, `test`, `qa`, `stage`, `prod`)

Switching environments requires **zero code duplication** — only changing `ENV=<env>` in `Makefile` or the directory under `infra/live/<env>/`:

- **File difference:** Every environment shares the exact same `root.hcl`, `org.hcl`, `_envcommon/*.hcl`, `infra/stacks/*`, and `infra/modules/*`. Only `<env>/env.hcl` changes!
- **Structural guardrail in `prod`:** `infra/live/prod/` intentionally **omits the entire `us-east-2/` directory** (`loadgen` cannot even be accidentally planned in `prod`), sets `enable_fis_drills = false`, `aurora_deletion_protection = true`, `operator_mfa_required = true`, `stripe_allow_live_keys = true`, and upgrades `network` from single-NAT to multi-AZ NAT (`single_nat_gateway = false`).
- **Automated enforcement:** `tests/unit/test_governance_and_scaffold.py` verifies every PR keeps non-overlapping VPC CIDRs across all 5 accounts, zero real AWS account IDs in `env.hcl`/`bootstrap`, native lockfile enabled, and no `prod/us-east-2/loadgen` directory.

---

## 8. Local Validation, Testing & CI/CD Execution Model

### Local Verification Commands (`Makefile`)
| Target | What It Runs | AWS Credentials Needed? |
| --- | --- | --- |
| `make fmt-check` | `terraform fmt -check -recursive infra/` | No |
| `make validate` | `terraform init -backend=false && terraform validate` across all **51** Terraform directories (`bootstrap`, `modules`, `stacks`), automatically skipping standalone runs on `configuration_aliases` child modules (`s3-crr`, `vpc-peering`) which are validated via their calling stacks & `test-tf` | No (network for provider registry or `TF_PLUGIN_CACHE_DIR`) |
| `make test-tf` | `terraform test` across all **31** modules/stacks with `tests/*.tftest.hcl` using `mock_provider "aws"` (and `mock_provider "temporalcloud"`) | No |
| `make tg-plan ENV=dev STACK=us-east-1/00-foundation` | Plans a single live stack against the target AWS account | Yes (OIDC or AWS CLI session) |
| `make tg-apply ENV=dev STACK=us-east-1/00-foundation` | Applies a single live stack | Yes |

### How `.tftest.hcl` Works Offline
Every module under `infra/modules/<mod>/tests/*.tftest.hcl` (plus `account-bootstrap` and `temporal-namespace`) declares `mock_provider "aws"` with deterministic `mock_data` overrides (e.g., `account_id = "111122223333"`) and runs `command = plan` assertions against critical architectural invariants:
- `r53_failover_record.tftest.hcl` asserts `evaluate_target_health == false`.
- `r53_switch_check.tftest.hcl` asserts `invert_healthcheck == true` and `search_string == "STATE=OFF"`.
- `runbook_lambda.tftest.hcl` asserts `arm64`, `python3.13`, and static-stability IAM explicit `Deny`.
- `mwaa_drill_readiness.tftest.hcl` asserts Airflow `2.10.x` and strictly read-only switch access.
- `account_bootstrap.tftest.hcl` asserts `prod` rejects `state_force_destroy = true`.

### CI/CD Execution Flow (`.github/workflows/`)
1. **On Pull Request (`pr-ci.yml`):** Path filters detect which modules/stacks changed, run `fmt`, `validate`, `tflint`, `terraform test`, and assume the owning team's read-only `ci-<team>-plan` OIDC role to post a `terragrunt plan` diff against `dev`.
2. **On Promotion (`build-and-promote.yml`):** Promotes immutable artifacts `dev → test → qa → stage → prod`; assumes `ci-<team>-apply` per account; enforces GitHub Environment approvals from `CODEOWNERS` + `@acme/sre-resiliency` in `stage`/`prod`; emits `tools/deploy-mark.sh` in `us-west-2` before `us-east-1/40-application` rollouts.
3. **Nightly (`drift-detection.yml`):** Runs `terragrunt plan -detailed-exitcode` per environment using read-only plan roles and alerts SRE on drift.
