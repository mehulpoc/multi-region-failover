module "messaging" {
  source = "../../modules/app-messaging"

  name_prefix        = var.name_prefix
  ssm_prefix         = var.ssm_prefix
  source_dir         = "${path.module}/../../../lambdas/notices"
  kms_key_arn        = var.kms_key_arn
  paging_topic_arn   = var.paging_topic_arn
  ledger_bucket_name = var.ledger_bucket_name
  ledger_bucket_arn  = var.ledger_bucket_arn
  enable_notices_esm = var.enable_notices_esm
  log_retention_days = var.log_retention_days
}
