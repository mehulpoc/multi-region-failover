# Standby-Region Failover & Failback Runbook Lambdas (Section 1.2 & 4.3).
# Enforces IAM-layer Static Stability:
#   - Explicit Deny for aws:RequestedRegion != var.standby_region
#   - Explicit Deny on ALL Route 53, ARC, Global Accelerator, EventBridge, and Step Functions actions

data "archive_file" "runbook" {
  type        = "zip"
  source_dir  = var.source_dir
  output_path = "${path.module}/.build/${var.env_prefix}-runbook.zip"
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "runbook" {
  name               = "${var.env_prefix}-runbook-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "runbook" {
  statement {
    sid    = "AllowStandbyFailoverAndFailbackOperations"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:ListBucket",
      "rds:Describe*",
      "rds:FailoverGlobalCluster",
      "rds:SwitchoverGlobalCluster",
      "ecs:Describe*",
      "ecs:UpdateService",
      "elasticache:Describe*",
      "elasticache:FailoverGlobalReplicationGroup",
      "kinesisanalytics:Describe*",
      "kinesisanalytics:StartApplication",
      "kinesisanalytics:StopApplication",
      "glue:GetTrigger",
      "glue:StartTrigger",
      "glue:StopTrigger",
      "lambda:GetEventSourceMapping",
      "lambda:UpdateEventSourceMapping",
      "lambda:InvokeFunction",
      "ssm:GetParameter*",
      "ssm:PutParameter",
      "sns:Publish",
      "cloudwatch:DescribeAlarms",
      "cloudwatch:GetMetricStatistics",
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["*"]
  }

  # Mandatory Constraint #2: Explicit IAM Deny on all Route 53, ARC, Global Accelerator, EventBridge & Step Functions.
  statement {
    sid    = "StaticStabilityDenyRoute53ArcAndForbiddenOrchestrators"
    effect = "Deny"
    actions = [
      "route53:*",
      "route53domains:*",
      "route53-recovery-control-config:*",
      "route53-recovery-cluster:*",
      "route53-recovery-readiness:*",
      "globalaccelerator:*",
      "events:*",
      "scheduler:*",
      "states:*",
    ]
    resources = ["*"]
  }

  # Mandatory Constraint #2: Explicit IAM Deny for any API call targeting a Region other than standby_region.
  statement {
    sid       = "StaticStabilityDenyNonStandbyRegions"
    effect    = "Deny"
    actions   = ["*"]
    resources = ["*"]

    condition {
      test     = "StringNotEquals"
      variable = "aws:RequestedRegion"
      values   = [var.standby_region]
    }
  }
}

resource "aws_iam_role_policy" "runbook" {
  name   = "${var.env_prefix}-runbook-static-stability-policy"
  role   = aws_iam_role.runbook.id
  policy = data.aws_iam_policy_document.runbook.json
}

resource "aws_cloudwatch_log_group" "failover" {
  name              = "/aws/lambda/${var.env_prefix}-failover"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_cloudwatch_log_group" "failback" {
  name              = "/aws/lambda/${var.env_prefix}-failback"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

locals {
  common_env = {
    AWS_STS_REGIONAL_ENDPOINTS = "regional"
    ORG                        = var.org
    APP_SHORT                  = var.app_short
    ENV_NAME                   = var.env
    PRIMARY_REGION             = var.primary_region
    STANDBY_REGION             = var.standby_region
    SWITCH_BUCKET              = var.primary_switch_bucket_name
    PAGING_TOPIC_ARN           = var.paging_topic_arn
    GLOBAL_CLUSTER_ID          = var.global_cluster_id
    STANDBY_DB_CLUSTER_ARN     = var.standby_db_cluster_arn
    STANDBY_RDS_PROXY_ENDPOINT = var.standby_rds_proxy_endpoint
    ECS_CLUSTER_NAME           = var.ecs_cluster_name
    ECS_ACTIVE_DESIRED         = tostring(var.ecs_active_desired)
    ECS_STANDBY_DESIRED        = tostring(var.ecs_standby_desired)
    NOTICES_ESM_UUID           = var.notices_esm_uuid
    SERVICES                   = join(",", var.services)
  }
}

resource "aws_lambda_function" "failover" {
  function_name    = "${var.env_prefix}-failover"
  role             = aws_iam_role.runbook.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "failover.lambda_handler"
  filename         = data.archive_file.runbook.output_path
  source_code_hash = data.archive_file.runbook.output_base64sha256
  timeout          = 300
  memory_size      = 512

  environment {
    variables = local.common_env
  }

  depends_on = [aws_cloudwatch_log_group.failover, aws_iam_role_policy.runbook]
}

resource "aws_lambda_function" "failback" {
  function_name    = "${var.env_prefix}-failback"
  role             = aws_iam_role.runbook.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "failback.lambda_handler"
  filename         = data.archive_file.runbook.output_path
  source_code_hash = data.archive_file.runbook.output_base64sha256
  timeout          = 300
  memory_size      = 512

  environment {
    variables = local.common_env
  }

  depends_on = [aws_cloudwatch_log_group.failback, aws_iam_role_policy.runbook]
}

# Section 1.3: Direct CloudWatch composite alarm -> failover Lambda invocation (NO EventBridge).
resource "aws_lambda_permission" "allow_cloudwatch_alarm" {
  statement_id  = "AllowCloudWatchAlarmDirectInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.failover.function_name
  principal     = "lambda.alarms.cloudwatch.amazonaws.com"
}

# Section 1.4 & 2.2: SSM auto-failover kill switch
resource "aws_ssm_parameter" "auto_failover" {
  name  = "${var.ssm_prefix}/runbook/auto-failover"
  type  = "String"
  value = tostring(var.auto_failover_armed)

  lifecycle {
    ignore_changes = [value]
  }
}
