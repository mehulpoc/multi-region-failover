locals {
  force_destroy = !contains(["stage", "prod"], var.env)
}

module "flink_lake" {
  source = "../../modules/flink-lake"
  count  = var.enabled ? 1 : 0

  name_prefix                    = var.name_prefix
  ssm_prefix                     = var.ssm_prefix
  vpc_id                         = var.vpc_id
  subnet_ids                     = var.private_subnet_ids
  msk_security_group_id          = var.msk_security_group_id
  msk_bootstrap_brokers_sasl_iam = var.msk_bootstrap_brokers_sasl_iam
  msk_cluster_arn                = var.msk_cluster_arn
  kms_key_arn                    = var.kms_key_arn
  start_application              = var.start_flink_on_create
  force_destroy                  = local.force_destroy
  log_retention_days             = var.log_retention_days
}

module "glue_etl" {
  source = "../../modules/glue-lake-etl"
  count  = var.enabled ? 1 : 0

  name_prefix        = var.name_prefix
  ssm_prefix         = var.ssm_prefix
  lake_bucket_name   = module.flink_lake[0].lake_bucket_name
  lake_bucket_arn    = module.flink_lake[0].lake_bucket_arn
  glue_database_name = module.flink_lake[0].glue_database_name
  kms_key_arn        = var.kms_key_arn
  script_source_path = "${path.module}/../../../glue/booking-daily/booking_daily.py"
  enable_schedule    = var.enable_glue_schedule
}
