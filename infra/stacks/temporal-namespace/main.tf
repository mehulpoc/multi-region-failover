# Multi-Region Temporal Cloud Namespace & Warm-Standby Worker Polling Gates
# (PROMPT.md Section 1.3, 1.5, 2.2, 4.1 & Milestone 5).

locals {
  namespace_name     = "${var.org}-${var.app_short}-${var.env}"
  primary_tc_region  = "aws-${var.primary_region}"
  standby_tc_region  = "aws-${var.standby_region}"
  primary_ssm_prefix = "/${var.org}/${var.app_short}/${var.env}/${var.primary_region}"
  standby_ssm_prefix = "/${var.org}/${var.app_short}/${var.env}/${var.standby_region}"
  recovery_window    = contains(["stage", "prod"], var.env) ? 30 : 0
}

resource "temporalcloud_namespace" "this" {
  count = var.enabled ? 1 : 0

  name           = local.namespace_name
  regions        = [local.primary_tc_region, local.standby_tc_region]
  retention_days = var.retention_days
  api_key_auth   = true
}

# Replicated Secrets Manager secret consumed by 40-application (Section 3.3 #1).
resource "aws_secretsmanager_secret" "temporal" {
  provider = aws.primary
  count    = var.enabled && var.create_temporal_secret ? 1 : 0

  name                    = "${var.org}/${var.app_short}/${var.env}/temporal"
  description             = "Temporal Cloud multi-region namespace connection config & API key"
  recovery_window_in_days = local.recovery_window

  replica {
    region = var.standby_region
  }
}

resource "aws_secretsmanager_secret_version" "temporal" {
  provider = aws.primary
  count    = var.enabled && var.create_temporal_secret ? 1 : 0

  secret_id = aws_secretsmanager_secret.temporal[0].id
  secret_string = jsonencode({
    namespace      = temporalcloud_namespace.this[0].id
    endpoint       = temporalcloud_namespace.this[0].endpoints.grpc_address
    active_region  = local.primary_tc_region
    standby_region = local.standby_tc_region
    task_queues = {
      booking_saga = "mr-booking-saga"
      followups    = "mr-followups"
    }
    api_key = "REPLACE_WITH_TEMPORAL_CLOUD_API_KEY"
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}

# Runtime operational flags controlling warm-standby worker suspendPolling (Section 1.5 & 2.2).
resource "aws_ssm_parameter" "primary_workers_temporal" {
  provider = aws.primary
  count    = var.enabled ? 1 : 0

  name  = "${local.primary_ssm_prefix}/workers/temporal"
  type  = "String"
  value = "on"

  lifecycle {
    ignore_changes = [value]
  }
}

resource "aws_ssm_parameter" "standby_workers_temporal" {
  provider = aws.standby
  count    = var.enabled ? 1 : 0

  name  = "${local.standby_ssm_prefix}/workers/temporal"
  type  = "String"
  value = "off"

  lifecycle {
    ignore_changes = [value]
  }
}

# Standby control-plane discovery parameters for failover/failback runbook (Section 4.3).
resource "aws_ssm_parameter" "namespace_id" {
  provider = aws.standby
  count    = var.enabled ? 1 : 0

  name  = "${local.standby_ssm_prefix}/temporal/namespace-id"
  type  = "String"
  value = temporalcloud_namespace.this[0].id
}

resource "aws_ssm_parameter" "grpc_endpoint" {
  provider = aws.standby
  count    = var.enabled ? 1 : 0

  name  = "${local.standby_ssm_prefix}/temporal/grpc-endpoint"
  type  = "String"
  value = temporalcloud_namespace.this[0].endpoints.grpc_address
}
