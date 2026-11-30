locals {
  env_vars    = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  region_vars = read_terragrunt_config(find_in_parent_folders("region.hcl"))
  org_vars    = read_terragrunt_config(find_in_parent_folders("org.hcl"))
  is_primary  = local.region_vars.locals.region == local.org_vars.locals.primary_region
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/ai-platform"
}

dependency "foundation" {
  config_path = "../00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id                 = "vpc-00000000"
    private_subnet_ids     = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn            = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000000"
    paging_topic_arn       = "arn:aws:sns:us-east-1:111122223333:mock-paging"
    service_log_group_names = {
      "svc-api" = "/acme/app1/dev/svc-api"
    }
  }
}

inputs = {
  enabled             = local.env_vars.locals.enable_ai_platform
  is_primary          = local.is_primary
  vpc_id              = dependency.foundation.outputs.vpc_id
  private_subnet_ids  = dependency.foundation.outputs.private_subnet_ids
  kms_key_arn         = dependency.foundation.outputs.kms_key_arn
  paging_topic_arn    = dependency.foundation.outputs.paging_topic_arn
  svc_api_log_group   = dependency.foundation.outputs.service_log_group_names["svc-api"]
  log_retention_days  = local.env_vars.locals.log_retention_days
}
