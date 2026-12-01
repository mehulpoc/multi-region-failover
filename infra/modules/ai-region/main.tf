data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id        = data.aws_caller_identity.current.account_id
  region            = data.aws_region.current.name
  kb_bucket_name    = "${var.name_prefix}-ai-kb-${local.account_id}"
  memory_id         = "${var.name_prefix}-agentcore-memory"
  knowledge_base_id = "${var.name_prefix}-s3vectors-kb"
  nova_model_id     = "us.amazon.nova-micro-v1:0"
  embed_model_id    = "amazon.titan-embed-text-v2:0"
}

# -----------------------------------------------------------------------------
# 1. Per-Region Bedrock Guardrail
# -----------------------------------------------------------------------------

resource "aws_bedrock_guardrail" "concierge" {
  name                      = "${var.name_prefix}-concierge-guardrail"
  description               = "Regional Bedrock Guardrail for hotel concierge & booking agent"
  blocked_input_messaging   = "I can only assist with Acme Hotel Group availability, quotes, policies, and bookings."
  blocked_outputs_messaging = "I cannot share sensitive payment or personal data."

  content_policy_config {
    filters_config {
      input_strength  = "HIGH"
      output_strength = "HIGH"
      type            = "PROMPT_ATTACK"
    }
    filters_config {
      input_strength  = "MEDIUM"
      output_strength = "MEDIUM"
      type            = "HATE"
    }
  }

  sensitive_information_policy_config {
    pii_entities_config {
      action = "ANONYMIZE"
      type   = "CREDIT_DEBIT_CARD_NUMBER"
    }
    pii_entities_config {
      action = "ANONYMIZE"
      type   = "US_SOCIAL_SECURITY_NUMBER"
    }
  }
}

resource "aws_bedrock_guardrail_version" "concierge" {
  guardrail_arn = aws_bedrock_guardrail.concierge.guardrail_arn
  description   = "Initial guardrail release"
}

# -----------------------------------------------------------------------------
# 2. Knowledge Base Corpus & S3 Vectors Storage (Titan Text Embeddings v2)
# -----------------------------------------------------------------------------

resource "aws_s3_bucket" "kb" {
  bucket        = local.kb_bucket_name
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_server_side_encryption_configuration" "kb" {
  bucket = aws_s3_bucket.kb.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "kb" {
  bucket                  = aws_s3_bucket.kb.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "kb_docs" {
  for_each = fileset(var.kb_source_dir, "*.md")

  bucket = aws_s3_bucket.kb.id
  key    = "corpus/${each.value}"
  source = "${var.kb_source_dir}/${each.value}"
  etag   = filemd5("${var.kb_source_dir}/${each.value}")
}

# -----------------------------------------------------------------------------
# 3. AgentCore Long-Term Memory Kinesis Stream -> memory-replicator Lambda
# -----------------------------------------------------------------------------

resource "aws_kinesis_stream" "ltm" {
  name             = "${var.name_prefix}-agentcore-ltm"
  shard_count      = 1
  retention_period = 24
  encryption_type  = "KMS"
  kms_key_id       = var.kms_key_arn
}

data "archive_file" "memory_replicator" {
  type        = "zip"
  source_dir  = var.memory_replicator_source_dir
  output_path = "${path.module}/.build/${var.name_prefix}-memory-replicator.zip"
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

resource "aws_iam_role" "memory_replicator" {
  name               = "${var.name_prefix}-mem-repl-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_cloudwatch_log_group" "memory_replicator" {
  name              = "/aws/lambda/${var.name_prefix}-memory-replicator"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

data "aws_iam_policy_document" "memory_replicator" {
  statement {
    sid    = "ReadKinesisLtm"
    effect = "Allow"
    actions = [
      "kinesis:GetRecords",
      "kinesis:GetShardIterator",
      "kinesis:DescribeStream",
      "kinesis:DescribeStreamSummary",
      "kinesis:ListShards",
    ]
    resources = [aws_kinesis_stream.ltm.arn]
  }

  statement {
    sid       = "WritePeerAgentCoreMemory"
    effect    = "Allow"
    actions   = ["bedrock-agentcore:PutMemory*", "bedrock-agentcore:BatchCreateMemoryRecords"]
    resources = ["*"]
  }

  statement {
    sid       = "KmsAndLogs"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "memory_replicator" {
  name   = "${var.name_prefix}-mem-repl-policy"
  role   = aws_iam_role.memory_replicator.id
  policy = data.aws_iam_policy_document.memory_replicator.json
}

resource "aws_lambda_function" "memory_replicator" {
  function_name    = "${var.name_prefix}-memory-replicator"
  role             = aws_iam_role.memory_replicator.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.memory_replicator.output_path
  source_code_hash = data.archive_file.memory_replicator.output_base64sha256
  timeout          = 30
  memory_size      = 256

  environment {
    variables = {
      PEER_REGION    = var.peer_region
      PEER_MEMORY_ID = var.peer_memory_id
    }
  }

  depends_on = [aws_cloudwatch_log_group.memory_replicator, aws_iam_role_policy.memory_replicator]
}

resource "aws_lambda_event_source_mapping" "ltm_kinesis" {
  event_source_arn        = aws_kinesis_stream.ltm.arn
  function_name           = aws_lambda_function.memory_replicator.arn
  starting_position       = "LATEST"
  batch_size              = 25
  function_response_types = ["ReportBatchItemFailures"]
}

# -----------------------------------------------------------------------------
# 4. AgentCore / Bedrock Runtime Interface VPC Endpoint (Cut in T8)
# -----------------------------------------------------------------------------

resource "aws_security_group" "vpce" {
  name        = "${var.name_prefix}-bedrock-vpce-sg"
  description = "Bedrock / AgentCore Interface VPC Endpoint security group"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTPS from regional VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_vpc_endpoint" "bedrock_runtime" {
  vpc_id              = var.vpc_id
  service_name        = "com.amazonaws.${local.region}.bedrock-runtime"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = var.subnet_ids
  security_group_ids  = [aws_security_group.vpce.id]
  private_dns_enabled = true

  tags = {
    Name = "${var.name_prefix}-bedrock-vpce"
  }
}

# -----------------------------------------------------------------------------
# 5. Bedrock Error Log Metric Filter & Paging-Only Alarm on Pre-Created /svc-api
#    (Section 3.3 #2 & T7: pages operators ONLY, NEVER triggers Region failover)
# -----------------------------------------------------------------------------

resource "aws_cloudwatch_log_metric_filter" "bedrock_errors" {
  name           = "${var.name_prefix}-bedrock-errors"
  log_group_name = var.svc_api_log_group
  pattern        = "{ $.component = \"bedrock\" && $.level = \"ERROR\" }"

  metric_transformation {
    name          = "BedrockErrors"
    namespace     = "${var.name_prefix}/AI"
    value         = "1"
    default_value = "0"
  }
}

resource "aws_cloudwatch_metric_alarm" "bedrock_errors" {
  alarm_name          = "${var.name_prefix}-bedrock-errors"
  alarm_description   = "T7 invariant: Pages operators on Bedrock errors/throttling; NEVER triggers Region failover."
  namespace           = "${var.name_prefix}/AI"
  metric_name         = "BedrockErrors"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.paging_topic_arn]
}

# T7 SSM Fault-Injection Flag (`off` | `throttle` | `error`)
resource "aws_ssm_parameter" "bedrock_fault" {
  name  = "${var.ssm_prefix}/faults/bedrock"
  type  = "String"
  value = "off"

  lifecycle {
    ignore_changes = [value]
  }
}

# SSM Publications for cross-Region peer AgentCore Memory discovery (Section 3.3 #3)
resource "aws_ssm_parameter" "memory_id" {
  name  = "${var.ssm_prefix}/ai/memory-id"
  type  = "String"
  value = local.memory_id
}

resource "aws_ssm_parameter" "guardrail_id" {
  name  = "${var.ssm_prefix}/ai/guardrail-id"
  type  = "String"
  value = aws_bedrock_guardrail.concierge.guardrail_id
}

# -----------------------------------------------------------------------------
# 6. Decoupled IAM Managed Policy & service_wiring for svc-api (Section 3.3 #1)
# -----------------------------------------------------------------------------

data "aws_iam_policy_document" "svc_api_ai" {
  statement {
    sid    = "InvokeBedrockConciergeAndGuardrail"
    effect = "Allow"
    actions = [
      "bedrock:InvokeModel",
      "bedrock:InvokeModelWithResponseStream",
      "bedrock:ApplyGuardrail",
      "bedrock:Retrieve",
      "bedrock:RetrieveAndGenerate",
      "bedrock-agentcore:*",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "WriteLtmKinesisAndReadFaultFlag"
    effect    = "Allow"
    actions   = ["kinesis:PutRecord", "kinesis:PutRecords", "ssm:GetParameter"]
    resources = [aws_kinesis_stream.ltm.arn, aws_ssm_parameter.bedrock_fault.arn]
  }

  statement {
    sid       = "UseRegionalMrk"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_policy" "svc_api_ai" {
  name        = "${var.name_prefix}-svc-api-ai-policy"
  description = "Least-privilege Bedrock concierge, Guardrail, KB, and AgentCore Memory policy for svc-api"
  policy      = data.aws_iam_policy_document.svc_api_ai.json
}

locals {
  service_wiring = {
    "svc-api" = {
      managed_policy_arns = [aws_iam_policy.svc_api_ai.arn]
      environment = {
        BEDROCK_MODEL_ID        = local.nova_model_id
        BEDROCK_EMBED_MODEL_ID  = local.embed_model_id
        BEDROCK_GUARDRAIL_ID    = aws_bedrock_guardrail.concierge.guardrail_id
        BEDROCK_GUARDRAIL_VER   = aws_bedrock_guardrail_version.concierge.version
        BEDROCK_KB_ID           = local.knowledge_base_id
        BEDROCK_KB_BUCKET       = aws_s3_bucket.kb.id
        AGENTCORE_MEMORY_ID     = local.memory_id
        AGENTCORE_PEER_MEMORY   = var.peer_memory_id
        AGENTCORE_LTM_STREAM    = aws_kinesis_stream.ltm.name
        BEDROCK_FAULT_SSM_PARAM = aws_ssm_parameter.bedrock_fault.name
      }
      secrets = {}
    }
  }
}

resource "aws_ssm_parameter" "service_wiring" {
  for_each = local.service_wiring

  name  = "${var.ssm_prefix}/service-wiring/ai-platform/${each.key}"
  type  = "String"
  value = jsonencode(each.value)
}
