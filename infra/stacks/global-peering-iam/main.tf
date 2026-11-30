data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

module "vpc_peering" {
  source = "../../modules/vpc-peering"
  providers = {
    aws.primary = aws.primary
    aws.standby = aws.standby
  }

  name                    = var.env_prefix
  primary_vpc_id          = var.primary_vpc_id
  primary_vpc_cidr        = var.primary_vpc_cidr
  primary_route_table_ids = var.primary_private_route_table_ids
  standby_vpc_id          = var.standby_vpc_id
  standby_vpc_cidr        = var.standby_vpc_cidr
  standby_route_table_ids = var.standby_private_route_table_ids
}

module "budget" {
  source = "../../modules/budget"

  name              = "${var.env_prefix}-monthly-cost"
  monthly_limit_usd = var.monthly_budget_usd
  alert_emails      = [var.alert_email]
}

# -----------------------------------------------------------------------------
# Break-Glass Failover Operator IAM Role (Section 1.2 & Section 4.3 T13):
#   - Assumed via regional STS endpoint (AWS_STS_REGIONAL_ENDPOINTS=regional)
#   - Enforces explicit IAM Deny on ALL Route 53 / ARC / Global Accelerator actions
#   - Enforces explicit IAM Deny when aws:RequestedRegion != standby_region
# -----------------------------------------------------------------------------

data "aws_iam_policy_document" "operator_assume" {
  statement {
    sid     = "AllowAccountOperatorsAssumeRole"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root"]
    }

    dynamic "condition" {
      for_each = var.operator_mfa_required ? [1] : []
      content {
        test     = "Bool"
        variable = "aws:MultiFactorAuthPresent"
        values   = ["true"]
      }
    }
  }
}

data "aws_iam_policy_document" "operator_permissions" {
  statement {
    sid    = "AllowStandbyControlPlaneOperations"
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
      "cloudwatch:Get*",
      "cloudwatch:Describe*",
      "cloudwatch:PutMetricData",
      "synthetics:Get*",
      "synthetics:Describe*",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "StaticStabilityDenyRoute53AndArc"
    effect = "Deny"
    actions = [
      "route53:*",
      "route53domains:*",
      "route53-recovery-control-config:*",
      "route53-recovery-cluster:*",
      "route53-recovery-readiness:*",
      "globalaccelerator:*",
    ]
    resources = ["*"]
  }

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

resource "aws_iam_role" "break_glass_operator" {
  name                 = "${var.env_prefix}-break-glass-operator"
  description          = "Break-glass CLI failover/failback operator role pinned to standby Region with Route 53 Deny"
  assume_role_policy   = data.aws_iam_policy_document.operator_assume.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "break_glass_operator" {
  name   = "${var.env_prefix}-break-glass-operator-policy"
  role   = aws_iam_role.break_glass_operator.id
  policy = data.aws_iam_policy_document.operator_permissions.json
}
