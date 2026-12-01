data "aws_region" "current" {}

locals {
  region                 = data.aws_region.current.name
  public_api_base_url    = "https://svc-api.${var.public_domain}"
  local_runtime_endpoint = "https://bedrock-agentcore.${local.region}.amazonaws.com/runtimes/${var.name_prefix}-booking-agent"
  peer_runtime_endpoint  = var.peer_runtime_endpoint != "" ? var.peer_runtime_endpoint : "https://bedrock-agentcore.${var.peer_region}.amazonaws.com/runtimes/${var.name_prefix}-peer-agent"
}

# -----------------------------------------------------------------------------
# 1. AgentCore Runtime Execution Role (ARM64 Nova Micro Booking Agent)
# -----------------------------------------------------------------------------

data "aws_iam_policy_document" "agentcore_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["bedrock-agentcore.amazonaws.com", "bedrock.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "agent_runtime" {
  name               = "${var.name_prefix}-booking-agent-role"
  assume_role_policy = data.aws_iam_policy_document.agentcore_assume.json
}

data "aws_iam_policy_document" "agent_runtime" {
  statement {
    sid    = "InvokeNovaMicroAndMemory"
    effect = "Allow"
    actions = [
      "bedrock:InvokeModel",
      "bedrock:InvokeModelWithResponseStream",
      "bedrock:ApplyGuardrail",
      "bedrock-agentcore:*",
      "ecr:GetAuthorizationToken",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "agent_runtime" {
  name   = "${var.name_prefix}-booking-agent-policy"
  role   = aws_iam_role.agent_runtime.id
  policy = data.aws_iam_policy_document.agent_runtime.json
}

# -----------------------------------------------------------------------------
# 2. AgentCore Gateway MCP Lambda (`agent-tools` -> Public Failover URL)
# -----------------------------------------------------------------------------

data "archive_file" "agent_tools" {
  type        = "zip"
  source_dir  = var.agent_tools_source_dir
  output_path = "${path.module}/.build/${var.name_prefix}-agent-tools.zip"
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

resource "aws_iam_role" "agent_tools" {
  name               = "${var.name_prefix}-agent-tools-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_cloudwatch_log_group" "agent_tools" {
  name              = "/aws/lambda/${var.name_prefix}-agent-tools"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_iam_role_policy_attachment" "agent_tools_logs" {
  role       = aws_iam_role.agent_tools.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_lambda_function" "agent_tools" {
  function_name    = "${var.name_prefix}-agent-tools"
  role             = aws_iam_role.agent_tools.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.agent_tools.output_path
  source_code_hash = data.archive_file.agent_tools.output_base64sha256
  timeout          = 20
  memory_size      = 256

  environment {
    variables = {
      PUBLIC_API_BASE_URL = local.public_api_base_url
      GUARDRAIL_ID        = var.guardrail_id
      KNOWLEDGE_BASE_ID   = var.knowledge_base_id
      MEMORY_ID           = var.memory_id
    }
  }

  depends_on = [aws_cloudwatch_log_group.agent_tools]
}

# -----------------------------------------------------------------------------
# 3. Amazon Connect + Lex V2 + `chat-bridge` Lambda (Cross-Region Fallback)
# -----------------------------------------------------------------------------

data "archive_file" "chat_bridge" {
  type        = "zip"
  source_dir  = var.chat_bridge_source_dir
  output_path = "${path.module}/.build/${var.name_prefix}-chat-bridge.zip"
}

resource "aws_iam_role" "chat_bridge" {
  name               = "${var.name_prefix}-chat-bridge-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_cloudwatch_log_group" "chat_bridge" {
  name              = "/aws/lambda/${var.name_prefix}-chat-bridge"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_iam_role_policy_attachment" "chat_bridge_logs" {
  role       = aws_iam_role.chat_bridge.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_lambda_function" "chat_bridge" {
  function_name    = "${var.name_prefix}-chat-bridge"
  role             = aws_iam_role.chat_bridge.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.chat_bridge.output_path
  source_code_hash = data.archive_file.chat_bridge.output_base64sha256
  timeout          = 30
  memory_size      = 256

  environment {
    variables = {
      LOCAL_REGION           = local.region
      PEER_REGION            = var.peer_region
      LOCAL_RUNTIME_ENDPOINT = local.local_runtime_endpoint
      PEER_RUNTIME_ENDPOINT  = local.peer_runtime_endpoint
      AGENT_IMAGE_URI        = var.agent_image_uri
    }
  }

  depends_on = [aws_cloudwatch_log_group.chat_bridge]
}

resource "aws_connect_instance" "this" {
  identity_management_type = "CONNECT_MANAGED"
  inbound_calls_enabled    = true
  outbound_calls_enabled   = true
  instance_alias           = substr(lower(replace("${var.name_prefix}-cx", "_", "-")), 0, 45)
}

data "aws_iam_policy_document" "lex_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lexv2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lex" {
  name               = "${var.name_prefix}-lex-bot-role"
  assume_role_policy = data.aws_iam_policy_document.lex_assume.json
}

resource "aws_lexv2models_bot" "booking" {
  name                        = "${var.name_prefix}-booking-bot"
  description                 = "Voice & chat booking Lex V2 bot backed by chat-bridge cross-Region fallback"
  idle_session_ttl_in_seconds = 300
  role_arn                    = aws_iam_role.lex.arn

  data_privacy {
    child_directed = false
  }
}

resource "aws_ssm_parameter" "runtime_endpoint" {
  name  = "${var.ssm_prefix}/booking-agent/runtime-endpoint"
  type  = "String"
  value = local.local_runtime_endpoint
}

resource "aws_ssm_parameter" "connect_instance_id" {
  name  = "${var.ssm_prefix}/booking-agent/connect-instance-id"
  type  = "String"
  value = aws_connect_instance.this.id
}
