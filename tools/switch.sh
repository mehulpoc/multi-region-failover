#!/usr/bin/env bash
# Operator CLI for inspecting and flipping S3 failover switches (Section 1.1).
#
# Architectural invariants enforced:
#   - Cross-Region switch placement:
#       * us-east-1 switches live in the us-west-2 switch bucket
#       * us-west-2 switches live in the us-east-1 switch bucket
#   - Never calls Route 53 APIs (traffic moves solely via inverted S3 switch health checks).
#   - Dry-run by default for any mutating operation; requires --confirm (plus --allow-state-on for ON).
#   - Always uses regional STS endpoints (AWS_STS_REGIONAL_ENDPOINTS=regional).

set -euo pipefail

export AWS_STS_REGIONAL_ENDPOINTS=regional

ORG="${ORG:-acme}"
APP="${APP:-app1}"
ENV_NAME="${ENV_NAME:-dev}"
PRIMARY_REGION="${PRIMARY_REGION:-us-east-1}"
STANDBY_REGION="${STANDBY_REGION:-us-west-2}"
TARGET_REGION="${PRIMARY_REGION}"
SERVICE=""
BUCKET=""
REASON="manual-operator-action"
ACTOR="${USER:-operator}"
VERSION_OVERRIDE=""
CONFIRM=false
ALLOW_STATE_ON=false

usage() {
  cat <<'EOF'
Usage: tools/switch.sh <command> [options]

Commands:
  status         Read current switch object payload from S3
  off            Write STATE=OFF to the target switch (triggers failover; dry-run unless --confirm)
  on             Write STATE=ON to the target switch (failback only; requires --allow-state-on --confirm)
  latch-status   Read latch/<app> from the standby switch bucket
  active-region  Read active-region/<app> from the standby switch bucket

Options:
  --env <env>                  Environment (dev|test|qa|stage|prod). Default: dev
  --org <org>                  Organization prefix. Default: acme
  --app <app>                  Short app identifier. Default: app1
  --target-region <region>     Region whose switch is targeted (us-east-1|us-west-2). Default: us-east-1
  --service <svc>              Optional microservice name for service-scope switch (e.g., svc-booking)
  --bucket <bucket>            Explicit S3 switch bucket name (overrides SSM/env resolution)
  --reason <text>              Audit reason embedded in switch payload
  --actor <name>               Audit actor embedded in switch payload
  --version <int>              Explicit integer version (otherwise auto-increments current v+1)
  --confirm                    Execute S3 mutation (without this flag, prints dry-run plan only)
  --allow-state-on             Explicit safeguard required for 'on' command
  -h, --help                   Show this help text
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
    --target-region) TARGET_REGION="$2"; shift 2 ;;
    --service) SERVICE="$2"; shift 2 ;;
    --bucket) BUCKET="$2"; shift 2 ;;
    --reason) REASON="$2"; shift 2 ;;
    --actor) ACTOR="$2"; shift 2 ;;
    --version) VERSION_OVERRIDE="$2"; shift 2 ;;
    --confirm) CONFIRM=true; shift ;;
    --allow-state-on) ALLOW_STATE_ON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$ENV_NAME" in
  dev|test|qa|stage|prod) ;;
  *) echo "Error: --env must be one of dev|test|qa|stage|prod (got '$ENV_NAME')" >&2; exit 2 ;;
esac

# Cross-Region switch bucket placement (Section 1.1):
#   us-east-1 switches -> us-west-2 bucket
#   us-west-2 switches -> us-east-1 bucket
resolve_bucket_region() {
  local target="$1"
  if [[ "$target" == "$PRIMARY_REGION" ]]; then
    echo "$STANDBY_REGION"
  elif [[ "$target" == "$STANDBY_REGION" ]]; then
    echo "$PRIMARY_REGION"
  else
    echo "Error: unsupported --target-region '$target' (expected $PRIMARY_REGION or $STANDBY_REGION)" >&2
    exit 2
  fi
}

BUCKET_REGION="$(resolve_bucket_region "$TARGET_REGION")"

resolve_object_key() {
  case "$COMMAND" in
    status|off|on)
      if [[ -n "$SERVICE" ]]; then
        echo "switch/${APP}/${SERVICE}/${TARGET_REGION}"
      else
        echo "switch/${APP}/${TARGET_REGION}"
      fi
      ;;
    latch-status)
      echo "latch/${APP}"
      ;;
    active-region)
      echo "active-region/${APP}"
      ;;
    *)
      echo "Error: unknown command '$COMMAND'" >&2
      usage >&2
      exit 2
      ;;
  esac
}

OBJECT_KEY="$(resolve_object_key)"

resolve_bucket_name() {
  if [[ -n "$BUCKET" ]]; then
    echo "$BUCKET"
    return 0
  fi

  if [[ "$BUCKET_REGION" == "$STANDBY_REGION" && -n "${SWITCH_BUCKET_USW2:-}" ]]; then
    echo "$SWITCH_BUCKET_USW2"
    return 0
  fi
  if [[ "$BUCKET_REGION" == "$PRIMARY_REGION" && -n "${SWITCH_BUCKET_USE1:-}" ]]; then
    echo "$SWITCH_BUCKET_USE1"
    return 0
  fi

  # Discover via SSM Parameter Store contract in the bucket's Region (never touching dead Region).
  local ssm_key="/${ORG}/${APP}/${ENV_NAME}/${BUCKET_REGION}/switches/bucket-name"
  if command -v aws >/dev/null 2>&1; then
    local discovered
    if discovered="$(aws ssm get-parameter --region "$BUCKET_REGION" --name "$ssm_key" --query 'Parameter.Value' --output text 2>/dev/null)"; then
      if [[ -n "$discovered" && "$discovered" != "None" ]]; then
        echo "$discovered"
        return 0
      fi
    fi
  fi

  echo "<unresolved-bucket-in-${BUCKET_REGION}:pass --bucket or set SSM ${ssm_key}>"
}

BUCKET_NAME="$(resolve_bucket_name)"

read_current_payload() {
  aws s3api get-object \
    --region "$BUCKET_REGION" \
    --bucket "$BUCKET_NAME" \
    --key "$OBJECT_KEY" \
    /dev/stdout 2>/dev/null || true
}

extract_next_version() {
  local current="$1"
  if [[ -n "$VERSION_OVERRIDE" ]]; then
    if ! [[ "$VERSION_OVERRIDE" =~ ^[0-9]+$ ]]; then
      echo "Error: --version must be a non-negative integer" >&2
      exit 2
    fi
    echo "$VERSION_OVERRIDE"
    return 0
  fi

  if [[ "$current" =~ \;v=([0-9]+) ]]; then
    echo $(( BASH_REMATCH[1] + 1 ))
  else
    echo 1
  fi
}

sanitize_field() {
  # Strip semicolons and newlines to keep the key=value;... wire format unambiguous.
  printf '%s' "$1" | tr ';\r\n' '___'
}

case "$COMMAND" in
  status|latch-status|active-region)
    echo "Bucket Region : ${BUCKET_REGION}"
    echo "Bucket        : ${BUCKET_NAME}"
    echo "Key           : ${OBJECT_KEY}"
    if [[ "$BUCKET_NAME" == \<unresolved* ]]; then
      echo "Error: could not resolve switch bucket. Pass --bucket <name> or configure AWS credentials." >&2
      exit 1
    fi
    PAYLOAD="$(read_current_payload)"
    if [[ -z "$PAYLOAD" ]]; then
      echo "Payload       : <not found>"
      exit 1
    fi
    echo "Payload       : ${PAYLOAD}"
    ;;

  off|on)
    if [[ "$COMMAND" == "on" && "$ALLOW_STATE_ON" != "true" ]]; then
      echo "Refused: writing STATE=ON requires --allow-state-on (failback is human-gated)." >&2
      exit 1
    fi

    STATE_VALUE="OFF"
    if [[ "$COMMAND" == "on" ]]; then
      STATE_VALUE="ON"
    fi

    CURRENT_PAYLOAD=""
    if [[ "$CONFIRM" == "true" && "$BUCKET_NAME" != \<unresolved* ]]; then
      CURRENT_PAYLOAD="$(read_current_payload)"
    fi

    NEXT_VERSION="$(extract_next_version "$CURRENT_PAYLOAD")"
    TIMESTAMP="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
    SAFE_ACTOR="$(sanitize_field "$ACTOR")"
    SAFE_REASON="$(sanitize_field "$REASON")"
    PAYLOAD="STATE=${STATE_VALUE};v=${NEXT_VERSION};by=${SAFE_ACTOR};at=${TIMESTAMP};reason=${SAFE_REASON}"

    echo "Mode          : $([[ "$CONFIRM" == "true" ]] && echo "EXECUTE" || echo "DRY-RUN (pass --confirm to apply)")"
    echo "Target Region : ${TARGET_REGION}"
    echo "Bucket Region : ${BUCKET_REGION} (cross-Region switch placement)"
    echo "Bucket        : ${BUCKET_NAME}"
    echo "Key           : ${OBJECT_KEY}"
    echo "Payload       : ${PAYLOAD}"

    if [[ "$CONFIRM" != "true" ]]; then
      exit 0
    fi

    if [[ "$BUCKET_NAME" == \<unresolved* ]]; then
      echo "Error: cannot execute write without a resolved switch bucket (pass --bucket)." >&2
      exit 1
    fi

    TMP_FILE="$(mktemp)"
    trap 'rm -f "$TMP_FILE"' EXIT
    printf '%s' "$PAYLOAD" > "$TMP_FILE"

    aws s3api put-object \
      --region "$BUCKET_REGION" \
      --bucket "$BUCKET_NAME" \
      --key "$OBJECT_KEY" \
      --body "$TMP_FILE" \
      --content-type "text/plain; charset=utf-8" \
      --cache-control "no-store" >/dev/null

    echo "Updated s3://${BUCKET_NAME}/${OBJECT_KEY} in ${BUCKET_REGION}."
    ;;
esac
