# Detailed System Design Document — Multi-Region Failover & Failback Platform

**Status:** Implemented & Verified  
**Scope:** Full-Repository Technical Design (`infra/`, `services/`, `lambdas/`, `runbooks/`, `canaries/`, `flink/`, `glue/`, `ai/`, `agents/`, `airflow/`, `loadgen/`, `tools/`, `tests/`, `.github/`)  
**Target AWS Regions:** `us-east-1` (Active Primary), `us-west-2` (Warm Standby & Statically Stable Control Plane), `us-east-2` (Non-Prod External Load Generator & Third DNS Vantage Point)

---

## Table of Contents

1. [Executive Summary & Design Philosophy](#1-executive-summary--design-philosophy)
2. [Multi-Account Governance, Team Ownership & Contracts](#2-multi-account-governance-team-ownership--contracts)
3. [Composable Infrastructure Architecture (`infra/`)](#3-composable-infrastructure-architecture-infra)
4. [Traffic Steering & Zero-Write DNS Failover](#4-traffic-steering--zero-write-dns-failover)
5. [Core Microservices & Database Resilience (`services/`)](#5-core-microservices--database-resilience-services)
6. [Messaging, Streaming, Search, Cache & Data Lake](#6-messaging-streaming-search-cache--data-lake)
7. [Temporal Cloud Durable Workflows](#7-temporal-cloud-durable-workflows)
8. [AI Concierge, Booking Agent & Amazon Connect](#8-ai-concierge-booking-agent--amazon-connect)
9. [Failover Detection, Statically Stable Runbook Engine & Nightly Readiness](#9-failover-detection-statically-stable-runbook-engine--nightly-readiness)
10. [CI/CD Pipelines, Testing Pyramid & Chaos Verification Suite](#10-cicd-pipelines-testing-pyramid--chaos-verification-suite)
11. [Security Architecture, Failure Modes & Design Trade-Offs](#11-security-architecture-failure-modes--design-trade-offs)

---

## 1. Executive Summary & Design Philosophy

### 1.1 Problem Statement
Traditional multi-Region disaster recovery designs fail during real primary-Region (`us-east-1`) outages for three recurring reasons:
1. **Control-plane coupling:** Failover scripts attempt to call Route 53 (hosted in `us-east-1`), IAM/STS global endpoints (`us-east-1`), or primary-Region APIs that are degraded during the outage.
2. **Data inconsistency under load:** Concurrent requests during cutover cause duplicate bookings, double credit-card captures, dropped notifications, or stuck workflow records.
3. **Organizational bottlenecks:** Monolithic Terraform state files create merge conflicts and cross-team blast radius across Platform, Data, Booking, AI, and SRE teams.

This repository implements an end-to-end **hotel-booking platform** across 6 Java 21 Spring Boot 3.5 microservices (`svc-api`, `svc-availability`, `svc-quote`, `svc-tax`, `svc-booking`, `svc-worker`) designed to survive total `us-east-1` loss via **unattended automatic failover to `us-west-2`** with **zero duplicate bookings**, **zero double charges**, and **zero-data-loss human-gated failback**.

### 1.2 Seven Non-Negotiable Architectural Invariants

| # | Invariant | Concrete Enforcement in This Repository |
| --- | --- | --- |
| **1** | **Route 53 Failover Records + Inverted S3 Switch Health Checks Only** | `infra/modules/r53-switch-check`, `r53-failover-record`, `application-dns`, `switch-store`. `evaluate_target_health = false`. Zero ARC, Global Accelerator, CloudFront failover, weighted, latency, or geo routing. |
| **2** | **Three-Layer Static Stability** | (a) `lambdas/runbook/aws.py` (`StandbyAwsFactory`), (b) IAM explicit `Deny` in `infra/modules/runbook-lambda/main.tf` and `runbooks/*.sh` session policies, (c) `tools/runbook_lint.py` rules `SS001`–`SS006`. |
| **3** | **Zero EventBridge & Zero Step Functions** | CW Composite Alarm invokes `<prefix>-failover` Lambda directly; Glue uses native `SCHEDULED` trigger; sagas use Temporal Cloud; nightly readiness uses MWAA Airflow 2.10. Verified by `test_docs_and_milestone8.py` and `SS005`. |
| **4** | **Automatic Region Failover, Human-Gated Failback & Service Failover** | Auto failover is APP-scope only, protected by arming SSM flag, one-way S3 latch (`latch/<app>`), self-canary, 30-min deploy guard, and RPO lag gate. Only `lambdas/runbook/failback.py` may write `STATE=ON` (`SS004`). |
| **5** | **Warm Standby Model** | `us-west-2` runs all 6 ECS services continuously, Aurora secondary with `SESSION` write forwarding, MSK Replicator target, OpenSearch updated by warm `svc-worker`, ElastiCache secondary, notices ESM disabled, Temporal workers connected with `suspendPolling`, Flink stopped (weekly catch-up), Glue trigger paused. |
| **6** | **Zero Duplicates & Zero Double Charges** | `Idempotency-Key` uniqueness, Stripe manual-capture (`capture-<bookingId>`, `refund-<bookingId>`), S3 conditional-put (`If-None-Match: *`) notice ledger, Region-specific Kafka consumer groups, Iceberg v2 upsert on `event_id`, Glue 3-day rolling `MERGE INTO`. |
| **7** | **Target RPO / RTO** | Planned switchover RPO = **0**; Unplanned failover RPO gate ≤ **60 s** (auto waits up to 300 s before accepting loss); RTO measured end-to-end across detection, promotion, DNS propagation, and first sustained booking success. |

---

## 2. Multi-Account Governance, Team Ownership & Contracts

### 2.1 Five-Account Isolation Matrix
Each environment (`dev`, `test`, `qa`, `stage`, `prod`) runs in a dedicated AWS account bootstrapped via `infra/bootstrap/<env>/` (calling `infra/bootstrap/modules/account-bootstrap`) and configured in `infra/live/<env>/env.hcl`. No real AWS account IDs or secrets are ever committed (`AWS_ACCOUNT_ID_<ENV>` defaults to `"000000000000"`).

| Setting | `dev` | `test` | `qa` | `stage` | `prod` |
| --- | --- | --- | --- | --- | --- |
| **Public DNS** | `dev.example.com` | `test.example.com` | `qa.example.com` | `stage.example.com` | `example.com` |
| **Private DNS** | `hotel-booking.dev.internal` | `hotel-booking.test.internal` | `hotel-booking.qa.internal` | `hotel-booking.stage.internal` | `hotel-booking.prod.internal` |
| **VPC `us-east-1`** | `10.10.0.0/16` | `10.20.0.0/16` | `10.30.0.0/16` | `10.40.0.0/16` | `10.50.0.0/16` |
| **VPC `us-west-2`** | `10.11.0.0/16` | `10.21.0.0/16` | `10.31.0.0/16` | `10.41.0.0/16` | `10.51.0.0/16` |
| **VPC `us-east-2`** | `10.12.0.0/16` | `10.22.0.0/16` | `10.32.0.0/16` | `10.42.0.0/16` | *Not deployed* |
| **Aurora ACU** | `0.5–2` | `0.5–2` | `0.5–4` | `1–8` | `2–32` |
| **Aurora Deletion Protection** | `false` | `false` | `false` | `true` | `true` |
| **Aurora Backup Retention** | `1d` | `3d` | `7d` | `14d` | `35d` |
| **ECS Desired (Pri/Stb/Act)** | `1 / 1 / 1` | `2 / 1 / 2` | `2 / 1 / 2` | `2 / 1 / 2` | `4 / 2 / 4` |
| **Optional Suites** | Off | Off | On | On | On |
| **FIS Drills / Loadgen** | On / On | On / On | On / On | On / On | Off / Off |
| **Stripe Live Keys Allowed** | `false` | `false` | `false` | `false` | `true` |
| **Operator MFA Required** | `false` | `false` | `true` | `true` | `true` |
| **Auto-Failover Armed Default** | `false` | `false` | `false` | `true` | `true` |
| **Monthly Budget (USD)** | `$200` | `$400` | `$800` | `$1,500` | `$5,000` |

### 2.2 Naming, Tagging & State Isolation (`infra/live/org.hcl`, `infra/live/root.hcl`)
- **Project defaults (`org.hcl`):** `org = "acme"`, `app = "hotel-booking"`, `app_short = "app1"`, `primary_region = "us-east-1"`, `standby_region = "us-west-2"`, `loadgen_region = "us-east-2"`, `iac_state_backend = "s3-native"` (optional `"hcp-terraform"`).
- **Resource prefix:** `<org>-<app_short>-<env>-<region_short>` (e.g., `acme-app1-dev-use1`).
- **Remote state isolation (`root.hcl`):** Every `<env>/<region>/<service>` directory receives its own state key (`<region>/<service>/terraform.tfstate`) in the **standby-Region (`us-west-2`)** encrypted S3 bucket (`<org>-<app_short>-<env>-tfstate-<account_id>`) using Terraform `>= 1.11` native S3 lockfiles (`use_lockfile = true`, no DynamoDB lock table required).
- **Mandatory `default_tags`:** Generated onto default, `primary`, and `standby` AWS providers: `project`, `app`, `env`, `team`, `region-role`, `managed-by = "terraform"`.
- **Account safety guardrail:** `allowed_account_ids = ["<account_id>"]` prevents accidental cross-account applies.

### 2.3 Multi-Team Ownership & Least-Privilege OIDC Roles
`infra/bootstrap/modules/account-bootstrap/iam_oidc.tf` provisions **10 GitHub Actions OIDC IAM roles per account** (`ci-<team>-plan` and `ci-<team>-apply` for each of 5 teams), matched 1:1 with `.github/CODEOWNERS`:

| Team | GitHub Team | Owned Stacks & Modules | Owned Code | Key IAM Boundary |
| --- | --- | --- | --- | --- |
| **Platform & Network** | `@acme/platform-infra` | `00-foundation`, `global/00-peering-iam`, `global/10-switches-dns`, `us-east-2/loadgen`; 10 modules | `loadgen/` | Owns VPC, KMS, ECR, switches, Route 53, budgets |
| **Data Platform** | `@acme/data-platform` | `10-database`, `20-streaming`, `25-data-lake`, `global/15-documents-crr`; 9 modules | `flink/`, `glue/` | Cannot modify VPC, switches, Route 53, or runbook IAM |
| **Core Booking** | `@acme/booking-services` | `30-messaging`, `40-application`, `temporal/namespace`; 3 modules | `services/`, `lambdas/notices/` | Cannot modify VPC, KMS, switch buckets, Route 53, or runbook IAM |
| **AI & CX** | `@acme/ai-cx` | `35-ai-platform`, `45-booking-agent`; 2 modules | `ai/`, `agents/`, `lambdas/{agent-tools,chat-bridge,memory-replicator}/` | Scoped to Bedrock, AgentCore, Connect, Lex, Kinesis |
| **SRE & Resiliency** | `@acme/sre-resiliency` | `50-fis-drills`, `50-failover`, `55-dashboard`, `60-drill-readiness`, `global/25-switch-guard`; 5 modules | `lambdas/{runbook,switch-guard}/`, `airflow/`, `canaries/`, `runbooks/`, `tests/`, `tools/` | Owns failover automation, detection, FIS drills, and readiness |

### 2.4 SSM Parameter Store Contract Namespace
All cross-stack and cross-Region runtime metadata flows through `/<ORG>/<APP>/<ENV>/<REGION>/<DOMAIN>/<KEY>`:
- **Service wiring contracts:** `/<org>/<app_short>/<env>/<region>/service-wiring/<capability>/<service>` (exports env vars, secret ARNs, and managed IAM policy ARNs for `40-application`).
- **Operational flags:**
  - `/<org>/<app_short>/<env>/<region>/db/write-path` (`proxy` | `cluster`)
  - `/<org>/<app_short>/<env>/<region>/workers/temporal` (`on` | `off`)
  - `/<org>/<app_short>/<env>/<region>/worker/sqs-fallback` (`on` | `off`)
  - `/<org>/<app_short>/<env>/us-west-2/runbook/auto-failover` (`true` | `false`)
  - `/<org>/<app_short>/<env>/us-west-2/kafka/failback-ready` (`true` | `false`)
  - `/<org>/<app_short>/<env>/<region>/faults/bedrock` (`none` | `throttle` | `error` — T7 fault injection)

---

## 3. Composable Infrastructure Architecture (`infra/`)

### 3.1 Four Cycle-Breaking DAG Rules
1. **Decoupled ECS Task Wiring:** Capability stacks (`database`, `streaming`, `messaging`, `ai-platform`) create standalone managed IAM policies and write wiring metadata to outputs + SSM. `40-application` attaches those policy ARNs via Terragrunt `dependency` blocks with `mock_outputs` when optional stacks are disabled.
2. **Pre-Created Log Groups:** `00-foundation` pre-creates `/<org>/<app_short>/<env>/<service>` CloudWatch log groups for all 6 services so `35-ai-platform` can create the `bedrock_errors` metric filter on `/svc-api` **before** `40-application` runs.
3. **Symmetric Peer Discovery:** `20-streaming` and `35-ai-platform` publish local MSK bootstrap / AgentCore Memory IDs to local SSM and read the peer Region's SSM via `data.aws_ssm_parameters_by_path` (returning `null` safely on first pass; populated on second pass of `us-east-1`).
4. **4-Way Global Split:** `global/` is divided into `00-peering-iam`, `10-switches-dns`, `15-documents-crr`, and `25-switch-guard` so teams never contend on a single global state file.

### 3.2 Complete 12-Step Acyclic Dependency Graph

```mermaid
flowchart TD
    L1["1. 00-foundation (use1 -> usw2)"] --> L2["2. global/00-peering-iam, 10-switches-dns (app_dns=false), 15-documents-crr, 25-switch-guard"]
    L2 --> L3["3. temporal/namespace (optional)"]
    L3 --> L4["4. 10-database (use1 primary -> usw2 secondary)"]
    L4 --> L5["5. 20-streaming, 30-messaging, 35-ai-platform (both Regions)"]
    L5 --> L6["6. 25-data-lake (use1 active, usw2 stopped/paused)"]
    L6 --> L7["7. 40-application (use1, usw2)"]
    L7 --> L8["8. 45-booking-agent (use1, usw2)"]
    L8 --> L9["9. Second pass: use1/20-streaming & use1/35-ai-platform (peer discovery)"]
    L9 --> L10["10. global/10-switches-dns (enable_application_dns=true)"]
    L10 --> L11["11. use1/50-fis-drills, usw2/50-failover, usw2/55-dashboard, usw2/60-drill-readiness"]
    L11 --> L12["12. use2/loadgen (non-prod only)"]
```

*(Destroy proceeds in exact reverse order: 12 → 1.)*

### 3.3 Catalog of All 29 Terraform Modules (`infra/modules/`)
Every module is pure Terraform (`>= 1.11.0`, `hashicorp/aws >= 5.80, < 6.0`) and includes unit tests under `tests/*.tftest.hcl`:

| Domain | Module | Responsibility & Key Resources |
| --- | --- | --- |
| **Platform** | `network` | 2-AZ VPC, public/private/isolated subnets, single-NAT (non-prod) or multi-AZ NAT (prod), S3/DynamoDB/SSM/Secrets/ECR/Logs VPC endpoints |
| **Platform** | `kms-mrk` | Primary multi-Region KMS key (`multi_region = true`) and cross-Region replica key |
| **Platform** | `ecr-replication` | Immutable ECR repos (`image_tag_mutability = "IMMUTABLE"`) + cross-Region ECR replication rule (`use1 → usw2`) |
| **Platform** | `dns-probe` | Lightweight ARM64 ECS Fargate DNS vantage-point probe service |
| **Platform** | `vpc-peering` | Cross-Region VPC peering connection, accepter, and symmetric private route-table entries |
| **Platform** | `switch-store` | Cross-Region S3 switch bucket (versioned, HTTPS-only `switch/*` + `sentinel/alive` read policy, seeded APP/service switches & `SENTINEL=OK`) |
| **Platform** | `r53-switch-check` | Inverted `HTTPS_STR_MATCH` (`STATE=OFF`), non-inverted `SENTINEL=OK`, and `CALCULATED` composite health checks |
| **Platform** | `r53-failover-record` | Route 53 `PRIMARY`/`SECONDARY` alias or record pair enforcing `evaluate_target_health = false` |
| **Platform** | `application-dns` | Public & private hosted zones, Phase 2 probes, 6 per-service calculated checks, `travel.<env-domain>` CNAME, and direct per-Region probe records |
| **Platform** | `budget` | Monthly AWS Budgets cost ceiling with 80% actual & 100% forecasted SNS/email alerts |
| **Data** | `aurora-global` | Aurora PostgreSQL Serverless v2 Global Cluster (primary or secondary with `enable_global_write_forwarding = true`), RDS Proxy, per-service Secrets, DB bootstrap Lambda, wiring SSM |
| **Data** | `secrets-replica` | KMS-encrypted Secrets Manager secret with automatic `us-east-1 → us-west-2` replication |
| **Data** | `s3-crr` | Two-way KMS-encrypted S3 Cross-Region Replication for booking documents & S3 notice ledger |
| **Data** | `msk-cluster` | IAM-authenticated (`:9098`), KMS-encrypted MSK cluster + topic `booking.events` wiring |
| **Data** | `msk-replicator` | MSK Replicator configured with `IDENTICAL` topic name preservation (`use1 → usw2` forward, optional reverse for failback) |
| **Data** | `opensearch-domain` | VPC-isolated, KMS-encrypted OpenSearch domain for booking search indexing |
| **Data** | `elasticache-global` | ElastiCache Redis Global Datastore (TLS + KMS encryption, multi-AZ, automatic failover) |
| **Data** | `flink-lake` | Managed Flink 1.20 (`FLINK-1_20`) app + Iceberg S3 bucket + Glue Catalog DB + Athena workgroup (standby created stopped) |
| **Data** | `glue-lake-etl` | Glue 5.0 Spark SQL ETL job (`booking_daily`) + native Glue `SCHEDULED` trigger (active in primary, paused in standby; zero EventBridge) |
| **Booking** | `acm-certificate` | Regional wildcard TLS certificate with Route 53 DNS validation |
| **Booking** | `app-messaging` | SNS `booking-events` topic, SQS `notices` + DLQ queues, ARM64 Python 3.13 `notices` Lambda (ESM enabled in primary, disabled in standby), T6 `notices-queue-age` alarm |
| **Booking** | `ecs-application` | Public ALB, internal NLB, ECS cluster, 6 ARM64 Fargate services with `deployment_circuit_breaker { enable = true, rollback = true }` and capability policy attachments |
| **AI & CX** | `ai-region` | Bedrock Guardrail, S3 Vectors Knowledge Base, AgentCore Memory metadata, Kinesis LTM stream + `memory-replicator` Lambda, Bedrock VPCE, T7 `bedrock_errors` log metric filter & paging alarm |
| **AI & CX** | `booking-agent` | AgentCore Runtime/Gateway metadata, `agent-tools` MCP Lambda, Amazon Connect instance, Lex V2 bot, and `chat-bridge` Lambda with cross-Region fallback |
| **SRE** | `switch-guard` | ARM64 Python 3.13 read-only Lambda wired to S3 `ObjectCreated` notifications on switch buckets |
| **SRE** | `failover-detection` | S1 Journey, S2 Readiness, and Self-Canary Synthetics canaries, S3 heartbeat alarm, deploy-guard alarm, `*-silent` alarms, and 2-of-3 `region-impaired` composite alarm |
| **SRE** | `runbook-lambda` | ARM64 Python 3.13 `<prefix>-failover` & `<prefix>-failback` Lambdas with static-stability explicit-`Deny` IAM policies |
| **SRE** | `fis-drill` | Primary-Region AWS FIS templates: T9+T10 subnet blackhole (`aws:network:disrupt-connectivity`) & T6 notices Lambda API fault (`aws:fis:inject-api-internal-error` on `Roles`) |
| **SRE** | `mwaa-drill-readiness` | Private-only MWAA Airflow 2.10 (`mw1.small`) environment, DAG S3 bucket, and **read-only** switch IAM execution role |

### 3.4 Catalog of All 18 Composable Stacks (`infra/stacks/`)
`foundation`, `database`, `streaming`, `data-lake`, `messaging`, `ai-platform`, `application`, `booking-agent`, `fis-drills`, `failover`, `dashboard`, `drill-readiness`, `global-switches-dns`, `global-peering-iam`, `global-documents-crr`, `global-switch-guard`, `loadgen`, and `temporal-namespace` (using `temporalio/temporalcloud`, tested via `tests/temporal_namespace.tftest.hcl`). Each stack has a matching `_envcommon/<stack>.hcl` include consumed by `infra/live/<env>/<region>/<layer>/terragrunt.hcl`.

---

## 4. Traffic Steering & Zero-Write DNS Failover

### 4.1 Cross-Region Switch Bucket & Payload Format
`infra/modules/switch-store` creates two S3 buckets:
- **`us-west-2` bucket (`<org>-<app_short>-<env>-usw2-switches`):** Holds `us-east-1`'s switches (`switch/app1/us-east-1`, `switch/app1/<svc>/us-east-1`), the failover latch (`latch/app1`), active Kafka region (`active-region/app1`), run lock (`runs/app1/current.json`), audit logs (`runs/app1/<run-id>.json`), and `sentinel/alive` (`SENTINEL=OK`).
- **`us-east-1` bucket (`<org>-<app_short>-<env>-use1-switches`):** Holds `us-west-2`'s switches (`switch/app1/us-west-2`, `switch/app1/<svc>/us-west-2`) and `sentinel/alive`.

Every switch object carries an auditable single-line payload:
```text
STATE=ON;v=1;by=terraform;at=2026-12-01T00:00:00Z;reason=initial-seed
```
On failover, the runbook increments `v=<n+1>` and writes `STATE=OFF;v=<n+1>;by=runbook;at=<iso>;reason=<reason>`.

### 4.2 Inverted Health Check & Calculated Service Routing

```mermaid
sequenceDiagram
    participant Runbook as Failover Runbook (us-west-2)
    participant S3 as S3 Switch Bucket (us-west-2)
    participant R53HC as Route 53 Edge Health Checkers
    participant R53DNS as Route 53 Authoritative DNS
    participant Guard as Switch Guard Lambda (us-west-2)
    participant Client as Client / k6 Loadgen

    Note over R53DNS: Normal state: switch/app1/us-east-1 = STATE=ON<br/>Inverted HTTPS_STR_MATCH("STATE=OFF") = HEALTHY -> PRIMARY (use1)
    Runbook->>S3: s3:PutObject switch/app1/us-east-1 = "STATE=OFF;v=2;..."
    S3-->>Guard: S3 ObjectCreated notification (async)
    Guard->>Guard: Verify peer switch (us-west-2) is STATE=ON (read-only)
    R53HC->>S3: HTTPS GET /switch/app1/us-east-1 (every 10s/30s)
    S3-->>R53HC: 200 OK ("STATE=OFF;v=2;...")
    R53HC->>R53DNS: Inverted check = UNHEALTHY -> Calculated checks fail
    Client->>R53DNS: DNS query travel.<env>.example.com
    R53DNS-->>Client: SECONDARY Alias -> us-west-2 ALB (0 Route 53 API writes!)
```

### 4.3 Fail-Safe & Both-OFF Protection
- **403/404/Timeout Fail-Safe:** Because the switch health check is inverted (`STATE=OFF` = unhealthy), an unreachable bucket never matches `STATE=OFF`, so Route 53 stays pinned to `PRIMARY` rather than oscillating. Simultaneously, the non-inverted `SENTINEL=OK` check turns unhealthy and triggers a paging alarm (`sentinel-unreadable`).
- **Switch Guard (`lambdas/switch-guard/handler.py`):** On any S3 switch write, `switch-guard` reads the local key; if it is `STATE=OFF`, it URL-decodes the scope (`app1` or `app1/<svc>`), reads the peer Region's corresponding switch object, and if both Regions are `STATE=OFF`, publishes a `CRITICAL` SNS page immediately. If the peer Region is unreachable (expected during a real peer outage), it logs gracefully and does not false-page. Its IAM role has **zero** `s3:PutObject` or `route53:*` permissions.

---

## 5. Core Microservices & Database Resilience (`services/`)

### 5.1 Multi-Module Java 21 / Spring Boot 3.5 Layout
`services/pom.xml` builds 8 modules compiled for Java 21 (`<release>21</release>`) and packaged into ARM64 containers via `services/Dockerfile` (`eclipse-temurin:21-jre-alpine`, `--build-arg SERVICE=<svc>`):

| Module | Key Classes | Role & Resilience Semantics |
| --- | --- | --- |
| `common` | `HealthController`, `HotelDtos`, `ActiveRegionResolver`, `TemporalPollingGate` | Shared `/health/ingress` & `/health/ready` probes; S3 `active-region/<app>` 30 s poller (never DNS); Temporal warm-standby `suspendPolling` gate polling SSM `workers/temporal` |
| `common-db` | `DynamicWriteDataSource`, `FailoverPoolEvictor` | Separate read DataSource (local Aurora reader) + dynamic write DataSource switching between RDS Proxy (`proxy`) and local cluster endpoint (`cluster`) every 30 s via SSM `db/write-path`; detects PostgreSQL read-only/failover SQLStates (`25006`, `57P01`, `08006`, `08003`, `08001`) and evicts stale pooled connections without container restarts |
| `svc-api` | `ApiApplication`, `StripePaymentService`, `ConciergeController`, `static/index.html` | Public web UI (`travel.<env-domain>`), live status panel (switches, latch, Aurora writer), Stripe manual-capture `POST /api/payments/intents` (enforces test-key policy unless `STRIPE_ALLOW_LIVE_KEYS=true`), HMAC-SHA256 `POST /api/payments/webhook`, Bedrock concierge `POST /api/concierge/chat` with T7 fault injection |
| `svc-availability` | `AvailabilityApplication` | Room inventory hold/confirm/release (`availability` schema) keyed by `bookingId` for idempotency |
| `svc-quote` | `QuoteApplication` | Room rate quoting (`quote` schema) backed by ElastiCache Global Datastore; silently skips cache writes during secondary read-only state and transparently falls back to Aurora on cache exceptions (T14) |
| `svc-tax` | `TaxApplication` | Deterministic tax pricing (`tax` schema) |
| `svc-booking` | `BookingApplication`, `BookingSagaService`, `TemporalBookingSagaEngine` | Booking saga orchestrator (`booking` schema); 10 s `booking.heartbeat` writer in primary; dual engine (`local` or `temporal`); 15-min stuck-`PENDING` & 30-min abandoned-auth sweeps; publishes `BookingConfirmed` to active Region's MSK & SNS |
| `svc-worker` | `WorkerApplication`, `TemporalFollowupWorker` | Region-specific Kafka consumer (`svc-worker-<region>`) indexing idempotently by `bookingId` into local OpenSearch; gated Temporal follow-up worker (`mr-followups`); gated SQS fallback consumer (`worker/sqs-fallback`) sharing S3 conditional-put notice ledger with `notices` Lambda (T6) |

### 5.2 Booking Saga & Payment Integrity Flow
1. **Prepare:** Validate quote (`svc-quote`), compute tax (`svc-tax`), verify Stripe `PaymentIntent` is in `requires_capture` (rejecting declined cards before inserting any booking), and persist a `PENDING` row enforcing unique `Idempotency-Key` and unique `payment_intent_id`. Retrying a `FAILED` prior booking is permitted; retrying a `CONFIRMED` or `PENDING` booking returns the existing booking without re-charging.
2. **Hold Rooms:** Call `svc-availability` with `holdId = bookingId`.
3. **Confirm Hold:** Finalize room reservation in `svc-availability`.
4. **Capture Payment:** Call Stripe capture with deterministic idempotency key `capture-<bookingId>`.
5. **Confirm & Publish:** Transition booking to `CONFIRMED` and publish `BookingConfirmed` to active-Region MSK (`booking.events`) and SNS.
6. **Compensations & Sweeps:** Any failure releases room holds and cancels the Stripe authorization; cancellation refunds via `refund-<bookingId>`; a 15-min sweep reconciles stuck `PENDING` rows against Stripe's actual capture state (finishing forward if captured, else failing); a 30-min sweep cancels abandoned uncaptured authorizations.

---

## 6. Messaging, Streaming, Search, Cache & Data Lake

### 6.1 Notices Messaging & Exactly-Once S3 Ledger (`app-messaging`, `lambdas/notices/handler.py`)
- `svc-booking` publishes `BookingConfirmed` to regional SNS → subscribed SQS `notices` queue (with DLQ).
- `lambdas/notices/handler.py` processes SQS batches with **`ReportBatchItemFailures`** (isolating malformed records without retrying valid ones).
- Before delivering a notification, it performs an S3 conditional put: `put_object(Bucket=ledger_bucket, Key=f"notices/{event_id}", IfNoneMatch="*")`. A `412 PreconditionFailed` proves the notice was already delivered (in either Region, thanks to two-way S3 CRR `global-documents-crr`, or by the `svc-worker` fallback during T6) and skips delivery idempotently.
- In standby (`us-west-2`), the Lambda Event Source Mapping starts **disabled** and is enabled in failover Step 10 (`enable_consumers`).

### 6.2 Kafka Active-Region Cutover & Reverse Failback (`20-streaming`, `tools/kafka-failback.sh`)
- `us-east-1` and `us-west-2` each host an IAM-authenticated MSK cluster (`:9098`). MSK Replicator continuously replicates `booking.events` with identical topic names (`use1 → usw2`).
- `svc-booking` never resolves MSK via DNS; `ActiveRegionResolver` polls `active-region/app1` from both S3 switch buckets every 30 s to pick the active Region's bootstrap endpoint.
- For Kafka-only outages (T5), moving `active-region/app1` to `us-west-2` reroutes Kafka producers while leaving Aurora and DNS in `us-east-1`.
- Before failback (T11), `tools/kafka-failback.sh` establishes/verifies reverse MSK replication (`usw2 → use1`) and sets SSM `kafka/failback-ready=true` once lag reaches zero.

### 6.3 Managed Flink 1.20 Data Lake & Glue 5.0 Curated ETL (`flink/`, `glue/`)
- **Streaming Lake (`flink/booking-lake/BookingLakePipeline.java`):** Consumes local MSK using a Region-specific consumer group and upserts Iceberg v2 table `booking_events` keyed by `event_id` into Region-local S3 + Glue Data Catalog + Athena. Standby Flink is provisioned **stopped** to save KPU cost; `tools/lake_catchup.py` runs weekly (before 7-day MSK retention expires) to start standby Flink, drain lag to zero, and stop it cleanly. During APP failover Step 4 (`warm_up`), the runbook starts standby Flink without snapshot recovery.
- **Curated Daily ETL (`glue/booking-daily/booking_daily.py`):** Glue 5.0 Spark SQL executes an idempotent rolling 3-day `MERGE INTO glue_catalog.<db>.booking_daily ON target.day = src.day AND target.hotel_id = src.hotel_id`, triggered nightly by a native Glue `SCHEDULED` trigger (active in `us-east-1`, paused in `us-west-2` until failover Step 4 calls `StartTrigger`). Unit-tested locally via `glue/booking-daily/test_booking_daily.py` (DuckDB with automatic stdlib `sqlite3` fallback).

---

## 7. Temporal Cloud Durable Workflows

- **Infrastructure (`infra/stacks/temporal-namespace/`):** Provisions a multi-Region Temporal Cloud namespace (`us-east-1` active, `us-west-2` standby) via `temporalio/temporalcloud`, gated by `enable_temporal`.
- **Booking Saga Engine (`TemporalBookingSagaEngine.java`):** Activated when `BOOKING_SAGA_ENGINE=temporal`. Starts workflow ID `booking-<Idempotency-Key>` with reuse policy **`ALLOW_DUPLICATE_FAILED_ONLY`** and performs a bounded 10-second synchronous wait: if the saga finishes within 10 s, the API returns `200 OK` (`CONFIRMED`); if still executing (e.g., mid-failover), it returns **`202 ACCEPTED` (`PENDING`)** while the durable workflow completes asynchronously without duplicates or stuck rows (T18).
- **Warm-Standby Polling Gate (`TemporalPollingGate.java`, `TemporalFollowupWorker.java`):** Standby workers (`svc-booking` and `svc-worker` on task queue `mr-followups`) stay connected to Temporal Cloud with `suspendPolling = true` while SSM `workers/temporal=off`. Failover Step 4 flips SSM `workers/temporal=on`, activating standby polling within seconds.

---

## 8. AI Concierge, Booking Agent & Amazon Connect

### 8.1 Regional AI Platform (`infra/modules/ai-region`, `ai/kb/`, `svc-api/ConciergeController.java`)
- Each Region deploys its own Bedrock Guardrail, S3 Vectors Knowledge Base (seeded from `ai/kb/hotel-policies.md` and `ai/kb/room-catalog.md`, embedded via Titan Text Embeddings v2), Bedrock VPC Endpoint, and AgentCore Memory store.
- `ConciergeController` calls Bedrock Nova Micro (`us.amazon.nova-micro-v1:0` inference profile) using Region-local Guardrail and KB IDs.
- **Dual-Region Memory Continuity:** Short-term conversation turns are dual-written to local + peer AgentCore Memory with read-time catch-up; long-term memory records stream via Kinesis to `lambdas/memory-replicator/handler.py` for cross-Region replication.
- **T7 Fault Isolation:** SSM parameter `faults/bedrock` injects controlled throttling/errors for drills. `ConciergeController` emits structured error logs picked up by the `bedrock_errors` CloudWatch log metric filter (attached to pre-created `/svc-api` log group), which **pages operators only** and never triggers Region failover.

### 8.2 AgentCore Booking Agent & Contact Center (`infra/modules/booking-agent`, `agents/`, `lambdas/`)
- **Booking Agent (`agents/booking-agent/agent.py`, `Dockerfile`):** ARM64 AgentCore Runtime enforcing two hard safety rules in code: (1) it refuses to invoke `create_booking` until explicit user quote confirmation is recorded, and (2) it constructs a deterministic idempotency key `<conversationId>-<quoteId>` so switchover retries never double-book (T15, T16).
- **MCP Gateway Tools (`lambdas/agent-tools/handler.py`):** Exposes `search_availability`, `create_quote`, and `create_booking` tools calling the public Route 53 failover URL (`https://travel.<env-domain>`), so AI bookings automatically follow DNS failover.
- **Amazon Connect + Lex V2 Bridge (`lambdas/chat-bridge/handler.py`):** Routes chat and voice sessions to the local AgentCore Runtime, automatically catching endpoint/timeout failures (such as a cut Bedrock VPC endpoint in T8) and failing over the turn seamlessly to the peer Region's AgentCore Runtime while preserving conversation history.
- **Interactive Verification CLI (`tools/agent_chat.py`):** Drives multi-turn chat/booking conversations and inspects memory continuity across Regions.

---

## 9. Failover Detection, Statically Stable Runbook Engine & Nightly Readiness

### 9.1 Detection & Composite Alarm (`infra/modules/failover-detection`, `canaries/probe/`)
All detection executes exclusively in `us-west-2`:
- **`probe.js` (`canaries/probe/nodejs/node_modules/probe.js`):** Single Node.js Synthetics handler supporting three modes via `PROBE_MODE`:
  - `s1-journey`: Synthetic booking journey against `svc-api.<use1-probe-domain>` (availability read + quote write).
  - `s2-readiness`: Checks `/health/ingress` then `/health/ready` across all 6 `svc-*.<use1-probe-domain>` endpoints (fails if ingress fails or ≥ 3 services are not ready; emits per-service `ServiceReady` metric for paging only).
  - `self-canary`: Checks ingress + `/health/ready` across all 6 `svc-*.<usw2-probe-domain>` endpoints.
- **S3 Heartbeat:** Monitors `HeartbeatAgeSeconds` read from `us-west-2` Aurora secondary `booking.heartbeat`.
- **Deploy Guard:** `tools/deploy-mark.sh` emits `DeploymentStarted` metric in `us-west-2`, activating a 30-minute suppression alarm during planned rollouts.
- **Composite Alarm (`region-impaired`):**
  ```text
  ((ALARM(S1) AND ALARM(S2)) OR (ALARM(S1) AND ALARM(S3)) OR (ALARM(S2) AND ALARM(S3)))
    AND NOT ALARM(self-canary)
    AND NOT ALARM(deploy-guard)
  ```
  `treat_missing_data` never trips the composite alarm; dedicated `*-silent` alarms page operators if probes stop emitting. The composite alarm's `alarm_actions` points **directly** to the `<prefix>-failover` Lambda ARN.

### 9.2 Statically Stable Runbook Engine (`lambdas/runbook/`)

```mermaid
flowchart LR
    TRIG["CW Composite Alarm OR Manual/CLI"] --> GATE["Safety Gates: Armed? Latch Clear? Deploy Guard? Self-Healthy?"]
    GATE -->|Refused| PAGE["SNS Page (refused) + S3 Audit"]
    GATE -->|Passed| LOCK["Acquire S3 Lock: runs/app1/current.json"]
    LOCK --> EXEC["Execute Idempotent Steps (12 APP / 6 Service)"]
    EXEC -->|Low Remaining Time <= 5x| RESUME["Async Self-Reinvoke (same run_id)"]
    RESUME --> EXEC
    EXEC -->|Completed / Failed| AUDIT["Write S3 Audit runs/app1/<run-id>.json + Release Lock + SNS Page"]
```

- **`aws.py` (`StandbyAwsFactory`):** Single source of `boto3` clients; pins `region_name = standby_region`; raises `StaticStabilityViolation` on any attempt to call another Region or forbidden service (`route53`, `route53domains`, `route53-recovery-control-config`, `route53-recovery-readiness`, `globalaccelerator`, `events`, `states`).
- **`engine.py`:** `RunbookConfig`, `RunStateStore` (S3 lock `runs/app1/current.json` + step audit `runs/app1/<run-id>.json`), `execute_step_sequence` with up to `MAX_SELF_RESUMES = 5`, RPO threshold constants (`RPO_GATE_MAX_LAG_SECONDS = 60.0`, `AUTO_WAIT_LAG_TIMEOUT_SECONDS = 300.0`, `PROXY_PROBE_TIMEOUT_SECONDS = 90.0`), and `notify_outcome` SNS publishing.
- **`failover.py`:**
  - **12 APP-scope steps:** `standby_healthy` → `data_loss_gate` → `set_latch` → `warm_up` → `aurora` → `write_path` → `kafka_active_region` → `cache_promote` → `temporal_namespace` → `enable_consumers` → `switch_off` (`STATE=OFF`) → `verify`.
  - **6 Service-scope steps (manual only):** `standby_healthy` → `warm_up` → `write_path` (`cluster`) → `enable_consumers` → `switch_off` (service switch) → `verify`.
- **`failback.py` (Human-Only, Sole `STATE=ON` Writer):**
  - **13 gated steps:** `primary_ready` → `data_in_sync` → `aurora_back` → `disable_consumers` → `write_path_reset` → `kafka_reverse_ready` → `kafka_active_back` → `cache_back` → `temporal_namespace_back` → `switch_on` (`STATE=ON`) → `clear_latch` → `verify_back` → `cool_down`.

### 9.3 Break-Glass CLIs, Linter & Nightly MWAA Readiness
- **Break-Glass Shell CLIs (`runbooks/`):** `failover-app.sh` and `failback-app.sh` execute the exact same Python step engine via `AWS_STS_REGIONAL_ENDPOINTS=regional` assuming the break-glass operator role with an inline session policy explicitly denying `us-east-1` and Route 53 (proven by T13). `lambda-outage.sh` toggles SSM `worker/sqs-fallback` and replays DLQ notices for T6.
- **Static-Stability Linter (`tools/runbook_lint.py`):** AST + regex checker enforcing 6 rules (`SS001` hardcoded primary Region, `SS002` boto3 outside `aws.py`, `SS003` Route 53/ARC/GA calls, `SS004` `STATE=ON` outside `failback.py`, `SS005` EventBridge/Step Functions, `SS006` global STS endpoint in shell scripts).
- **Operator Tools (`tools/`):** `switch.sh` (cross-Region switch inspect/flip; refuses `STATE=ON` without `--allow-state-on`), `deploy-mark.sh` (emits `DeploymentStarted` in `us-west-2`), `kafka-failback.sh`, `lake_catchup.py`, `readiness.py`, `agent_chat.py`.
- **Nightly Readiness (`airflow/dags/drill_readiness_dag.py`, `tools/readiness.py`, `infra/modules/mwaa-drill-readiness`):** MWAA Airflow 2.10 (`mw1.small`, private-only) runs 10 read-only checks nightly (switches, latch, arming, alarms, canaries, Lambda, Aurora lag/members, standby capacity, deploy guard, standby lake freshness), saves a JSON report to S3, emits `DrillReady` (`1`/`0`), and alerts SNS on failure using a strictly read-only switch IAM role.

---

## 10. CI/CD Pipelines, Testing Pyramid & Chaos Verification Suite

### 10.1 GitHub Actions OIDC Workflows (`.github/workflows/`)
- **`pr-ci.yml`:** Path-filtered PR matrix running `terraform fmt -check`, `terraform validate`, `tflint` (`.tflint.hcl`), `terraform test`, `tools/runbook_lint.py` (mandatory on any `lambdas/runbook` or `runbooks/` change), Maven `verify` (`services/` + `flink/booking-lake/`), Python unit suites, Glue DuckDB/SQLite test, and `dev` Terragrunt plan comments.
- **`build-and-promote.yml`:** Builds ARM64 Docker images (`svc-*`, `booking-agent`), `runbook.zip`, and `booking-lake.jar` once per commit SHA, scans with Trivy, promotes immutable SHA tags through `dev → test → qa → stage → prod` with GitHub Environment approval gates (`CODEOWNERS` + `@acme/sre-resiliency`), and automatically invokes `tools/deploy-mark.sh` before `stage`/`prod` `us-east-1` application deploys.
- **`drift-detection.yml`:** Scheduled nightly `terragrunt plan -detailed-exitcode` per environment posting drift alerts to SNS/Slack.

### 10.2 Multi-Layer Testing Pyramid

| Layer | Location | Tooling | Coverage |
| --- | --- | --- | --- |
| **Static Lint** | `tools/runbook_lint.py`, `Makefile` | `terraform fmt`, `runbook_lint.py`, `bash -n` | 51 TF dirs, 7 runbook files (`SS001`–`SS006`), 6 shell scripts |
| **IaC Validation & Mock Tests** | `infra/**` | `terraform validate`, `terraform test` | 51 Terraform directories validated; 31 `.tftest.hcl` module/stack suites |
| **Python Unit Tests** | `tests/unit/` (13 test modules) | `unittest` / `pytest` | Governance, `runbook_lint`, `switch-guard`, `notices`, `runbook` engine, `readiness`, AI/Connect, CLIs, all 20 scenarios, Milestone 8 gate |
| **SQL ETL Tests** | `glue/booking-daily/test_booking_daily.py` | DuckDB (stdlib `sqlite3` fallback) | Rolling 3-day `MERGE INTO` idempotency & late-arriving event recalculation |
| **Java Microservices Tests** | `services/*/src/test/` | Maven + JUnit 5 | 9 Maven modules (`common`, `common-db`, 6 microservices — saga, Stripe, Temporal, Concierge, cache fallback, worker dedup) |
| **Flink Local Pipeline Test** | `flink/booking-lake/src/test/` | Maven + JUnit 5 | Local Iceberg v2 upsert deduplication & schema reconciliation |
| **Load & Chaos Drivers** | `loadgen/journey.js`, `tests/scenarios/` | k6 + Python 3 (dry-run default, `--confirm` to mutate) | All 20 scenarios (`Phase 2`, `T1`–`T19`, `TP5`) + consolidated `run_all.py` Markdown reporting into `reports/` |

---

## 11. Security Architecture, Failure Modes & Design Trade-Offs

### 11.1 Security & Encryption Boundaries
- **Zero static AWS credentials:** All CI/CD uses GitHub OIDC federation; break-glass operator access requires MFA in `qa`/`stage`/`prod` and regional STS with explicit-`Deny` session policies.
- **Encryption at rest & in transit:** Multi-Region KMS MRKs encrypt S3 buckets (CRR & state), Aurora clusters, MSK, OpenSearch, ElastiCache, CloudWatch Logs, Secrets Manager, and MWAA; TLS 1.2+ enforced on ALB, RDS, MSK (`:9098`), ElastiCache, and S3 bucket policies (`aws:SecureTransport = false` denied).
- **Zero committed secrets:** `.gitignore` blocks `*.tfstate`, `*.tfplan`, `*.tfvars`, `*.pem`, `*.key`, `secrets.*`; Stripe live keys are rejected in code unless `STRIPE_ALLOW_LIVE_KEYS=true` (enabled only in `prod`).

### 11.2 Key Architectural Trade-Offs & Rationale

| Decision | Trade-Off Accepted | Why Chosen |
| --- | --- | --- |
| **Inverted S3 switch checks over Route 53 ARC / Global Accelerator** | ~30–60 s DNS propagation + client TTL caching instead of instant Anycast IP failover | Eliminates `$365+/mo` fixed ARC/GA overhead per account, removes all Route 53 control-plane writes during outages, and ensures 403/404/timeouts fail safe without moving traffic |
| **Warm standby instead of Active-Active multi-writer** | Brief write pause during Aurora promotion (seconds in planned switchover) and warm standby compute baseline | Guarantees strict ACID uniqueness (`Idempotency-Key`, room inventory, Stripe 1:1 reconciliation) without distributed conflict resolution complexity |
| **Stopped standby Flink + weekly `lake_catchup.py`** | Standby lake lags up to 7 days until failover or weekly catch-up | Saves ~50% Managed Flink KPU-hours in steady state while staying safely inside 7-day MSK retention; Iceberg v2 upsert makes catch-up & failover replay 100% duplicate-free |
| **Per-service Terragrunt directories instead of single Terraform root** | More directories (`infra/live/<env>/<region>/<service>`) and a defined 12-step bring-up order | Eliminates cross-team state locking contention, scopes IAM blast radius to each of 5 teams, and allows toggling optional suites (`streaming`, `lake`, `ai`, `temporal`, `mwaa`) cleanly per environment |
| **Direct CW Composite Alarm → Lambda (no EventBridge / Step Functions)** | Runbook handles its own S3 lock, step persistence, and 5× async self-resume in ~250 LOC Python | Minimizes control-plane service dependencies during regional stress and avoids Step Functions per-transition charges while keeping failover and CLI break-glass execution 100% identical |
