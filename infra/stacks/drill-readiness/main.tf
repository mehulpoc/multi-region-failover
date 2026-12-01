locals {
  force_destroy = !contains(["stage", "prod"], var.env)
}

module "mwaa" {
  source = "../../modules/mwaa-drill-readiness"
  count  = var.enabled ? 1 : 0

  name_prefix               = var.name_prefix
  vpc_id                    = var.vpc_id
  private_subnet_ids        = var.private_subnet_ids
  kms_key_arn               = var.kms_key_arn
  paging_topic_arn          = var.paging_topic_arn
  primary_switch_bucket_arn = var.primary_switch_bucket_arn
  dags_source_dir           = "${path.module}/../../../airflow/dags"
  force_destroy             = local.force_destroy
}
