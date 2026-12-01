# Cost Model & FinOps Guardrails

This document details the monthly AWS cost model across all five environments (`dev`, `test`, `qa`, `stage`, `prod`), explains how warm-standby architecture minimizes idle standby spend, and documents the automated AWS Budgets guardrails built into every account.

---

## 1. Per-Environment Monthly Budgets (`infra/modules/budget`)

Every environment provisions an AWS Budgets monthly cost ceiling (`infra/live/<env>/env.hcl`) that sends alerts at **80% actual** and **100% forecasted** spend to the environment's SNS/email alert address:

| Environment | Monthly Budget Ceiling | Enabled Suites | Aurora ACU (Each Region) | ECS Tasks (Pri / Stb × 6 svcs) | NAT Gateways / Region | Log Retention |
| --- | --- | --- | --- | --- | --- | --- |
| **`dev`** | **`$200`** | Core (VPC, Aurora, ECS, DNS, Messaging, Failover) | `0.5–2` | `6 / 6` | 1 (Single-NAT) | 3 days |
| **`test`** | **`$400`** | Core + FIS Drills + Ephemeral Loadgen | `0.5–2` | `12 / 6` | 1 (Single-NAT) | 7 days |
| **`qa`** | **`$800`** | Core + Streaming + Data Lake + AI + Temporal + MWAA | `0.5–4` | `12 / 6` | 1 (Single-NAT) | 14 days |
| **`stage`** | **`$1,500`** | Full Prod-Parity Suite + FIS Drills + Loadgen | `1–8` | `12 / 6` | 1 (Single-NAT) | 30 days |
| **`prod`** | **`$5,000`** | Full Suite (No FIS Drills, No Loadgen) | `2–32` | `24 / 12` | 2 (Multi-AZ NAT) | 90 days |

> **Cost estimates below** use standard `us-east-1` / `us-west-2` on-demand rates (730 hours/month) as planning approximations. Actual invoices vary with booking volume, AI token usage, cross-Region replication traffic, and Reserved Instance / Savings Plan commitments.

---

## 2. Estimated Monthly Cost Breakdown by Capability

### 2.1 Core Always-On Multi-Region Platform (Both Regions)

| Component | Sizing / Architecture | `dev` Est./mo | `stage` Est./mo | `prod` Est./mo |
| --- | --- | --- | --- | --- |
| **Networking (NAT GW + VPC Endpoints)** | 1 NAT/Region non-prod; 2 NAT/Region prod + S3/SSM/ECR/Logs/Secrets endpoints | `~$75` | `~$95` | `~$195` |
| **Aurora PostgreSQL Global Database** | Serverless v2 (`0.5` ACU idle in `dev` → `2+` ACU in `prod`) + RDS Proxy × 2 Regions | `~$115` | `~$240` | `~$720` |
| **ECS Fargate ARM64 (6 Microservices)** | Graviton2 ARM64 (`0.25–0.5 vCPU`, `0.5–1 GB`); standby held at minimal warm count | `~$55` | `~$135` | `~$360` |
| **ALB + Internal NLB** | 1 Public ALB + 1 Private NLB per Region | `~$65` | `~$75` | `~$110` |
| **Route 53 + S3 Switch Buckets + KMS MRK** | Public/Private zones, 12+ health checks, 2 MRKs + replicas, S3 CRR | `~$18` | `~$22` | `~$30` |
| **Synthetics Canaries + Runbook/Guard/Notices Lambdas** | S1, S2, Self-Canary (us-west-2) + ARM64 Python 3.13 Lambdas + CW Dashboard | `~$25` | `~$35` | `~$50` |
| **Core Subtotal** | | **`~$353`*** | **`~$602`** | **`~$1,465`** |

*\*In `dev`, developers typically tear down `10-database` / `40-application` outside active test windows or scale Aurora to `0.5` ACU during work hours only to stay comfortably under the `$200/mo` budget.*

### 2.2 Optional Enterprise Capabilities (`enable_*` Toggles)

Disabled by default in `dev` and `test`; enabled in `qa`, `stage`, and `prod`:

| Capability Stack | Feature Toggle | Key Cost Drivers (2 Regions) | `qa`/`stage` Est./mo | `prod` Est./mo |
| --- | --- | --- | --- | --- |
| **Streaming, Search & Cache (`20-streaming`)** | `enable_streaming` | MSK (`kafka.t3.small` / `m7g.large`), MSK Replicator, OpenSearch (`t3.small` / `r7g.large`), ElastiCache Global Datastore (`cache.r7g.large`) | `~$420` | `~$1,450` |
| **Data Lake & ETL (`25-data-lake`)** | `enable_data_lake` | Managed Flink 1.20 (**active in `use1` only**; standby **stopped** except weekly 15-min `lake_catchup.py`), Glue 5.0 nightly 3-day `MERGE INTO` (~5 min/day), S3 Iceberg + Athena | `~$95` | `~$260` |
| **AI Concierge & Booking Agent (`35-ai-platform`, `45-booking-agent`)** | `enable_ai_platform`, `enable_booking_agent` | Bedrock Nova Micro pay-per-token, Guardrails, S3 Vectors KB, AgentCore Runtime/Memory, Kinesis LTM stream, Amazon Connect + Lex V2 | `~$85` | `~$380` |
| **Temporal Cloud (`temporal/namespace`)** | `enable_temporal` | Multi-Region Temporal Cloud namespace + action volume (billed externally by Temporal) | `~$100` | `~$350` |
| **Nightly Drill Readiness (`60-drill-readiness`)** | `enable_mwaa` | Single `mw1.small` MWAA Airflow 2.10 environment in `us-west-2` only | `~$255` | `~$255` |
| **FIS Drills & `us-east-2` Loadgen** | `enable_fis_drills`, `enable_loadgen` | FIS per-action-minute (drills only); ephemeral k6 Fargate task in `us-east-2` (**disabled & absent in `prod`**) | `~$15` | `$0` |
| **Optional Suites Subtotal** | | | **`~$970`** | **`~$2,695`** |
| **Total Estimated Monthly Run-Rate** | | | **`~$1,572` (stage)** | **`~$4,160` (prod)** |

---

## 3. Built-In Warm-Standby Cost Optimizations

1. **ARM64 Graviton Everywhere:** All 6 Spring Boot ECS services, the AgentCore booking agent, and all 6 Python 3.13 Lambda functions run on `arm64` (~20% lower compute cost + better price-performance than x86_64).
2. **Stopped Standby Data Lake + Weekly Catch-Up:** Standby Managed Flink (`us-west-2`) is provisioned **stopped** (`$0` KPU-hours while idle) and caught up weekly via `tools/lake_catchup.py` before 7-day MSK retention expires; standby Glue `SCHEDULED` trigger is provisioned **paused** until failover starts it.
3. **Minimal Warm Standby Compute:** Standby ECS tasks run at `1` task/service in `dev`/`test`/`qa`/`stage` and `2` in `prod`, scaling up to full active capacity automatically during failover Step 4 (`warm_up`) and cooling down in failback Step 13 (`cool_down`).
4. **Aurora Serverless v2 Elastic Scaling:** Standby Aurora secondary idles at `aurora_min_acu` (`0.5`–`2` ACU) while continuously replicating, scaling up transparently on promotion without pre-provisioning peak writer capacity.
5. **Single-NAT in Non-Prod:** `infra/modules/network` provisions 1 NAT Gateway per Region in non-prod (`single_nat_gateway = true`) and 2 multi-AZ NAT Gateways per Region only in `prod`.
6. **Zero EventBridge / Zero Step Functions / Zero Global Accelerator / Zero Route 53 ARC:** Avoids per-state-transition Step Functions fees, Global Accelerator fixed hourly + DT-premium fees, and Route 53 ARC cluster fees (`~$365/mo` saved per environment).
7. **Granular Feature Toggles:** `dev` and `test` disable `streaming`, `data_lake`, `ai_platform`, `booking_agent`, `temporal`, and `mwaa` by default — turn on individual suites per branch/account only when needed.

---

## 4. Non-Prod FinOps Best Practices

- **Tear down ephemeral stacks when idle:** Reverse the 12-step Terragrunt order (`45-booking-agent` → `40-application` → `25-data-lake` → `20-streaming` → `10-database`) in `dev`/`test` accounts outside working hours or chaos-drill sprints.
- **Keep `us-east-2/loadgen` scaled to 0 tasks** between k6 test runs (and never provision `loadgen` in `prod`).
- **Right-size `qa` MWAA:** If nightly readiness in `qa` is run via GitHub Actions cron instead of MWAA, setting `enable_mwaa = false` saves `~$255/mo` immediately.
- **Apply Compute Savings Plans (1-year or 3-year) in `prod`:** Covers ECS Fargate ARM64 and Lambda across both `us-east-1` and `us-west-2` (Region-flexible) for an additional 20–30% savings without reducing failover agility.
