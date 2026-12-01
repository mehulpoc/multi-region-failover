#!/usr/bin/env bash
# Break-Glass CLI Failover Fallback (PROMPT.md Section 4.3 & T13).
# Executes the exact same Python failover engine (`lambdas/runbook/failover.py`)
# by assuming the break-glass operator role via regional STS with an explicit
# session policy denying non-standby Regions and all Route 53 / ARC APIs.
#
# Dry-run by default; pass --confirm to execute.

set -euo pipefail

export AWS_STS_REGIONAL_ENDPOINTS=regional

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ENV_NAME="${ENV_NAME:-dev}"
SCOPE="app"
SERVICE=""
PLANNED=false
ALLOW_DATA_LOSS=false
CONFIRM=false
OPERATOR_ROLE_ARN="${OPERATOR_ROLE_ARN:-}"
STANDBY_REGION="${STANDBY_REGION:-}"
PRIMARY_REGION="${PRIMARY_REGION:-}"

usage() {
  cat <<'EOF'
Usage: runbooks/failover-app.sh [options]

Options:
  --env <env>                  Environment (dev|test|qa|stage|prod)
  --standby-region <region>    Control-plane standby Region (required or env STANDBY_REGION)
  --primary-region <region>    Primary Region identifier (required or env PRIMARY_REGION)
  --role-arn <arn>             Break-glass operator IAM role ARN (or env OPERATOR_ROLE_ARN)
  --scope <app|service>        Failover scope (default: app)
  --service <svc>              Target microservice when --scope service
  --planned                    Zero-data-loss planned switchover
  --allow-data-loss            Explicitly permit unplanned failover data loss
  --confirm                    Assume role and execute failover (dry-run otherwise)
  -h, --help                   Show help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env) ENV_NAME="$2"; shift 2 ;;
    --standby-region) STANDBY_REGION="$2"; shift 2 ;;
    --primary-region) PRIMARY_REGION="$2"; shift 2 ;;
    --role-arn) OPERATOR_ROLE_ARN="$2"; shift 2 ;;
    --scope) SCOPE="$2"; shift 2 ;;
    --service) SERVICE="$2"; shift 2 ;;
    --planned) PLANNED=true; shift ;;
    --allow-data-loss) ALLOW_DATA_LOSS=true; shift ;;
    --confirm) CONFIRM=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "${STANDBY_REGION}" || -z "${PRIMARY_REGION}" ]]; then
  echo "Error: --standby-region and --primary-region (or env vars) are required." >&2
  exit 2
fi

SESSION_POLICY="{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"*\",\"Resource\":\"*\"},{\"Effect\":\"Deny\",\"Action\":[\"route53:*\",\"route53domains:*\",\"route53-recovery-control-config:*\",\"globalaccelerator:*\"],\"Resource\":\"*\"},{\"Effect\":\"Deny\",\"Action\":\"*\",\"Resource\":\"*\",\"Condition\":{\"StringNotEquals\":{\"aws:RequestedRegion\":\"${STANDBY_REGION}\"}}}]}" # static-stability-guard

echo "Mode           : $([[ "$CONFIRM" == "true" ]] && echo "EXECUTE" || echo "DRY-RUN (pass --confirm to execute)")"
echo "Environment    : ${ENV_NAME}"
echo "Standby Region : ${STANDBY_REGION} (AWS_STS_REGIONAL_ENDPOINTS=regional)"
echo "Scope          : ${SCOPE} ${SERVICE}"
echo "Planned        : ${PLANNED} | AllowDataLoss: ${ALLOW_DATA_LOSS}"

if [[ "$CONFIRM" != "true" ]]; then
  exit 0
fi

if [[ -n "${OPERATOR_ROLE_ARN}" ]]; then
  CREDS="$(aws sts assume-role \
    --region "${STANDBY_REGION}" \
    --role-arn "${OPERATOR_ROLE_ARN}" \
    --role-session-name "cli-failover-${ENV_NAME}" \
    --policy "${SESSION_POLICY}" \
    --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' \
    --output text)"
  read -r AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN <<< "${CREDS}"
  export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
fi

export AWS_REGION="${STANDBY_REGION}"
export STANDBY_REGION PRIMARY_REGION ENV_NAME

ARGS=(--scope "${SCOPE}" --actor "cli-${USER:-operator}")
if [[ -n "${SERVICE}" ]]; then ARGS+=(--service "${SERVICE}"); fi
if [[ "$PLANNED" == "true" ]]; then ARGS+=(--planned); fi
if [[ "$ALLOW_DATA_LOSS" == "true" ]]; then ARGS+=(--allow-data-loss); fi

exec python3 "${REPO_ROOT}/lambdas/runbook/failover.py" "${ARGS[@]}"
