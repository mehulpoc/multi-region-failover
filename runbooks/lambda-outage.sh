#!/usr/bin/env bash
# Lambda Outage Runbook (PROMPT.md Section 4.3 & T6).
# Enables or disables the `svc-worker` SQS fallback consumer (`worker/sqs-fallback`)
# and replays DLQ notices so booking confirmations are delivered exactly once via the
# shared S3 conditional-put notice ledger without triggering Region failover.
#
# Dry-run by default; pass --confirm to mutate AWS.

set -euo pipefail

export AWS_STS_REGIONAL_ENDPOINTS=regional

ORG="${ORG:-acme}"
APP="${APP:-app1}"
ENV_NAME="${ENV_NAME:-dev}"
TARGET_REGION="${TARGET_REGION:-}"
CONFIRM=false

usage() {
  cat <<'EOF'
Usage: runbooks/lambda-outage.sh <enable-fallback|disable-fallback|replay-dlq> [options]

Options:
  --env <env>             Environment (dev|test|qa|stage|prod)
  --region <region>       Target AWS Region experiencing notices Lambda outage (required or TARGET_REGION)
  --org <org>             Org prefix (default: acme)
  --app <app>             Short app ID (default: app1)
  --confirm               Execute mutation (dry-run otherwise)
  -h, --help              Show help
EOF
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 2
fi

COMMAND="$1"
shift
if [[ "$COMMAND" == "-h" || "$COMMAND" == "--help" ]]; then
  usage
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env) ENV_NAME="$2"; shift 2 ;;
    --region) TARGET_REGION="$2"; shift 2 ;;
    --org) ORG="$2"; shift 2 ;;
    --app) APP="$2"; shift 2 ;;
    --confirm) CONFIRM=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "${TARGET_REGION}" ]]; then
  echo "Error: --region (or TARGET_REGION) is required." >&2
  exit 2
fi

SSM_PREFIX="/${ORG}/${APP}/${ENV_NAME}/${TARGET_REGION}"
FALLBACK_PARAM="${SSM_PREFIX}/worker/sqs-fallback"

case "$COMMAND" in
  enable-fallback|disable-fallback)
    VALUE="on"
    if [[ "$COMMAND" == "disable-fallback" ]]; then
      VALUE="off"
    fi
    echo "Mode      : $([[ "$CONFIRM" == "true" ]] && echo "EXECUTE" || echo "DRY-RUN (pass --confirm to apply)")"
    echo "Region    : ${TARGET_REGION}"
    echo "Parameter : ${FALLBACK_PARAM} -> ${VALUE}"
    if [[ "$CONFIRM" != "true" ]]; then
      exit 0
    fi
    aws ssm put-parameter --region "${TARGET_REGION}" --name "${FALLBACK_PARAM}" --type String --value "${VALUE}" --overwrite >/dev/null
    echo "Updated ${FALLBACK_PARAM}=${VALUE}"
    ;;
  replay-dlq)
    echo "Mode      : $([[ "$CONFIRM" == "true" ]] && echo "EXECUTE" || echo "DRY-RUN (pass --confirm to replay)")"
    echo "Region    : ${TARGET_REGION}"
    echo "Action    : Start SQS message move task from notices-dlq -> notices queue"
    if [[ "$CONFIRM" != "true" ]]; then
      exit 0
    fi
    DLQ_URL="$(aws ssm get-parameter --region "${TARGET_REGION}" --name "${SSM_PREFIX}/messaging/notices-dlq-url" --query 'Parameter.Value' --output text)"
    DEST_URL="$(aws ssm get-parameter --region "${TARGET_REGION}" --name "${SSM_PREFIX}/messaging/notices-queue-url" --query 'Parameter.Value' --output text)"
    DLQ_ARN="$(aws sqs get-queue-attributes --region "${TARGET_REGION}" --queue-url "${DLQ_URL}" --attribute-names QueueArn --query 'Attributes.QueueArn' --output text)"
    DEST_ARN="$(aws sqs get-queue-attributes --region "${TARGET_REGION}" --queue-url "${DEST_URL}" --attribute-names QueueArn --query 'Attributes.QueueArn' --output text)"
    aws sqs start-message-move-task --region "${TARGET_REGION}" --source-arn "${DLQ_ARN}" --destination-arn "${DEST_ARN}" >/dev/null
    echo "Started SQS DLQ redrive task from ${DLQ_ARN} to ${DEST_ARN}."
    ;;
  *)
    echo "Error: unknown command '$COMMAND'" >&2
    usage >&2
    exit 2
    ;;
esac
