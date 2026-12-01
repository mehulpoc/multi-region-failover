data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  agent_image_uri = "${lookup(
    var.ecr_repository_urls,
    "booking-agent",
    "${local.account_id}.dkr.ecr.${var.region}.amazonaws.com/${var.env_prefix}/booking-agent"
  )}:${var.image_tag}"
}

module "booking_agent" {
  source = "../../modules/booking-agent"
  count  = var.enabled ? 1 : 0

  name_prefix            = var.name_prefix
  ssm_prefix             = var.ssm_prefix
  public_domain          = var.public_domain
  peer_region            = coalesce(var.peer_region, "us-west-2")
  kms_key_arn            = var.kms_key_arn
  guardrail_id           = var.guardrail_id
  knowledge_base_id      = var.knowledge_base_id
  memory_id              = var.memory_id
  agent_image_uri        = local.agent_image_uri
  agent_tools_source_dir = "${path.module}/../../../lambdas/agent-tools"
  chat_bridge_source_dir = "${path.module}/../../../lambdas/chat-bridge"
  log_retention_days     = var.log_retention_days
}
