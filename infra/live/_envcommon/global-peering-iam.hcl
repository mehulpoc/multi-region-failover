locals {
  env_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/global-peering-iam"
}

dependency "foundation_primary" {
  config_path = "../../us-east-1/00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id                 = "vpc-00000001"
    vpc_cidr               = "10.10.0.0/16"
    private_route_table_ids = ["rtb-00000001"]
  }
}

dependency "foundation_standby" {
  config_path = "../../us-west-2/00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id                  = "vpc-00000002"
    vpc_cidr                = "10.11.0.0/16"
    private_route_table_ids = ["rtb-00000002"]
  }
}

inputs = {
  primary_vpc_id                  = dependency.foundation_primary.outputs.vpc_id
  primary_vpc_cidr                = dependency.foundation_primary.outputs.vpc_cidr
  primary_private_route_table_ids = dependency.foundation_primary.outputs.private_route_table_ids
  standby_vpc_id                  = dependency.foundation_standby.outputs.vpc_id
  standby_vpc_cidr                = dependency.foundation_standby.outputs.vpc_cidr
  standby_private_route_table_ids = dependency.foundation_standby.outputs.private_route_table_ids
  operator_mfa_required           = local.env_vars.locals.operator_mfa_required
  monthly_budget_usd              = local.env_vars.locals.monthly_budget_usd
  alert_email                     = local.env_vars.locals.alert_email
}
