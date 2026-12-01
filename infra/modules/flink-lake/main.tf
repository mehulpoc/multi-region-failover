data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id     = data.aws_caller_identity.current.account_id
  region         = data.aws_region.current.name
  lake_bucket    = "${var.name_prefix}-lake-${local.account_id}"
  glue_db_name   = replace("${var.name_prefix}_lake", "-", "_")
  consumer_group = "flink-lake-${local.region}"
}

# -----------------------------------------------------------------------------
# 1. Region-Local S3 Iceberg Lake Bucket, Glue Catalog & Athena Workgroup
# -----------------------------------------------------------------------------

resource "aws_s3_bucket" "lake" {
  bucket        = local.lake_bucket
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_versioning" "lake" {
  bucket = aws_s3_bucket.lake.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "lake" {
  bucket = aws_s3_bucket.lake.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "lake" {
  bucket                  = aws_s3_bucket.lake.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_glue_catalog_database" "lake" {
  name        = local.glue_db_name
  description = "Iceberg v2 booking lake catalog (${var.name_prefix})"
}

resource "aws_athena_workgroup" "lake" {
  name          = "${var.name_prefix}-lake-wg"
  force_destroy = var.force_destroy

  configuration {
    enforce_workgroup_configuration = true
    result_configuration {
      output_location = "s3://${aws_s3_bucket.lake.id}/athena-results/"
      encryption_configuration {
        encryption_option = "SSE_KMS"
        kms_key_arn       = var.kms_key_arn
      }
    }
  }
}

# -----------------------------------------------------------------------------
# 2. Managed Flink 1.20 Application (Stopped in Warm Standby; Started on Failover)
# -----------------------------------------------------------------------------

data "aws_iam_policy_document" "flink_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["kinesisanalytics.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "flink" {
  name               = "${var.name_prefix}-flink-lake-role"
  assume_role_policy = data.aws_iam_policy_document.flink_assume.json
}

data "aws_iam_policy_document" "flink" {
  statement {
    sid       = "ReadWriteLakeBucket"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.lake.arn, "${aws_s3_bucket.lake.arn}/*"]
  }

  statement {
    sid    = "GlueIcebergCatalog"
    effect = "Allow"
    actions = [
      "glue:GetDatabase",
      "glue:GetTable",
      "glue:CreateTable",
      "glue:UpdateTable",
      "glue:GetPartitions",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "ConsumeRegionalMskIam"
    effect = "Allow"
    actions = [
      "kafka-cluster:Connect",
      "kafka-cluster:DescribeCluster",
      "kafka-cluster:DescribeTopic",
      "kafka-cluster:ReadData",
      "kafka-cluster:DescribeGroup",
      "kafka-cluster:AlterGroup",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "VpcNetworkingAndKms"
    effect = "Allow"
    actions = [
      "ec2:DescribeVpcs",
      "ec2:DescribeSubnets",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeDhcpOptions",
      "ec2:CreateNetworkInterface",
      "ec2:CreateNetworkInterfacePermission",
      "ec2:DescribeNetworkInterfaces",
      "ec2:DeleteNetworkInterface",
      "kms:Decrypt",
      "kms:Encrypt",
      "kms:GenerateDataKey",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "flink" {
  name   = "${var.name_prefix}-flink-lake-policy"
  role   = aws_iam_role.flink.id
  policy = data.aws_iam_policy_document.flink.json
}

resource "aws_cloudwatch_log_group" "flink" {
  name              = "/${var.name_prefix}/flink-lake"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_cloudwatch_log_stream" "flink" {
  name           = "booking-lake"
  log_group_name = aws_cloudwatch_log_group.flink.name
}

resource "aws_kinesisanalyticsv2_application" "booking_lake" {
  name                   = "${var.name_prefix}-booking-lake"
  runtime_environment    = "FLINK-1_20"
  service_execution_role = aws_iam_role.flink.arn
  start_application      = var.start_application

  application_configuration {
    application_code_configuration {
      code_content_type = "ZIPFILE"
      code_content {
        s3_content_location {
          bucket_arn = aws_s3_bucket.lake.arn
          file_key   = "artifacts/booking-lake.jar"
        }
      }
    }

    environment_properties {
      property_group {
        property_group_id = "BookingLakeConfig"
        property_map = {
          KAFKA_BOOTSTRAP_SERVERS = var.msk_bootstrap_brokers_sasl_iam
          KAFKA_TOPIC             = "booking.events"
          KAFKA_GROUP_ID          = local.consumer_group
          ICEBERG_WAREHOUSE       = "s3://${aws_s3_bucket.lake.id}/warehouse/"
          GLUE_DATABASE           = aws_glue_catalog_database.lake.name
          ICEBERG_TABLE           = "booking_events"
          REGION                  = local.region
        }
      }
    }

    flink_application_configuration {
      checkpoint_configuration {
        configuration_type = "DEFAULT"
      }
      parallelism_configuration {
        configuration_type   = "CUSTOM"
        parallelism          = 2
        parallelism_per_kpu  = 1
        auto_scaling_enabled = true
      }
    }

    vpc_configuration {
      subnet_ids         = var.subnet_ids
      security_group_ids = [var.msk_security_group_id]
    }
  }

  cloudwatch_logging_options {
    log_stream_arn = aws_cloudwatch_log_stream.flink.arn
  }

  lifecycle {
    ignore_changes = [start_application]
  }
}

resource "aws_ssm_parameter" "flink_app_name" {
  name  = "${var.ssm_prefix}/data-lake/flink-app-name"
  type  = "String"
  value = aws_kinesisanalyticsv2_application.booking_lake.name
}

resource "aws_ssm_parameter" "lake_bucket" {
  name  = "${var.ssm_prefix}/data-lake/bucket-name"
  type  = "String"
  value = aws_s3_bucket.lake.id
}

resource "aws_ssm_parameter" "glue_database" {
  name  = "${var.ssm_prefix}/data-lake/glue-database"
  type  = "String"
  value = aws_glue_catalog_database.lake.name
}
