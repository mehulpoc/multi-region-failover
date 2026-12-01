# Glue 5.0 Curated ETL (`booking_daily`) with Glue Native SCHEDULED Trigger (NO EventBridge, Section 1.3 & 4.4).

resource "aws_s3_object" "etl_script" {
  bucket = var.lake_bucket_name
  key    = "scripts/booking_daily.py"
  source = var.script_source_path
  etag   = filemd5(var.script_source_path)
}

data "aws_iam_policy_document" "glue_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["glue.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "glue" {
  name               = "${var.name_prefix}-glue-etl-role"
  assume_role_policy = data.aws_iam_policy_document.glue_assume.json
}

resource "aws_iam_role_policy_attachment" "glue_service" {
  role       = aws_iam_role.glue.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSGlueServiceRole"
}

data "aws_iam_policy_document" "glue_lake" {
  statement {
    sid       = "ReadWriteLakeBucket"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket"]
    resources = [var.lake_bucket_arn, "${var.lake_bucket_arn}/*"]
  }

  statement {
    sid       = "UseRegionalMrk"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "glue_lake" {
  name   = "${var.name_prefix}-glue-etl-policy"
  role   = aws_iam_role.glue.id
  policy = data.aws_iam_policy_document.glue_lake.json
}

resource "aws_glue_job" "booking_daily" {
  name              = "${var.name_prefix}-booking-daily"
  role_arn          = aws_iam_role.glue.arn
  glue_version      = "5.0"
  worker_type       = "G.1X"
  number_of_workers = 2

  command {
    name            = "glueetl"
    python_version  = "3"
    script_location = "s3://${var.lake_bucket_name}/${aws_s3_object.etl_script.key}"
  }

  default_arguments = {
    "--datalake-formats"                 = "iceberg"
    "--enable-continuous-cloudwatch-log" = "true"
    "--GLUE_DATABASE"                    = var.glue_database_name
    "--WAREHOUSE_PATH"                   = "s3://${var.lake_bucket_name}/warehouse/"
    "--ROLLING_DAYS"                     = "3"
  }
}

# Mandatory Constraint #3: Glue native SCHEDULED trigger (NOT EventBridge).
resource "aws_glue_trigger" "booking_daily_schedule" {
  name     = "${var.name_prefix}-booking-daily-schedule"
  type     = "SCHEDULED"
  schedule = var.schedule_cron
  enabled  = var.enable_schedule

  actions {
    job_name = aws_glue_job.booking_daily.name
  }

  lifecycle {
    ignore_changes = [enabled]
  }
}

resource "aws_ssm_parameter" "glue_trigger_name" {
  name  = "${var.ssm_prefix}/data-lake/glue-trigger-name"
  type  = "String"
  value = aws_glue_trigger.booking_daily_schedule.name
}

resource "aws_ssm_parameter" "glue_job_name" {
  name  = "${var.ssm_prefix}/data-lake/glue-job-name"
  type  = "String"
  value = aws_glue_job.booking_daily.name
}
