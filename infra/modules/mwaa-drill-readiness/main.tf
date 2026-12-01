# Standby-Region Amazon MWAA Airflow 2.10 Nightly Drill-Readiness Environment (Section 4.4).
# Strictly READ-ONLY on switch buckets (explicit IAM Deny on switch mutations).

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id  = data.aws_caller_identity.current.account_id
  region      = data.aws_region.current.name
  dags_bucket = "${var.name_prefix}-mwaa-dags-${local.account_id}"
}

resource "aws_s3_bucket" "dags" {
  bucket        = local.dags_bucket
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_versioning" "dags" {
  bucket = aws_s3_bucket.dags.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "dags" {
  bucket = aws_s3_bucket.dags.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "dags" {
  bucket                  = aws_s3_bucket.dags.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "dags" {
  for_each = fileset(var.dags_source_dir, "*.py")

  bucket = aws_s3_bucket.dags.id
  key    = "dags/${each.value}"
  source = "${var.dags_source_dir}/${each.value}"
  etag   = filemd5("${var.dags_source_dir}/${each.value}")
}

resource "aws_security_group" "mwaa" {
  name        = "${var.name_prefix}-mwaa-sg"
  description = "MWAA drill-readiness Airflow security group"
  vpc_id      = var.vpc_id

  ingress {
    from_port = 0
    to_port   = 0
    protocol  = "-1"
    self      = true
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

data "aws_iam_policy_document" "mwaa_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["airflow.amazonaws.com", "airflow-env.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "mwaa" {
  name               = "${var.name_prefix}-mwaa-readiness-role"
  assume_role_policy = data.aws_iam_policy_document.mwaa_assume.json
}

data "aws_iam_policy_document" "mwaa" {
  statement {
    sid       = "DagsAndReportsBucket"
    effect    = "Allow"
    actions   = ["s3:GetObject*", "s3:PutObject", "s3:List*", "s3:GetBucket*"]
    resources = [aws_s3_bucket.dags.arn, "${aws_s3_bucket.dags.arn}/*"]
  }

  # Section 4.4: Read-only access to switches + explicit Deny on any switch writes!
  statement {
    sid       = "ReadOnlySwitchBucket"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [var.primary_switch_bucket_arn, "${var.primary_switch_bucket_arn}/*"]
  }

  statement {
    sid    = "ExplicitDenySwitchMutationsAndRoute53"
    effect = "Deny"
    actions = [
      "s3:PutObject*",
      "s3:DeleteObject*",
      "route53:*",
    ]
    resources = [
      var.primary_switch_bucket_arn,
      "${var.primary_switch_bucket_arn}/*",
    ]
  }

  statement {
    sid    = "ReadOnlyTelemetryAndAlerts"
    effect = "Allow"
    actions = [
      "cloudwatch:DescribeAlarms",
      "cloudwatch:GetMetricStatistics",
      "cloudwatch:PutMetricData",
      "synthetics:DescribeCanaries",
      "lambda:GetFunction",
      "rds:DescribeGlobalClusters",
      "ecs:DescribeServices",
      "ssm:GetParameter",
      "sns:Publish",
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "logs:CreateLogStream",
      "logs:CreateLogGroup",
      "logs:PutLogEvents",
      "sqs:GetQueueAttributes",
      "sqs:GetQueueUrl",
      "sqs:ReceiveMessage",
      "sqs:SendMessage",
      "sqs:DeleteMessage",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "mwaa" {
  name   = "${var.name_prefix}-mwaa-readiness-policy"
  role   = aws_iam_role.mwaa.id
  policy = data.aws_iam_policy_document.mwaa.json
}

resource "aws_mwaa_environment" "this" {
  name                  = "${var.name_prefix}-drill-readiness"
  airflow_version       = var.airflow_version
  dag_s3_path           = "dags/"
  execution_role_arn    = aws_iam_role.mwaa.arn
  source_bucket_arn     = aws_s3_bucket.dags.arn
  kms_key               = var.kms_key_arn
  environment_class     = "mw1.small"
  webserver_access_mode = "PRIVATE_ONLY"

  network_configuration {
    security_group_ids = [aws_security_group.mwaa.id]
    subnet_ids         = slice(var.private_subnet_ids, 0, 2)
  }

  logging_configuration {
    dag_processing_logs {
      enabled   = true
      log_level = "INFO"
    }
    task_logs {
      enabled   = true
      log_level = "INFO"
    }
  }
}
