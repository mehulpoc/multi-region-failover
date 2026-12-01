locals {
  global_cluster_identifier = "${var.env_prefix}-aurora-global"
}

module "aurora" {
  source = "../../modules/aurora-global"

  name_prefix               = var.name_prefix
  env_prefix                = var.env_prefix
  org                       = var.org
  app_short                 = var.app_short
  env                       = var.env
  ssm_prefix                = var.ssm_prefix
  is_primary                = var.is_primary
  global_cluster_identifier = local.global_cluster_identifier
  peer_region               = var.peer_region
  vpc_id                    = var.vpc_id
  subnet_ids                = var.private_subnet_ids
  kms_key_arn               = var.kms_key_arn
  min_acu                   = var.aurora_min_acu
  max_acu                   = var.aurora_max_acu
  deletion_protection       = var.aurora_deletion_protection
  backup_retention_days     = var.aurora_backup_retention
  enable_write_forwarding   = var.enable_write_forwarding
  instance_count            = var.env == "prod" ? 2 : 1
  log_retention_days        = var.log_retention_days
}
