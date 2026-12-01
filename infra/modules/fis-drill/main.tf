# Primary-Region AWS FIS Chaos Drill Templates (Section 3.2, T6, T9+T10).

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

data "aws_iam_policy_document" "fis_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["fis.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "fis" {
  name               = "${var.name_prefix}-fis-drill-role"
  assume_role_policy = data.aws_iam_policy_document.fis_assume.json
}

data "aws_iam_policy_document" "fis" {
  statement {
    sid    = "FisDrillFaultActions"
    effect = "Allow"
    actions = [
      "ec2:CreateNetworkAcl",
      "ec2:CreateNetworkAclEntry",
      "ec2:DeleteNetworkAcl",
      "ec2:DeleteNetworkAclEntry",
      "ec2:DescribeNetworkAcls",
      "ec2:DescribeSubnets",
      "ec2:ReplaceNetworkAclAssociation",
      "ecs:ListTasks",
      "ecs:StopTask",
      "rds:FailoverDBCluster",
      "fis:InjectApiInternalError",
      "iam:GetRole",
      "lambda:PutFunctionEventInvokeConfig",
      "lambda:GetFunctionConfiguration",
      "ssm:PutParameter",
      "ssm:DeleteParameter",
      "logs:CreateLogDelivery",
      "logs:PutResourcePolicy",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "fis" {
  name   = "${var.name_prefix}-fis-drill-policy"
  role   = aws_iam_role.fis.id
  policy = data.aws_iam_policy_document.fis.json
}

locals {
  subnet_arns = [
    for s in var.private_subnet_ids :
    "arn:${data.aws_partition.current.partition}:ec2:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:subnet/${s}"
  ]
  notices_lambda_role_arn = coalesce(
    var.notices_lambda_role_arn,
    "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:role/${var.name_prefix}-notices-lambda-role",
  )
}

# T9 + T10: Region Impairment Drill (subnet blackhole simulating primary Region outage)
resource "aws_fis_experiment_template" "region_drill" {
  description = "T9+T10 Primary Region outage drill (disrupts primary private subnet connectivity)"
  role_arn    = aws_iam_role.fis.arn

  stop_condition {
    source = "none"
  }

  action {
    name        = "disrupt-primary-subnets"
    action_id   = "aws:network:disrupt-connectivity"
    description = "Blackhole primary application/DB subnets to prove unattended automatic failover"

    parameter {
      key   = "duration"
      value = "PT10M"
    }
    parameter {
      key   = "scope"
      value = "all"
    }

    target {
      key   = "Subnets"
      value = "primary-private-subnets"
    }
  }

  target {
    name           = "primary-private-subnets"
    resource_type  = "aws:ec2:subnet"
    selection_mode = "ALL"
    resource_arns  = local.subnet_arns
  }

  tags = {
    Name     = "${var.name_prefix}-fis-region-drill"
    Scenario = "T9-T10"
  }
}

# T6: Notices Lambda Invocation Errors Drill (no Region failover; tests SQS fallback & S3 ledger)
# Uses aws:fis:inject-api-internal-error on the notices Lambda execution role so every S3 ledger
# write fails (100%), driving SQS retries/DLQ and triggering notices-queue-age without Region failover.
resource "aws_fis_experiment_template" "lambda_errors" {
  description = "T6 Notices Lambda invocation error drill (proves queue-age paging + svc-worker fallback)"
  role_arn    = aws_iam_role.fis.arn

  stop_condition {
    source = "none"
  }

  action {
    name        = "inject-notices-lambda-errors"
    action_id   = "aws:fis:inject-api-internal-error"
    description = "Inject 100% S3 API internal errors into notices Lambda execution role for 5 minutes"

    parameter {
      key   = "duration"
      value = "PT5M"
    }
    parameter {
      key   = "service"
      value = "s3"
    }
    parameter {
      key   = "percentage"
      value = "100"
    }

    target {
      key   = "Roles"
      value = "notices-lambda-role"
    }
  }

  target {
    name           = "notices-lambda-role"
    resource_type  = "aws:iam:role"
    selection_mode = "ALL"
    resource_arns  = [local.notices_lambda_role_arn]
  }

  tags = {
    Name           = "${var.name_prefix}-fis-lambda-errors"
    Scenario       = "T6"
    TargetFunction = var.notices_lambda_arn
  }
}
