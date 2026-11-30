locals {
  env_vars    = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  region_vars = read_terragrunt_config(find_in_parent_folders("region.hcl"))
  org_vars    = read_terragrunt_config(find_in_parent_folders("org.hcl"))
  is_primary  = local.region_vars.locals.region == local.org_vars.locals.primary_region
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/messaging"
}

dependency "foundation" {
  config_path = "../00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id             = "vpc-00000000"
    private_subnet_ids = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn        = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000000"
    paging_topic_arn   = "arn:aws:sns:us-east-1:111122223333:mock-paging"
  }
}

dependency "documents_crr" {
  config_path = "../../global/15-documents-crr"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    primary_bucket_name = "acme-app1-dev-use1-docs-mock"
    primary_bucket_arn  = "arn:aws:s3:::acme-app1-dev-use1-docs-mock"
    standby_bucket_name = "acme-app1-dev-usw2-docs-mock"
    standby_bucket_arn  = "arn:aws:s3:::acme-app1-dev-usw2-docs-mock"
  }
}

inputs = {
  is_primary            = local.is_primary
  enable_notices_esm    = local.is_primary
  vpc_id                = dependency.foundation.outputs.vpc_id
  private_subnet_ids    = dependency.foundation.outputs.private_subnet_ids
  kms_key_arn           = dependency.foundation.outputs.kms_key_arn
  paging_topic_arn      = dependency.foundation.outputs.paging_topic_arn
  ledger_bucket_name    = local.is_primary ? dependency.documents_crr.outputs.primary_bucket_name : dependency.documents_crr.outputs.standby_bucket_name
  ledger_bucket_arn     = local.is_primary ? dependency.documents_crr.outputs.primary_bucket_arn : dependency.documents_crr.outputs.standby_bucket_arn
  log_retention_days    = local.env_vars.locals.log_retention_days
}
