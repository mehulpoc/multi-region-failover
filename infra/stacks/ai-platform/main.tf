# Layer 35 AI Platform Stack with acyclic cross-Region peer AgentCore Memory discovery (Section 3.3 #3).

locals {
  peer_ssm_path = var.peer_region != null ? "/${var.org}/${var.app_short}/${var.env}/${var.peer_region}/ai" : ""
  force_destroy = !contains(["stage", "prod"], var.env)
}

data "aws_ssm_parameters_by_path" "peer_from_primary" {
  provider = aws.standby
  count    = var.enabled && var.is_primary && var.peer_region != null ? 1 : 0
  path     = local.peer_ssm_path
}

data "aws_ssm_parameters_by_path" "peer_from_standby" {
  provider = aws.primary
  count    = var.enabled && !var.is_primary && var.peer_region != null ? 1 : 0
  path     = local.peer_ssm_path
}

locals {
  peer_params = var.enabled ? (
    var.is_primary
    ? (length(data.aws_ssm_parameters_by_path.peer_from_primary) > 0
      ? zipmap(data.aws_ssm_parameters_by_path.peer_from_primary[0].names, data.aws_ssm_parameters_by_path.peer_from_primary[0].values)
    : {})
    : (length(data.aws_ssm_parameters_by_path.peer_from_standby) > 0
      ? zipmap(data.aws_ssm_parameters_by_path.peer_from_standby[0].names, data.aws_ssm_parameters_by_path.peer_from_standby[0].values)
    : {})
  ) : {}

  peer_memory_id = lookup(local.peer_params, "${local.peer_ssm_path}/memory-id", "")
}

module "ai_region" {
  source = "../../modules/ai-region"
  count  = var.enabled ? 1 : 0

  name_prefix                  = var.name_prefix
  ssm_prefix                   = var.ssm_prefix
  vpc_id                       = var.vpc_id
  subnet_ids                   = var.private_subnet_ids
  kms_key_arn                  = var.kms_key_arn
  paging_topic_arn             = var.paging_topic_arn
  svc_api_log_group            = var.svc_api_log_group
  kb_source_dir                = "${path.module}/../../../ai/kb"
  memory_replicator_source_dir = "${path.module}/../../../lambdas/memory-replicator"
  peer_region                  = coalesce(var.peer_region, var.standby_region)
  peer_memory_id               = local.peer_memory_id
  log_retention_days           = var.log_retention_days
  force_destroy                = local.force_destroy
}
