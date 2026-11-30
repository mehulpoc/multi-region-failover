data "aws_caller_identity" "current" {}

locals {
  account_id    = data.aws_caller_identity.current.account_id
  force_destroy = !contains(["stage", "prod"], var.env)
  enable_rtc    = contains(["stage", "prod"], var.env)
}

module "documents_crr" {
  source = "../../modules/s3-crr"
  providers = {
    aws.primary = aws.primary
    aws.standby = aws.standby
  }

  name_prefix         = var.env_prefix
  primary_bucket_name = "${var.env_prefix}-use1-docs-${local.account_id}"
  standby_bucket_name = "${var.env_prefix}-usw2-docs-${local.account_id}"
  primary_kms_key_arn = var.primary_kms_key_arn
  standby_kms_key_arn = var.standby_kms_key_arn
  enable_rtc          = local.enable_rtc
  force_destroy       = local.force_destroy
}

resource "aws_ssm_parameter" "primary_docs_bucket" {
  provider = aws.primary
  name     = "/${var.org}/${var.app_short}/${var.env}/${var.primary_region}/documents/bucket-name"
  type     = "String"
  value    = module.documents_crr.primary_bucket_name
}

resource "aws_ssm_parameter" "standby_docs_bucket" {
  provider = aws.standby
  name     = "/${var.org}/${var.app_short}/${var.env}/${var.standby_region}/documents/bucket-name"
  type     = "String"
  value    = module.documents_crr.standby_bucket_name
}
