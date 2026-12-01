locals {
  force_destroy = !contains(["stage", "prod"], var.env)
}

module "runbook" {
  source = "../../modules/runbook-lambda"

  org                        = var.org
  app_short                  = var.app_short
  env                        = var.env
  env_prefix                 = var.env_prefix
  primary_region             = var.primary_region
  standby_region             = var.standby_region
  ssm_prefix                 = var.ssm_prefix
  source_dir                 = "${path.module}/../../../lambdas/runbook"
  kms_key_arn                = var.kms_key_arn
  paging_topic_arn           = var.paging_topic_arn
  primary_switch_bucket_name = var.primary_switch_bucket_name
  primary_switch_bucket_arn  = var.primary_switch_bucket_arn
  global_cluster_id          = var.global_cluster_id
  standby_db_cluster_arn     = var.standby_db_cluster_arn
  standby_rds_proxy_endpoint = var.standby_rds_proxy_endpoint
  notices_esm_uuid           = var.notices_esm_uuid
  ecs_cluster_name           = var.ecs_cluster_name
  ecs_active_desired         = var.ecs_active_desired
  ecs_standby_desired        = var.ecs_standby_desired
  services                   = var.services
  auto_failover_armed        = var.auto_failover_armed
  log_retention_days         = var.log_retention_days
}

module "detection" {
  source = "../../modules/failover-detection"

  org                 = var.org
  app_short           = var.app_short
  env                 = var.env
  env_prefix          = var.env_prefix
  public_domain       = var.public_domain
  canary_source_dir   = "${path.module}/../../../canaries/probe"
  services            = var.services
  kms_key_arn         = var.kms_key_arn
  paging_topic_arn    = var.paging_topic_arn
  failover_lambda_arn = module.runbook.failover_lambda_arn
  force_destroy       = local.force_destroy
}
