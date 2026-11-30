locals {
  env_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/global-switch-guard"
}

dependency "switches_dns" {
  config_path = "../10-switches-dns"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    primary_switch_bucket_name = "acme-app1-dev-usw2-switches-mock"
    primary_switch_bucket_arn  = "arn:aws:s3:::acme-app1-dev-usw2-switches-mock"
    standby_switch_bucket_name = "acme-app1-dev-use1-switches-mock"
    standby_switch_bucket_arn  = "arn:aws:s3:::acme-app1-dev-use1-switches-mock"
  }
}

dependency "foundation_primary" {
  config_path = "../../us-east-1/00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    paging_topic_arn = "arn:aws:sns:us-east-1:111122223333:mock-paging"
  }
}

dependency "foundation_standby" {
  config_path = "../../us-west-2/00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    paging_topic_arn = "arn:aws:sns:us-west-2:111122223333:mock-paging"
  }
}

inputs = {
  primary_switch_bucket_name = dependency.switches_dns.outputs.primary_switch_bucket_name
  primary_switch_bucket_arn  = dependency.switches_dns.outputs.primary_switch_bucket_arn
  standby_switch_bucket_name = dependency.switches_dns.outputs.standby_switch_bucket_name
  standby_switch_bucket_arn  = dependency.switches_dns.outputs.standby_switch_bucket_arn
  primary_paging_topic_arn   = dependency.foundation_primary.outputs.paging_topic_arn
  standby_paging_topic_arn   = dependency.foundation_standby.outputs.paging_topic_arn
  log_retention_days         = local.env_vars.locals.log_retention_days
}
