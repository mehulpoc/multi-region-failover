# Standby-Region CloudWatch Failover & Drill-Readiness Dashboard (Section 3.2).

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  namespace  = "${var.org}/${var.app_short}/${var.env}/Failover"
}

resource "aws_cloudwatch_dashboard" "failover" {
  dashboard_name = "${var.env_prefix}-failover-readiness"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "alarm"
        x      = 0
        y      = 0
        width  = 12
        height = 4
        properties = {
          title = "Failover Detection & Composite Alarm (${var.region})"
          alarms = [
            "arn:aws:cloudwatch:${var.region}:${local.account_id}:alarm:${var.composite_alarm_name}",
            "arn:aws:cloudwatch:${var.region}:${local.account_id}:alarm:${var.env_prefix}-self-canary",
            "arn:aws:cloudwatch:${var.region}:${local.account_id}:alarm:${var.env_prefix}-deploy-guard",
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 4
        properties = {
          title  = "Failover Runbook Lambda Invocations & Errors"
          region = var.region
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", var.failover_lambda_name],
            [".", "Errors", ".", "."],
          ]
          stat   = "Sum"
          period = 60
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 4
        width  = 12
        height = 4
        properties = {
          title  = "Aurora Heartbeat Age & Nightly DrillReady Status"
          region = var.region
          metrics = [
            [local.namespace, "HeartbeatAgeSeconds", "App", var.app_short],
            [local.namespace, "DrillReady", "App", var.app_short],
          ]
          stat   = "Maximum"
          period = 60
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 4
        width  = 12
        height = 4
        properties = {
          title  = "Deploy-Suppression Guard (DeploymentStarted)"
          region = var.region
          metrics = [
            [local.namespace, "DeploymentStarted", "App", var.app_short],
          ]
          stat   = "Sum"
          period = 300
        }
      },
    ]
  })
}
