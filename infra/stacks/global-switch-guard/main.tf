# Deploys one read-only switch-guard Lambda per switch bucket (Section 3.2 & T12):
#   - us-west-2 guard watches primary_switch_bucket (which holds us-east-1 switches)
#   - us-east-1 guard watches standby_switch_bucket (which holds us-west-2 switches)

locals {
  guard_source_dir = "${path.module}/../../../lambdas/switch-guard"
}

module "guard_standby_bucket" {
  source    = "../../modules/switch-guard"
  providers = { aws = aws.standby }

  name                     = "${var.env_prefix}-usw2-switch-guard"
  source_dir               = local.guard_source_dir
  local_switch_bucket_name = var.primary_switch_bucket_name
  local_switch_bucket_arn  = var.primary_switch_bucket_arn
  peer_switch_bucket_name  = var.standby_switch_bucket_name
  peer_switch_bucket_arn   = var.standby_switch_bucket_arn
  local_bucket_region      = var.standby_region
  peer_bucket_region       = var.primary_region
  local_target_region      = var.primary_region
  peer_target_region       = var.standby_region
  paging_topic_arn         = var.standby_paging_topic_arn
  log_retention_days       = var.log_retention_days
}

module "guard_primary_bucket" {
  source    = "../../modules/switch-guard"
  providers = { aws = aws.primary }

  name                     = "${var.env_prefix}-use1-switch-guard"
  source_dir               = local.guard_source_dir
  local_switch_bucket_name = var.standby_switch_bucket_name
  local_switch_bucket_arn  = var.standby_switch_bucket_arn
  peer_switch_bucket_name  = var.primary_switch_bucket_name
  peer_switch_bucket_arn   = var.primary_switch_bucket_arn
  local_bucket_region      = var.primary_region
  peer_bucket_region       = var.standby_region
  local_target_region      = var.standby_region
  peer_target_region       = var.primary_region
  paging_topic_arn         = var.primary_paging_topic_arn
  log_retention_days       = var.log_retention_days
}
