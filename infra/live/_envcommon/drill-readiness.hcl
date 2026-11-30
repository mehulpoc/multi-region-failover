locals {
  env_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/drill-readiness"
}

dependency "foundation" {
  config_path = "../00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id             = "vpc-00000000"
    private_subnet_ids = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn        = "arn:aws:kms:us-west-2:111122223333:key/mrk-00000000"
    paging_topic_arn   = "arn:aws:sns:us-west-2:111122223333:mock-paging"
  }
}

dependency "switches_dns" {
  config_path = "../../global/10-switches-dns"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    primary_switch_bucket_arn = "arn:aws:s3:::acme-app1-dev-usw2-switches-mock"
  }
}

inputs = {
  enabled                   = local.env_vars.locals.enable_mwaa
  vpc_id                    = dependency.foundation.outputs.vpc_id
  private_subnet_ids        = dependency.foundation.outputs.private_subnet_ids
  kms_key_arn               = dependency.foundation.outputs.kms_key_arn
  paging_topic_arn          = dependency.foundation.outputs.paging_topic_arn
  primary_switch_bucket_arn = dependency.switches_dns.outputs.primary_switch_bucket_arn
  log_retention_days        = local.env_vars.locals.log_retention_days
}
