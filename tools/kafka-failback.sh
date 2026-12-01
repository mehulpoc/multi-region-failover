#!/usr/bin/env bash
# Operator CLI to manage reverse MSK Replicator readiness before human-gated failback
# (PROMPT.md Section 2.2, Section 4.3 & Milestone 4).
#
# Sets /<ORG>/<APP>/<ENV>/us-west-2/kafka/failback-ready = true|false in standby SSM.
# Dry-run by default; pass --confirm to mutate SSM.

set -euo pipefail

export AWS_STS_REGIONAL_ENDPOINTS=regional

ORG="${ORG:-acme}"
APP="${APP:-app1}"
ENV_NAME="${ENV_NAME:-dev}"
STANDBY_REGION="${STANDBY_REGION:-us-west-2}"
CONFIRM=false

usage() {
  cat <<'EOF'
Usage: tools/kafka-failback.sh <status|mark-ready|reset> [options]

Commands:
  status       Read current kafka/failback-ready SSM gate in standby Region
  mark-ready   Set kafka/failback-ready=true after confirming reverse MSK Replicator lag is 0
  reset        Set kafka/failback-ready=false after failback completes

Options:
  --env <env>             Environment (dev|test|qa|stage|prod). Default: dev
  --org <org>             Organization prefix. Default: acme
  --app <app>             Short app identifier. Default: app1
  --standby-region <reg>  Standby control-plane Region. Default: us-west-2
  --confirm               Execute SSM mutation (dry-run otherwise)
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
    --org) ORG="$2"; shift 2 ;;
    --app) APP="$2"; shift 2 ;;
    --standby-region) STANDBY_REGION="$2"; shift 2 ;;
    --confirm) CONFIRM=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$ENV_NAME" in
  dev|test|qa|stage|prod) ;;
  *) echo "Error: invalid --env '$ENV_NAME'" >&2; exit 2 ;;
esac

PARAM_NAME="/${ORG}/${APP}/${ENV_NAME}/${STANDBY_REGION}/kafka/failback-ready"

case "$COMMAND" in
  status)
    echo "Region    : ${STANDBY_REGION}"
    echo "Parameter : ${PARAM_NAME}"
    aws ssm get-parameter --region "${STANDBY_REGION}" --name "${PARAM_NAME}" --query 'Parameter.Value' --output text
    ;;
  mark-ready|reset)
    VALUE="true"
    if [[ "$COMMAND" == "reset" ]]; then
      VALUE="false"
    fi
    echo "Mode      : $([[ "$CONFIRM" == "true" ]] && echo "EXECUTE" || echo "DRY-RUN (pass --confirm to apply)")"
    echo "Region    : ${STANDBY_REGION}"
    echo "Parameter : ${PARAM_NAME}"
    echo "Value     : ${VALUE}"
    if [[ "$CONFIRM" != "true" ]]; then
      exit 0
    fi
    aws ssm put-parameter \
      --region "${STANDBY_REGION}" \
      --name "${PARAM_NAME}" \
      --type String \
      --value "${VALUE}" \
      --overwrite >/dev/null
    echo "Updated ${PARAM_NAME}=${VALUE} in ${STANDBY_REGION}."
    ;;
  *)
    echo "Error: unknown command '$COMMAND'" >&2
    usage >&2
    exit 2
    ;;
esac
