# Standby-Region Failover Detection: Synthetics Canaries (S1, S2, Self), S3 Heartbeat,
# Deploy Guard (30-min suppression), Silent Paging Alarms & Composite Alarm (Section 4.2).
# Composite alarm invokes failover Lambda directly — NO EventBridge, NO Step Functions!

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id         = data.aws_caller_identity.current.account_id
  bad_periods        = max(2, floor(var.hold_time_seconds / var.canary_period_seconds))
  failover_namespace = "${var.org}/${var.app_short}/${var.env}/Failover"
  canary_bucket_name = "${var.env_prefix}-usw2-canaries-${local.account_id}"
  canary_configs = {
    s1 = {
      name         = substr("${var.app_short}-${var.env}-s1", 0, 21)
      mode         = "s1-journey"
      probe_domain = "use1-probe.${var.public_domain}"
    }
    s2 = {
      name         = substr("${var.app_short}-${var.env}-s2", 0, 21)
      mode         = "s2-readiness"
      probe_domain = "use1-probe.${var.public_domain}"
    }
    self = {
      name         = substr("${var.app_short}-${var.env}-self", 0, 21)
      mode         = "self-canary"
      probe_domain = "usw2-probe.${var.public_domain}"
    }
  }
}

resource "aws_s3_bucket" "canary_artifacts" {
  bucket        = local.canary_bucket_name
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_public_access_block" "canary_artifacts" {
  bucket                  = aws_s3_bucket.canary_artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

data "archive_file" "probe" {
  type        = "zip"
  source_dir  = var.canary_source_dir
  output_path = "${path.module}/.build/${var.env_prefix}-canary-probe.zip"
}

data "aws_iam_policy_document" "canary_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "canary" {
  name               = "${var.env_prefix}-synthetics-canary-role"
  assume_role_policy = data.aws_iam_policy_document.canary_assume.json
}

data "aws_iam_policy_document" "canary" {
  statement {
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:GetBucketLocation", "s3:ListAllMyBuckets", "cloudwatch:PutMetricData", "logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "canary" {
  name   = "${var.env_prefix}-synthetics-canary-policy"
  role   = aws_iam_role.canary.id
  policy = data.aws_iam_policy_document.canary.json
}

resource "aws_synthetics_canary" "probe" {
  for_each = local.canary_configs

  name                 = each.value.name
  artifact_s3_location = "s3://${aws_s3_bucket.canary_artifacts.id}/${each.key}/"
  execution_role_arn   = aws_iam_role.canary.arn
  handler              = "probe.handler"
  zip_file             = data.archive_file.probe.output_path
  runtime_version      = "syn-nodejs-puppeteer-9.1"
  start_canary         = true

  schedule {
    expression = "rate(1 minute)"
  }

  run_config {
    timeout_in_seconds = 45
    memory_in_mb       = 960
    environment_variables = {
      CANARY_MODE  = each.value.mode
      PROBE_DOMAIN = each.value.probe_domain
      SERVICES     = join(",", var.services)
    }
  }
}

# Primary detection alarms (treat_missing_data = notBreaching so missing data NEVER trips composite)
resource "aws_cloudwatch_metric_alarm" "s1" {
  alarm_name          = "${var.env_prefix}-s1-journey"
  alarm_description   = "S1 primary journey canary failed"
  namespace           = "CloudWatchSynthetics"
  metric_name         = "SuccessPercent"
  statistic           = "Average"
  period              = var.canary_period_seconds
  evaluation_periods  = local.bad_periods
  threshold           = 50
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    CanaryName = aws_synthetics_canary.probe["s1"].name
  }
}

resource "aws_cloudwatch_metric_alarm" "s2" {
  alarm_name          = "${var.env_prefix}-s2-readiness"
  alarm_description   = "S2 primary readiness sweep failed (ingress or >= 3 services unready)"
  namespace           = "CloudWatchSynthetics"
  metric_name         = "SuccessPercent"
  statistic           = "Average"
  period              = var.canary_period_seconds
  evaluation_periods  = local.bad_periods
  threshold           = 50
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    CanaryName = aws_synthetics_canary.probe["s2"].name
  }
}

resource "aws_cloudwatch_metric_alarm" "s3" {
  alarm_name          = "${var.env_prefix}-s3-heartbeat"
  alarm_description   = "S3 booking.heartbeat age on standby Aurora secondary breached threshold"
  namespace           = local.failover_namespace
  metric_name         = "HeartbeatAgeSeconds"
  statistic           = "Maximum"
  period              = var.canary_period_seconds
  evaluation_periods  = local.bad_periods
  threshold           = 90
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    App = var.app_short
  }
}

resource "aws_cloudwatch_metric_alarm" "self_canary" {
  alarm_name          = "${var.env_prefix}-self-canary"
  alarm_description   = "Standby self-canary failed (blocks automatic failover if standby is unhealthy)"
  namespace           = "CloudWatchSynthetics"
  metric_name         = "SuccessPercent"
  statistic           = "Average"
  period              = var.canary_period_seconds
  evaluation_periods  = 2
  threshold           = 50
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.paging_topic_arn]

  dimensions = {
    CanaryName = aws_synthetics_canary.probe["self"].name
  }
}

# 30-minute Deploy-Suppression Guard (Section 4.2 & 5.3)
resource "aws_cloudwatch_metric_alarm" "deploy_guard" {
  alarm_name          = "${var.env_prefix}-deploy-guard"
  alarm_description   = "Suppresses automatic failover for 30 min after tools/deploy-mark.sh emits DeploymentStarted"
  namespace           = local.failover_namespace
  metric_name         = "DeploymentStarted"
  statistic           = "Sum"
  period              = 1800
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    App = var.app_short
  }
}

# Separate *-silent operator paging alarms (never connected to composite)
resource "aws_cloudwatch_metric_alarm" "canary_silent" {
  for_each = local.canary_configs

  alarm_name          = "${var.env_prefix}-${each.key}-silent"
  alarm_description   = "Pages operators if canary ${each.key} stops emitting telemetry (never triggers failover)"
  namespace           = "CloudWatchSynthetics"
  metric_name         = "SuccessPercent"
  statistic           = "SampleCount"
  period              = 300
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [var.paging_topic_arn]

  dimensions = {
    CanaryName = aws_synthetics_canary.probe[each.key].name
  }
}

# Section 4.2 Composite Alarm: (2 of S1, S2, S3 in ALARM) AND NOT self-canary AND NOT deploy-guard
# Directly invokes failover Lambda (NO EventBridge, NO Step Functions).
resource "aws_cloudwatch_composite_alarm" "region_impaired" {
  alarm_name        = "${var.env_prefix}-region-impaired"
  alarm_description = "Triggers automatic standby failover when >=2 of (S1,S2,S3) alarm while standby is healthy and no deploy is in progress."

  alarm_rule = join(" ", [
    "((ALARM(\"${aws_cloudwatch_metric_alarm.s1.alarm_name}\") AND ALARM(\"${aws_cloudwatch_metric_alarm.s2.alarm_name}\"))",
    "OR (ALARM(\"${aws_cloudwatch_metric_alarm.s1.alarm_name}\") AND ALARM(\"${aws_cloudwatch_metric_alarm.s3.alarm_name}\"))",
    "OR (ALARM(\"${aws_cloudwatch_metric_alarm.s2.alarm_name}\") AND ALARM(\"${aws_cloudwatch_metric_alarm.s3.alarm_name}\")))",
    "AND NOT ALARM(\"${aws_cloudwatch_metric_alarm.self_canary.alarm_name}\")",
    "AND NOT ALARM(\"${aws_cloudwatch_metric_alarm.deploy_guard.alarm_name}\")",
  ])

  alarm_actions = [
    var.failover_lambda_arn,
    var.paging_topic_arn,
  ]
}
