data "aws_region" "current" {}

# -----------------------------------------------------------------------------
# 1. SNS Booking Events Topic & SQS Queues (Notices, DLQ, Parked)
# -----------------------------------------------------------------------------

resource "aws_sns_topic" "booking_events" {
  name              = "${var.name_prefix}-booking-events"
  kms_master_key_id = var.kms_key_arn
}

resource "aws_sqs_queue" "notices_dlq" {
  name                      = "${var.name_prefix}-notices-dlq"
  kms_master_key_id         = var.kms_key_arn
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "notices_parked" {
  name                      = "${var.name_prefix}-notices-parked"
  kms_master_key_id         = var.kms_key_arn
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "notices" {
  name                       = "${var.name_prefix}-notices"
  kms_master_key_id          = var.kms_key_arn
  visibility_timeout_seconds = 60
  message_retention_seconds  = 345600
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.notices_dlq.arn
    maxReceiveCount     = 3
  })
}

data "aws_iam_policy_document" "notices_queue_policy" {
  statement {
    sid       = "AllowBookingTopicSendMessage"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.notices.arn]

    principals {
      type        = "Service"
      identifiers = ["sns.amazonaws.com"]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_sns_topic.booking_events.arn]
    }
  }
}

resource "aws_sqs_queue_policy" "notices" {
  queue_url = aws_sqs_queue.notices.id
  policy    = data.aws_iam_policy_document.notices_queue_policy.json
}

resource "aws_sns_topic_subscription" "notices" {
  topic_arn            = aws_sns_topic.booking_events.arn
  protocol             = "sqs"
  endpoint             = aws_sqs_queue.notices.arn
  raw_message_delivery = true
}

# T6 Alarm: pages operators if notices queue backs up (never triggers Region failover).
resource "aws_cloudwatch_metric_alarm" "notices_queue_age" {
  alarm_name          = "${var.name_prefix}-notices-queue-age"
  alarm_description   = "Pages operators if notices SQS queue age breaches threshold (e.g. Lambda outage T6)."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateAgeOfOldestMessage"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = var.queue_age_alarm_threshold_seconds
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.paging_topic_arn]

  dimensions = {
    QueueName = aws_sqs_queue.notices.name
  }
}

# -----------------------------------------------------------------------------
# 2. Notices Lambda (Python 3.13 arm64) with S3 Conditional-Put Notice Ledger
# -----------------------------------------------------------------------------

data "archive_file" "notices" {
  type        = "zip"
  source_dir  = var.source_dir
  output_path = "${path.module}/.build/${var.name_prefix}-notices.zip"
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

resource "aws_iam_role" "notices_lambda" {
  name               = "${var.name_prefix}-notices-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_cloudwatch_log_group" "notices_lambda" {
  name              = "/aws/lambda/${var.name_prefix}-notices"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

data "aws_iam_policy_document" "notices_lambda" {
  statement {
    sid    = "ConsumeNoticesQueue"
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:ChangeMessageVisibility",
    ]
    resources = [aws_sqs_queue.notices.arn]
  }

  statement {
    sid       = "WriteConditionalNoticeLedger"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:HeadObject"]
    resources = ["${var.ledger_bucket_arn}/notices/*"]
  }

  statement {
    sid       = "UseRegionalMrk"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }

  statement {
    sid    = "WriteLogs"
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${aws_cloudwatch_log_group.notices_lambda.arn}:*"]
  }
}

resource "aws_iam_role_policy" "notices_lambda" {
  name   = "${var.name_prefix}-notices-lambda-policy"
  role   = aws_iam_role.notices_lambda.id
  policy = data.aws_iam_policy_document.notices_lambda.json
}

resource "aws_lambda_function" "notices" {
  function_name    = "${var.name_prefix}-notices"
  role             = aws_iam_role.notices_lambda.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.notices.output_path
  source_code_hash = data.archive_file.notices.output_base64sha256
  timeout          = 30
  memory_size      = 256

  environment {
    variables = {
      LEDGER_BUCKET = var.ledger_bucket_name
      LEDGER_PREFIX = "notices"
      REGION_NAME   = data.aws_region.current.name
    }
  }

  depends_on = [aws_cloudwatch_log_group.notices_lambda, aws_iam_role_policy.notices_lambda]
}

resource "aws_lambda_event_source_mapping" "notices_sqs" {
  event_source_arn        = aws_sqs_queue.notices.arn
  function_name           = aws_lambda_function.notices.arn
  batch_size              = 10
  enabled                 = var.enable_notices_esm
  function_response_types = ["ReportBatchItemFailures"]

  lifecycle {
    ignore_changes = [enabled]
  }
}

# -----------------------------------------------------------------------------
# 3. Runtime Operational Flags & Decoupled Per-Service Wiring (Section 2.2 & 3.3 #1)
# -----------------------------------------------------------------------------

resource "aws_ssm_parameter" "worker_sqs_fallback" {
  name  = "${var.ssm_prefix}/worker/sqs-fallback"
  type  = "String"
  value = "off"

  lifecycle {
    ignore_changes = [value]
  }
}

resource "aws_ssm_parameter" "notices_esm_uuid" {
  name  = "${var.ssm_prefix}/messaging/notices-esm-uuid"
  type  = "String"
  value = aws_lambda_event_source_mapping.notices_sqs.uuid
}

resource "aws_ssm_parameter" "notices_queue_url" {
  name  = "${var.ssm_prefix}/messaging/notices-queue-url"
  type  = "String"
  value = aws_sqs_queue.notices.url
}

resource "aws_ssm_parameter" "notices_dlq_url" {
  name  = "${var.ssm_prefix}/messaging/notices-dlq-url"
  type  = "String"
  value = aws_sqs_queue.notices_dlq.url
}

data "aws_iam_policy_document" "svc_booking_messaging" {
  statement {
    sid       = "PublishBookingEvents"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.booking_events.arn]
  }

  statement {
    sid       = "UseRegionalMrkForSns"
    effect    = "Allow"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_policy" "svc_booking_messaging" {
  name        = "${var.name_prefix}-svc-booking-messaging-policy"
  description = "Allows svc-booking to publish BookingConfirmed events to regional SNS topic"
  policy      = data.aws_iam_policy_document.svc_booking_messaging.json
}

data "aws_iam_policy_document" "svc_worker_messaging" {
  statement {
    sid    = "FallbackConsumeNoticesAndDlq"
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:ChangeMessageVisibility",
    ]
    resources = [
      aws_sqs_queue.notices.arn,
      aws_sqs_queue.notices_dlq.arn,
    ]
  }

  statement {
    sid       = "SharedConditionalNoticeLedger"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${var.ledger_bucket_arn}/notices/*"]
  }

  statement {
    sid       = "ReadSqsFallbackFlag"
    effect    = "Allow"
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.worker_sqs_fallback.arn]
  }

  statement {
    sid       = "UseRegionalMrk"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_policy" "svc_worker_messaging" {
  name        = "${var.name_prefix}-svc-worker-messaging-policy"
  description = "Allows svc-worker gated SQS fallback consumption and S3 conditional-put notice ledger"
  policy      = data.aws_iam_policy_document.svc_worker_messaging.json
}

locals {
  service_wiring = {
    "svc-booking" = {
      managed_policy_arns = [aws_iam_policy.svc_booking_messaging.arn]
      environment = {
        BOOKING_EVENTS_TOPIC_ARN = aws_sns_topic.booking_events.arn
      }
      secrets = {}
    }
    "svc-worker" = {
      managed_policy_arns = [aws_iam_policy.svc_worker_messaging.arn]
      environment = {
        NOTICES_QUEUE_URL         = aws_sqs_queue.notices.url
        NOTICES_DLQ_URL           = aws_sqs_queue.notices_dlq.url
        NOTICES_LEDGER_BUCKET     = var.ledger_bucket_name
        WORKER_SQS_FALLBACK_PARAM = aws_ssm_parameter.worker_sqs_fallback.name
      }
      secrets = {}
    }
  }
}

resource "aws_ssm_parameter" "service_wiring" {
  for_each = local.service_wiring

  name  = "${var.ssm_prefix}/service-wiring/messaging/${each.key}"
  type  = "String"
  value = jsonencode(each.value)
}
