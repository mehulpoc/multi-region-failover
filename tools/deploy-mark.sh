#!/usr/bin/env bash
# Emits the DeploymentStarted CloudWatch metric in the standby Region (us-west-2)
# to suppress automatic failover for 30 minutes during planned primary-Region rollouts
# (Section 4.2 & Section 5.3).
#
# Dry-run by default; pass --confirm to emit the metric.

set -euo pipefail

export AWS_STS_REGIONAL_ENDPOINTS=regional

ORG="${ORG:-acme}"
APP="${APP:-app1}"
ENV_NAME="${ENV_NAME:-dev}"
STANDBY_REGION="${STANDBY_REGION:-us-west-2}"
CONFIRM=false

usage() {
  cat <<'EOF'
Usage: tools/deploy-mark.sh [options]

Options:
  --env <env>             Environment (dev|test|qa|stage|prod). Default: dev
  --org <org>             Organization prefix. Default: acme
  --app <app>             Short app identifier. Default: app1
  --standby-region <reg>  Control-plane Region. Default: us-west-2
  --confirm               Emit CloudWatch metric (dry-run otherwise)
  -h, --help              Show this help text
EOF
}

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

NAMESPACE="${ORG}/${APP}/${ENV_NAME}/Failover"
METRIC_NAME="DeploymentStarted"

echo "Mode      : $([[ "$CONFIRM" == "true" ]] && echo "EXECUTE" || echo "DRY-RUN (pass --confirm to emit)")"
echo "Region    : ${STANDBY_REGION}"
echo "Namespace : ${NAMESPACE}"
echo "Metric    : ${METRIC_NAME}=1 (Dimension: App=${APP})"

if [[ "$CONFIRM" != "true" ]]; then
  exit 0
fi

aws cloudwatch put-metric-data \
  --region "${STANDBY_REGION}" \
  --namespace "${NAMESPACE}" \
  --metric-name "${METRIC_NAME}" \
  --dimensions "Name=App,Value=${APP}" \
  --value 1 \
  --unit Count

echo "Emitted ${METRIC_NAME}=1 to ${NAMESPACE} in ${STANDBY_REGION} (30-min deploy-guard active)."
