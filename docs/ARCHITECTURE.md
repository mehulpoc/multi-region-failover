# System Architecture

This document describes the end-to-end architecture of the **Multi-Region Failover & Failback Platform** across `us-east-1` (active primary), `us-west-2` (warm standby & control plane), and `us-east-2` (external load generator for non-production accounts).

> **Interactive Diagram:** Open [architecture.drawio](architecture.drawio) in [diagrams.net](https://app.diagrams.net/) or the VS Code Draw.io extension to view/edit all 3 architecture tabs (System Architecture, Failover & Failback Flow, and Terraform/Terragrunt 4-Layer DAG).

---

## 1. High-Level Multi-Region Topology

```mermaid
flowchart LR
    User["Clients & k6 Loadgen (us-east-2)"] --> R53["Route 53 Public & Private Failover Records (evaluate_target_health=false)"]

    subgraph USE1["us-east-1 (Active Primary)"]
        ALB1["Public ALB + Private NLB"] --> ECS1["ECS Fargate ARM64 (6 Spring Boot 3.5 Services)"]
        ECS1 --> RDS1["Aurora PostgreSQL Global Writer + RDS Proxy"]
        ECS1 --> MSK1["MSK Primary + OpenSearch + ElastiCache Primary"]
        ECS1 --> SNS1["SNS -> SQS -> Notices Lambda (ESM ON)"]
        ECS1 --> AI1["Bedrock Nova Micro + Guardrail + S3 Vectors KB + AgentCore"]
        MSK1 --> FLINK1["Managed Flink 1.20 -> Iceberg v2 -> Glue 5.0"]
        SW1["S3 Switch Bucket (holds us-west-2 switches)"]
    end

    subgraph USW2["us-west-2 (Warm Standby & Statically Stable Control Plane)"]
        ALB2["Public ALB + Private NLB"] --> ECS2["ECS Fargate ARM64 (Warm Standby)"]
        ECS2 --> RDS2["Aurora Secondary (Write Forwarding) + RDS Proxy"]
        ECS2 --> MSK2["MSK Secondary + OpenSearch + ElastiCache Secondary"]
        ECS2 --> SNS2["SNS -> SQS -> Notices Lambda (ESM OFF)"]
        ECS2 --> AI2["Bedrock Nova Micro + Guardrail + S3 Vectors KB + AgentCore"]
        MSK2 --> FLINK2["Managed Flink 1.20 (Stopped) -> Iceberg v2 -> Glue (Paused)"]
        SW2["S3 Switch Bucket (holds us-east-1 switches + latch + runs)"]
        DET["Synthetics Canaries (S1/S2/Self) + Heartbeat + Deploy Guard"] --> COMP["CW Composite Alarm (2 of 3)"]
        COMP --> RUN["Failover Runbook Lambda (arm64 Python 3.13)"]
        RUN --> SW2
        MWAA["MWAA Airflow 2.10 (Read-Only Nightly Readiness)"] -.-> SW2
    end

    R53 -->|PRIMARY| ALB1
    R53 -->|SECONDARY| ALB2
    R53 -. "Inverted HTTPS Check (STATE=OFF)" .-> SW2
    R53 -. "Inverted HTTPS Check (STATE=OFF)" .-> SW1
    RDS1 == "Aurora Global Replication" ==> RDS2
    MSK1 == "MSK Replicator (Identical Topics)" ==> MSK2
    ECS1 -. "VPC Peering" .- ECS2
```

---

## 2. DNS Failover & Inverted S3 Switch Mechanism

Route 53 failover is decoupled completely from the Route 53 control plane during incidents:

- **Cross-Region Switch Ownership (`infra/modules/switch-store`):**
  - The switch controlling `us-east-1` lives in the **`us-west-2`** S3 bucket (`switch/<app>/us-east-1` and `switch/<app>/us-east-1/<svc>`).
  - The switch controlling `us-west-2` lives in the **`us-east-1`** S3 bucket (`switch/<app>/us-west-2` and `switch/<app>/us-west-2/<svc>`).
  - If `us-east-1` suffers a total Region outage, flipping `us-east-1` out of DNS only requires a single `s3:PutObject` in `us-west-2`.
- **Inverted String-Match Health Checks (`infra/modules/r53-switch-check`):**
  - Each Route 53 HTTPS health check polls its target switch object over HTTPS (`443`) with `search_string = "STATE=OFF"` and **`invert_healthcheck = true`**.
  - Normal state (`STATE=ON`): string not found → inverted check is **HEALTHY** → Route 53 serves `PRIMARY`.
  - Failover state (`STATE=OFF`): string matched → inverted check turns **UNHEALTHY** within ~30 s → Route 53 serves `SECONDARY` with **zero Route 53 API writes**.
  - A **non-inverted sentinel health check** (`STATE=ON` expected on `sentinel/alive`) pages operators if a switch bucket becomes unreachable, without flipping traffic.
- **Calculated Per-Service Checks (`infra/modules/application-dns`):**
  - Each of the 6 microservices has a `CALCULATED` Route 53 health check (`child_health_threshold = 2`) combining the APP-level switch check and the service-level switch check.
  - All Route 53 failover alias records enforce **`evaluate_target_health = false`** (`infra/modules/r53-failover-record`) so ALB/NLB target churn never causes unintended DNS oscillation.
- **Dual-Region Switch Guard (`infra/modules/switch-guard`, `lambdas/switch-guard/handler.py`):**
  - Triggered by S3 object-created events in both Regions.
  - Reads the peer Region's switch object (read-only IAM role). If both Regions read `STATE=OFF`, it immediately publishes a `CRITICAL` alert to SNS paging and **never** writes or modifies any switch.

---

## 3. Three-Layer Static Stability Enforcement

Failover execution from `us-west-2` is guaranteed to succeed even during a complete `us-east-1` control-plane and data-plane failure:

| Layer | Implementation | What It Blocks |
| --- | --- | --- |
| **1. Runtime SDK Factory** | `lambdas/runbook/aws.py` (`StandbyAwsFactory`) | Pins every `boto3` client to `STANDBY_REGION`; raises `StaticStabilityViolation` on any cross-Region call or forbidden service (`route53`, `route53-recovery-*`, `globalaccelerator`, `events`, `states`) |
| **2. IAM Explicit `Deny`** | `infra/modules/runbook-lambda/main.tf` & CLI session policies in `runbooks/*.sh` | Explicit `Deny` on `route53:*`, `route53-recovery-*:*`, `globalaccelerator:*`, `events:*`, `states:*`, and all primary-Region actions (`aws:RequestedRegion = us-east-1`) |
| **3. CI Static Linter** | `tools/runbook_lint.py` (rules `SS001`–`SS006`) | Rejects PRs containing hardcoded primary Region (`SS001`), raw `boto3` outside `aws.py` (`SS002`), Route 53/ARC references (`SS003`), `STATE=ON` outside `failback.py` (`SS004`), EventBridge/Step Functions (`SS005`), or global STS endpoints in shell scripts (`SS006`) |

---

## 4. Composable Terragrunt Architecture & DAG Decoupling

Instead of a monolithic Terraform root, infrastructure is decomposed into **29 modules** (`infra/modules/`), **18 composable stacks** (`infra/stacks/`), and **5 isolated accounts** (`infra/live/{dev,test,qa,stage,prod}/`) with native S3 locking (`use_lockfile = true`).

### Mandatory Cycle-Breaking Patterns
1. **Capability Wiring Contracts:** Each capability stack (`10-database`, `20-streaming`, `30-messaging`, `35-ai-platform`) creates its own least-privilege managed IAM policies and exports environment variables, secret ARNs, and policy ARNs as both Terraform outputs and SSM parameters under `/<ORG>/<APP>/<ENV>/<REGION>/service-wiring/<capability>/<service>`. `40-application` consumes these contracts without circular references.
2. **Pre-Created ECS Log Groups:** `00-foundation` pre-creates `/<ORG>/<APP>/<ENV>/<service>` CloudWatch log groups so `35-ai-platform` can attach the `bedrock_errors` log metric filter on `/svc-api` before `40-application` deploys.
3. **Symmetric Peer Discovery via SSM:** `20-streaming` (MSK bootstrap) and `35-ai-platform` (AgentCore Memory ID) write local metadata to SSM and read the peer Region's SSM path (gracefully handling `null` on initial bring-up).
4. **Split Global Stacks:** `global/` is split into `00-peering-iam`, `10-switches-dns`, `15-documents-crr`, and `25-switch-guard` so Platform, Data, and SRE teams work independently.

### Acyclic Bring-Up Order (Reverse for Destroy)

```mermaid
flowchart TD
    S1["1. 00-foundation (use1, then usw2)"] --> S2["2. global/00-peering-iam, 10-switches-dns (app_dns=false), 15-documents-crr, 25-switch-guard"]
    S2 --> S3["3. temporal/namespace (optional)"]
    S3 --> S4["4. 10-database (use1 primary, then usw2 secondary)"]
    S4 --> S5["5. 20-streaming, 30-messaging, 35-ai-platform (both Regions)"]
    S5 --> S6["6. 25-data-lake (use1 active, usw2 stopped/paused)"]
    S6 --> S7["7. 40-application (use1, usw2)"]
    S7 --> S8["8. 45-booking-agent (use1, usw2)"]
    S8 --> S9["9. Second pass: use1/20-streaming & use1/35-ai-platform (peer discovery)"]
    S9 --> S10["10. global/10-switches-dns (enable_application_dns=true)"]
    S10 --> S11["11. use1/50-fis-drills, usw2/50-failover, usw2/55-dashboard, usw2/60-drill-readiness"]
    S11 --> S12["12. use2/loadgen (non-prod only)"]
```

---

## 5. Application & Data Plane Architecture

### 5.1 Microservices (`services/` — Java 21, Spring Boot 3.5, ARM64 Fargate)
Six services share `common` and `common-db` and are packaged via a multi-stage ARM64 `Dockerfile` (`--build-arg SERVICE=<svc>`), pushed to immutable ECR repositories in `us-east-1`, and replicated to `us-west-2`:

- **`svc-api`**: Booking Web UI (`https://travel.<env-domain>`), Stripe Payment Element (`POST /api/payments/intents` manual capture, signed webhook receiver), live status panel (switches, latch, Aurora writer), `/health/ingress`, `/health/ready`, and Bedrock AI concierge (`/api/concierge/chat`).
- **`svc-availability`**: Room inventory holds and confirmation (`availability` schema).
- **`svc-quote`**: Pricing and quote generation (`quote` schema) backed by **ElastiCache Global Datastore** (silently skips cache writes while secondary is read-only; falls back transparently to Aurora on cache errors).
- **`svc-tax`**: Tax computation (`tax` schema).
- **`svc-booking`**: Booking saga orchestrator (`booking` schema), 10-second primary heartbeat writer (`booking.heartbeat`), dual-mode execution (in-request OR Temporal Cloud `BookingSaga` with workflow ID `booking-<Idempotency-Key>`, reuse policy `ALLOW_DUPLICATE_FAILED_ONLY`, 10 s bounded API wait returning `202 PENDING`), stuck-`PENDING` (15 min) and abandoned-auth (30 min) sweeps, and dynamic MSK producer polling `active-region/<app>` from S3 switch buckets every 30 s.
- **`svc-worker`**: Region-specific Kafka consumer (`svc-worker-<region>`) indexing idempotently by `bookingId` into Region-local OpenSearch, Temporal follow-up worker (`mr-followups`, gated in standby via SSM `workers/temporal`), and gated SQS fallback consumer (`worker/sqs-fallback`) sharing the S3 conditional-put notice ledger (`notices/<eventId>`, `If-None-Match: *`) with the `notices` Lambda.

### 5.2 Dynamic Database Write Path (`common-db`)
- Separate **read DataSource** (local Aurora cluster reader endpoint) and **dynamic write DataSource** polling SSM `/<ORG>/<APP>/<ENV>/<REGION>/db/write-path` every 30 s to route writes to either RDS Proxy (`proxy`) or the local cluster endpoint (`cluster`).
- On PostgreSQL read-only / failover SQLStates (`25006`, `57P01`, `08006`), `common-db` evicts stale pooled connections and reconnects without restarting containers.
- Each data-owning service uses an isolated PostgreSQL schema and dedicated Secrets Manager credential replicated across Regions, plus a dedicated read-only `runbook` probe user for `booking.heartbeat`.

### 5.3 Streaming, Search, Data Lake & Curated ETL
- **MSK + MSK Replicator (`20-streaming`):** IAM-authenticated MSK clusters (`:9098`) with `IDENTICAL` topic replication (`booking.events`). Producers switch active clusters via S3 `active-region/<app>` — never DNS.
- **Data Lake (`flink/booking-lake/`, `25-data-lake`):** Managed Flink 1.20 (Java 21) consumes local MSK with a Region-specific group and upserts Iceberg v2 table `booking_events` on `event_id` in Region-local S3 + Glue Data Catalog + Athena. Standby Flink starts stopped and is caught up weekly via `tools/lake_catchup.py` before 7-day Kafka retention expires.
- **Curated ETL (`glue/booking-daily/`):** Glue 5.0 Spark SQL recomputes a rolling 3-day window via idempotent `MERGE INTO booking_daily ON (day, hotel_id)`. Triggered by a native Glue `SCHEDULED` trigger (active in `us-east-1`, paused in `us-west-2` until failover).

### 5.4 AI Concierge, Booking Agent & Amazon Connect (`35-ai-platform`, `45-booking-agent`)
- **Regional AI Stack (`ai-region`):** Independent Bedrock Guardrail, S3 Vectors Knowledge Base (Titan Text Embeddings v2), AgentCore Memory (short-term dual-write with read-time catch-up; long-term Kinesis stream → `memory-replicator` Lambda), Bedrock VPC endpoint, and T7 `bedrock_errors` paging-only alarm.
- **Booking Agent & Contact Center (`booking-agent`):** ARM64 AgentCore Runtime running Nova Micro (`agents/booking-agent/agent.py`) enforcing explicit user quote confirmation and `<conversation>-<quoteId>` idempotency keys in code; `agent-tools` Lambda (MCP gateway calling the public failover domain); Amazon Connect + Lex V2 integrated via `chat-bridge` Lambda with cross-Region runtime fallback (T8).

---

## 6. Failover Detection & Nightly Drill Readiness

### 6.1 Detection Architecture (`us-west-2/50-failover`)
All probes and alarms live in `us-west-2` so primary-Region outages cannot silence detection:

| Signal | Source | Alarm Behavior |
| --- | --- | --- |
| **S1 Journey** | Synthetics canary `s1-journey` (`canaries/probe/`) | Probes `svc-api.<use1-probe-domain>` (availability read + quote write) |
| **S2 Readiness** | Synthetics canary `s2-readiness` | Checks `/health/ingress` + `/health/ready` across all 6 `svc-*.<use1-probe-domain>` endpoints (alarms if ingress fails or ≥ 3 services unhealthy; per-service `ServiceReady` pages only) |
| **S3 Heartbeat** | Heartbeat probe on `us-west-2` Aurora secondary | Reads `booking.heartbeat` age in seconds |
| **Self Canary** | Synthetics canary `self-canary` | Checks ingress + `/health/ready` on all 6 `svc-*.<usw2-probe-domain>` endpoints; blocks failover if standby itself is impaired |
| **Deploy Guard** | CloudWatch metric `DeploymentStarted` | Suppresses composite alarm for 30 min after CI/operator `tools/deploy-mark.sh` |

- **Composite Alarm (`region-impaired`):**
  `(2 of S1, S2, S3 in ALARM) AND NOT self-canary ALARM AND NOT deploy-guard ALARM`
- `treat_missing_data` never trips the composite alarm; separate `*-silent` alarms page on-call if a probe stops reporting.
- The composite alarm invokes `<prefix>-failover` Lambda **directly** (no EventBridge, no Step Functions).

### 6.2 Nightly Drill Readiness (`us-west-2/60-drill-readiness`)
An **MWAA Airflow 2.10** environment (`airflow/dags/drill_readiness_dag.py`) runs `tools/readiness.py` nightly using a **read-only** switch IAM role to validate 10 readiness gates (switches, latch, arming, alarms, canaries, Lambda, Aurora lag/members, standby capacity, deploy guard, standby lake freshness), writing a JSON report to S3, publishing the `DrillReady` CloudWatch metric, and alerting SNS on any failure.
