data "archive_file" "zip" {
  type        = "zip"
  source_dir  = var.source_dir
  output_path = "${path.module}/.build/${var.name}.zip"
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

resource "aws_iam_role" "this" {
  name               = "${var.name}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

# Strictly READ-ONLY on both switch buckets + SNS publish + CloudWatch Logs (T12 invariant: guard NEVER flips switches).
data "aws_iam_policy_document" "guard" {
  statement {
    sid     = "ReadOnlyBothSwitchBuckets"
    effect  = "Allow"
    actions = ["s3:GetObject"]
    resources = [
      "${var.local_switch_bucket_arn}/switch/*",
      "${var.peer_switch_bucket_arn}/switch/*",
    ]
  }

  statement {
    sid    = "ExplicitDenySwitchMutations"
    effect = "Deny"
    actions = [
      "s3:PutObject*",
      "s3:DeleteObject*",
      "route53:*",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "PublishPagingAlert"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [var.paging_topic_arn]
  }

  statement {
    sid    = "WriteLambdaLogs"
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${aws_cloudwatch_log_group.this.arn}:*"]
  }
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/aws/lambda/${var.name}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role_policy" "this" {
  name   = "${var.name}-policy"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.guard.json
}

resource "aws_lambda_function" "this" {
  function_name    = var.name
  role             = aws_iam_role.this.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.zip.output_path
  source_code_hash = data.archive_file.zip.output_base64sha256
  timeout          = 15
  memory_size      = 128

  environment {
    variables = {
      LOCAL_BUCKET_REGION = var.local_bucket_region
      PEER_BUCKET_REGION  = var.peer_bucket_region
      LOCAL_TARGET_REGION = var.local_target_region
      PEER_TARGET_REGION  = var.peer_target_region
      PEER_SWITCH_BUCKET  = var.peer_switch_bucket_name
      PAGING_TOPIC_ARN    = var.paging_topic_arn
    }
  }

  depends_on = [aws_cloudwatch_log_group.this, aws_iam_role_policy.this]
}

resource "aws_lambda_permission" "allow_s3" {
  statement_id  = "AllowExecutionFromS3SwitchBucket"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "s3.amazonaws.com"
  source_arn    = var.local_switch_bucket_arn
}

# Direct S3 bucket notification -> Lambda (NO EventBridge, Section 1.3)
resource "aws_s3_bucket_notification" "switch_watch" {
  bucket = var.local_switch_bucket_name

  lambda_function {
    lambda_function_arn = aws_lambda_function.this.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "switch/"
  }

  depends_on = [aws_lambda_permission.allow_s3]
}
