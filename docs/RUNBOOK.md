# Operational Runbook — Failover, Failback & Incident Response

This runbook covers day-2 operations, automatic and manual failover, human-gated failback, break-glass CLI execution, component-level incident playbooks, and chaos verification drills.

> **Golden Rules for Operators**
> 1. **Never** run failover commands against `us-east-1` control planes during a `us-east-1` outage. All failover control-plane operations execute in `us-west-2` using regional STS (`AWS_STS_REGIONAL_ENDPOINTS=regional`).
> 2. **Never** manually edit Route 53 records. DNS routing moves exclusively via S3 switch objects (`STATE=OFF` / `STATE=ON`).
> 3. **Never** write `STATE=ON` during failover. Only human-gated failback (`lambdas/runbook/failback.py` or `runbooks/failback-app.sh`) returns traffic to `us-east-1`.
> 4. Always confirm the peer Region's switch is `STATE=ON` before writing `STATE=OFF` (verified automatically by `switch-guard`).

---

## 1. Safety Gates & Pre-Flight Checks

Before automatic or manual failover runs, the runbook engine (`lambdas/runbook/failover.py`) enforces five safety gates:

| Gate | Location | Behavior |
| --- | --- | --- |
| **Auto-Failover Arming** | SSM `/<ORG>/<APP>/<ENV>/us-west-2/runbook/auto-failover` (`true`/`false`) | Blocks automatic alarm triggers when disarmed (`false` by default in `dev`/`test`/`qa`; `true` in `stage`/`prod`) |
| **Failover Latch** | S3 `latch/<app>` (`LATCH=SET` / `LATCH=CLEAR`) | Set on APP-scope failover; blocks repeated failover or automated bounce-back until human failback clears it |
| **Deploy Guard** | CloudWatch metric `DeploymentStarted` (30-min window) | Emitted via `tools/deploy-mark.sh` before `us-east-1` rollouts; suppresses automatic failover during deployments |
| **Standby Health** | `self-canary` & standby readiness check (Step 1) | Refuses failover if `us-west-2` itself is unhealthy |
| **Data-Loss Gate** | Step 2 (`planned=true` vs `allow_data_loss=true`) | Planned switchover requires RPO = 0; unplanned failover requires explicit `allowDataLoss=true` |

### Inspect Current Platform State (Read-Only)
```bash
# Check primary APP switch in us-west-2 bucket
./tools/switch.sh status --env stage --target-region us-east-1

# Check standby APP switch in us-east-1 bucket
./tools/switch.sh status --env stage --target-region us-west-2

# Run all 10 nightly drill-readiness checks on demand (read-only)
python3 tools/readiness.py --env stage --region us-west-2 --dry-run
```

---

## 2. APP-Scope Failover (`us-east-1` → `us-west-2`)

Triggered automatically by the `region-impaired` composite alarm (when armed) OR manually for planned switchover / break-glass recovery.

### Exact 12-Step Execution Sequence
Every step is idempotent and recorded in S3 (`runs/<app>/current.json` lock + `runs/<app>/<run-id>.json` audit trail). If Lambda approaches timeout, it asynchronously self-resumes up to **5 times** and pages SNS on every terminal outcome (`done`, `refused`, `incomplete`, `failed`).

| Step | Name | Action |
| --- | --- | --- |
| 1 | `standby_healthy` | Verify `us-west-2` standby ingress & `/health/ready` across all 6 services |
| 2 | `data_loss_gate` | Validate RPO = 0 for planned switchover, or require `allowDataLoss=true` for unplanned failover |
| 3 | `set_latch` | Write `LATCH=SET` to `us-west-2` S3 bucket (`latch/<app>`) |
| 4 | `warm_up` | Scale standby ECS services to active desired counts, set SSM `workers/temporal=on`, start standby Flink app (without snapshot), and call Glue `StartTrigger` for `booking_daily` |
| 5 | `aurora` | Planned: `SwitchoverGlobalCluster` (fallback `FailoverGlobalCluster(Switchover=true)`). Unplanned: `FailoverGlobalCluster(AllowDataLoss=true)` |
| 6 | `write_path` | Run temp-table write probe through `us-west-2` RDS Proxy for up to 90 s; write SSM `db/write-path=proxy` on success, else `cluster` |
| 7 | `kafka_active_region` | Write `active-region/<app>` = `us-west-2` in `us-west-2` switch bucket so `svc-booking` producers cut over within 30 s |
| 8 | `cache_promote` | Promote `us-west-2` ElastiCache Global Datastore cluster to primary (non-blocking; `svc-quote` falls back to Aurora until ready) |
| 9 | `temporal_namespace` | Fail over Temporal Cloud multi-region namespace to `us-west-2` if enabled (non-blocking) |
| 10 | `enable_consumers` | Enable `us-west-2` notices Lambda SQS event source mapping |
| 11 | `switch_off` | Write `STATE=OFF` to `switch/<app>/us-east-1` in `us-west-2` S3 bucket (flips Route 53 to `us-west-2` with 0 Route 53 writes) |
| 12 | `verify` | Confirm public failover URL serves from `us-west-2` and bookings succeed |

### Trigger Planned APP Switchover via CLI (No Lambda Required — T13)
```bash
# Dry-run first (default)
./runbooks/failover-app.sh --env stage --scope app --planned --reason "scheduled-dr-drill"

# Execute live planned switchover (assumes break-glass role via regional STS + explicit Deny session policy)
./runbooks/failover-app.sh --env stage --scope app --planned --reason "scheduled-dr-drill" --confirm
```

### Trigger Unplanned APP Failover via CLI (Break-Glass)
```bash
./runbooks/failover-app.sh --env stage --scope app --allow-data-loss --reason "use1-region-outage" --confirm
```

---

## 3. Microservice-Scope Failover (Manual Only — T2)

Isolates a single impaired microservice (e.g., `svc-booking`) to `us-west-2` while Aurora writer, Kafka, ElastiCache, and all other 5 services stay in `us-east-1`. Standby writes route transparently back to the `us-east-1` primary writer via Aurora Global Write Forwarding.

### Exact 6-Step Sequence (No Latch, No Aurora/Kafka/Cache Move)
1. `standby_healthy` → 2. `warm_up` (target service only) → 3. `write_path` (`cluster`) → 4. `enable_consumers` → 5. `switch_off` (`switch/<app>/<service>/us-east-1` = `STATE=OFF`) → 6. `verify`.

```bash
# Dry-run
./runbooks/failover-app.sh --env stage --scope service --service svc-booking --reason "svc-booking-az-issue"

# Execute live
./runbooks/failover-app.sh --env stage --scope service --service svc-booking --reason "svc-booking-az-issue" --confirm
```

---

## 4. Human-Gated Failback (`us-west-2` → `us-east-1` — T11)

Failback is **never** automatic. Both `lambdas/runbook/failback.py` and `runbooks/failback-app.sh` refuse non-human invocations and enforce **0 data loss** before switching traffic back.

### Exact 13-Step Failback Sequence
| Step | Name | Action |
| --- | --- | --- |
| 1 | `primary_ready` | Verify `us-east-1` ECS services, ingress, and `/health/ready` are healthy |
| 2 | `data_in_sync` | Confirm Aurora Global Cluster replication lag is 0 and `us-east-1` is re-attached as secondary |
| 3 | `aurora_back` | Planned `SwitchoverGlobalCluster` back to `us-east-1` (0 data loss) |
| 4 | `disable_consumers` | Disable `us-west-2` notices Lambda ESM and set `workers/temporal=off` |
| 5 | `write_path_reset` | Reset `us-east-1` and `us-west-2` SSM `db/write-path` back to `proxy` |
| 6 | `kafka_reverse_ready` | Verify reverse MSK Replicator (`us-west-2` → `us-east-1`) lag = 0 (provisioned via `tools/kafka-failback.sh`) |
| 7 | `kafka_active_back` | Set `active-region/<app>` = `us-east-1` |
| 8 | `cache_back` | Switch ElastiCache Global Datastore primary back to `us-east-1` |
| 9 | `temporal_namespace_back` | Fail back Temporal Cloud namespace to `us-east-1` (if enabled) |
| 10 | `switch_on` | Write **`STATE=ON`** to `switch/<app>/us-east-1` (sole module permitted to write `STATE=ON`) |
| 11 | `clear_latch` | Clear `LATCH=CLEAR` in `us-west-2` S3 bucket |
| 12 | `verify_back` | Verify public failover URL resolves and serves bookings from `us-east-1` |
| 13 | `cool_down` | Scale `us-west-2` ECS tasks back to warm-standby counts, stop standby Flink, pause standby Glue trigger |

### Execute Failback via CLI
```bash
# 1. Establish reverse MSK replication (us-west-2 -> us-east-1) and wait for zero lag (if streaming enabled)
./tools/kafka-failback.sh status --env stage
./tools/kafka-failback.sh start --env stage --confirm

# 2. Dry-run failback
./runbooks/failback-app.sh --env stage --scope app --reason "use1-recovered"

# 3. Execute live human-gated failback
./runbooks/failback-app.sh --env stage --scope app --reason "use1-recovered" --confirm
```

---

## 5. Component Incident Playbooks (No Region Failover)

| Scenario | Trigger / Symptom | Operator Action |
| --- | --- | --- |
| **T1 — Broken Release** | Bad container image deployed to `us-east-1` | ECS Deployment Circuit Breaker rolls back automatically; **do not** fail over Region. Always run `./tools/deploy-mark.sh --env <env> --confirm` before rollouts. |
| **T5 — MSK Unreachable (`us-east-1`)** | Kafka producer errors in `svc-booking` while DB/ECS healthy | Move `active-region/<app>` to `us-west-2` only; keep Aurora & DNS in `us-east-1`. Use `./tools/kafka-failback.sh` to return once primary MSK recovers. |
| **T6 — Notices Lambda Outage** | `notices-queue-age` CloudWatch alarm pages | **No Region failover.** Enable `svc-worker` SQS fallback and replay DLQ notices (S3 conditional-put ledger guarantees exactly-once delivery):<br>`./runbooks/lambda-outage.sh enable-fallback --env <env> --region us-east-1 --confirm`<br>`./runbooks/lambda-outage.sh replay-dlq --env <env> --region us-east-1 --confirm`<br>`./runbooks/lambda-outage.sh disable-fallback --env <env> --region us-east-1 --confirm` |
| **T7 — Bedrock Errors / Throttling** | `bedrock_errors` alarm pages | Pages only; never triggers failover. Verify local Guardrail/KB IDs; clear SSM `faults/bedrock` if drill-induced. |
| **T8 — AgentCore VPC Endpoint Cut** | Local runtime unreachable in `us-east-1` | `chat-bridge` automatically falls back to `us-west-2` AgentCore Runtime; AgentCore Memory catch-up preserves conversation state. Test via `python3 tools/agent_chat.py --env <env>`. |
| **T12 — Switch Guard Both-OFF Alert** | `CRITICAL: Both Regions OFF` SNS page | Immediately inspect both buckets (`./tools/switch.sh status --env <env> --target-region us-east-1` & `us-west-2`) and restore the healthy Region's switch using `--allow-state-on --confirm`. |
| **Weekly Standby Data Lake Catch-Up** | Standby Flink lag approaching 7-day MSK retention | Run `python3 tools/lake_catchup.py --env <env> --region us-west-2 --confirm` (starts standby Flink until consumer lag = 0, then stops it). |

---

## 6. Verification & Chaos Test Suite (`tests/scenarios/`)

All 20 scenario drivers default to `--dry-run`, verify baseline + restore in `finally` blocks, and emit Markdown evidence under `reports/`:

```bash
# Run all scenarios in dry-run mode
python3 tests/scenarios/run_all.py --env dev

# Run a targeted phase or scenario list (e.g. Phase 2 + T1–T4)
python3 tests/scenarios/run_all.py --env dev --scenarios phase2,t1,t2,t3,t4

# Live execution (non-prod only; requires --confirm)
python3 tests/scenarios/t9_t10_auto_fis_drill.py --env stage --confirm
```

| Test ID | Driver | Primary Pass Criterion |
| --- | --- | --- |
| **Phase 2** | `phase2_switch_flip.py` | DNS moves across vantage points; **0** Route 53 write calls in CloudTrail |
| **T1** | `t1_broken_release.py` | ECS circuit breaker rollback; 0 failover |
| **T2** | `t2_service_failover.py` | `svc-booking` serves via `us-west-2` write forwarding; 0 duplicates |
| **T3** | `t3_planned_switchover.py` | Planned switchover under k6 load; 0 lost bookings, 0 duplicates |
| **T4** | `t4_unplanned_failover.py` | Unplanned Aurora promotion (`allowDataLoss=true`); lost bookings measured |
| **T5** | `t5_msk_unreachable.py` | Kafka-only active-Region move; DNS & Aurora remain in `us-east-1` |
| **T6** | `t6_lambda_outage.py` | FIS Lambda errors; queue-age pages; exactly-once via `svc-worker` fallback |
| **T7** | `t7_bedrock_fault.py` | SSM Bedrock fault pages only; 0 failover; local IDs preserved |
| **T8** | `t8_agentcore_vpce_cut.py` | Conversation resumes in `us-west-2`; AgentCore Memory caught up |
| **T9 + T10** | `t9_t10_auto_fis_drill.py` | Unattended FIS Region drill → auto failover; latch prevents bounce-back |
| **T11** | `t11_failback.py` | Human-gated APP & service failback; 0 data loss; warm standby restored |
| **T12** | `t12_switch_guard.py` | Both-Region OFF pages immediately; guard never flips switches |
| **T13** | `t13_cli_failover.py` | `failover-app.sh` achieves identical end state without Lambda |
| **T14** | `t14_cache_failover.py` | Transparent Aurora fallback until ElastiCache promotion completes |
| **T15 / T16** | `t15_chat_booking_switchover.py`, `t16_voice_booking_switchover.py` | Single booking written in `us-west-2`; chat/voice memory continuity |
| **T17** | `t17_paid_stripe_switchover.py` | 1:1 Stripe-to-Aurora reconciliation; 0 double charges; declines never book |
| **T18** | `t18_temporal_saga_failover.py` | Temporal `BookingSaga` across APP + namespace failover; 0 duplicates, 0 stuck `PENDING` |
| **T19** | `t19_lake_etl_switchover.py` | Standby Flink & Glue trigger started; 0 duplicate rows; `booking_daily` matches `booking_events` |
| **TP5** | `tp5_temporal_namespace_failover.py` | Temporal Cloud namespace failover & clean failback |

---

## 7. Terraform State & Emergency IaC Access (`s3-native` vs `hcp-terraform`)

Runtime failover and failback (`lambdas/runbook/` and `runbooks/*.sh`) **never** invoke Terraform or depend on any IaC state backend. If an operator needs to inspect or apply infrastructure state post-incident, use the backend selected for the environment (see [TERRAFORM_DESIGN.md](TERRAFORM_DESIGN.md)):

### `s3-native` Mode (Default — Recommended)
- State files live in **`us-west-2`** at `s3://<org>-<app_short>-<env>-tfstate-<account_id>/<region>/<layer>/terraform.tfstate` with native S3 lockfiles (`*.tflock`).
- Remains fully accessible during a total `us-east-1` outage with zero external SaaS dependency:
  ```bash
  export AWS_STS_REGIONAL_ENDPOINTS=regional
  make tg-plan ENV=stage STACK=us-west-2/50-failover
  ```
- To inspect or clear an orphaned lock after a crashed CI runner:
  ```bash
  # Inspect lock object in us-west-2
  aws s3 ls "s3://acme-app1-stage-tfstate-${AWS_ACCOUNT_ID_STAGE}/us-west-2/50-failover/" --region us-west-2
  # Prefer Terraform force-unlock with the Lock ID reported by Terragrunt
  terragrunt --working-dir infra/live/stage/us-west-2/50-failover force-unlock <LOCK_ID>
  ```

### `hcp-terraform` Mode (Optional)
- State and locks are stored in HCP Terraform workspaces named `<org>-<app_short>-<env>-<region>-<layer>` (e.g., `acme-app1-stage-us-west-2-50-failover`).
- Supply `IAC_STATE_BACKEND=hcp-terraform`, `HCP_ORGANIZATION`, and `TF_TOKEN_app_terraform_io`:
  ```bash
  export TF_TOKEN_app_terraform_io="<your-hcp-token>"
  make tg-plan ENV=stage STACK=us-west-2/50-failover IAC_STATE_BACKEND=hcp-terraform HCP_ORGANIZATION=<your-hcp-org>
  ```
- Stale workspace locks can be unlocked in the HCP Terraform UI (**Workspace → Settings → Locking**) or via `terragrunt force-unlock`.
