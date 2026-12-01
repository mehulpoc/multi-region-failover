locals {
  env_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/global-switches-dns"
}

dependency "foundation_primary" {
  config_path = "../../us-east-1/00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id           = "vpc-00000001"
    paging_topic_arn = "arn:aws:sns:us-east-1:111122223333:mock-paging"
  }
}

dependency "foundation_standby" {
  config_path = "../../us-west-2/00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id           = "vpc-00000002"
    paging_topic_arn = "arn:aws:sns:us-west-2:111122223333:mock-paging"
  }
}

# Note on acyclic DAG decoupling (Section 2.2 & 3.3):
#   40-application depends on global/10-switches-dns (for hosted zone IDs and switch buckets).
#   To prevent a Terragrunt DAG cycle, when enable_application_dns = true (Section 3.3 step 10),
#   stacks/global-switches-dns reads primary/standby NLB & ALB DNS names and zone IDs from SSM
#   Parameter Store under /<org>/<app_short>/<env>/<region>/application/* rather than via a
#   Terragrunt dependency block on 40-application.

inputs = {
  primary_vpc_id           = dependency.foundation_primary.outputs.vpc_id
  standby_vpc_id           = dependency.foundation_standby.outputs.vpc_id
  primary_paging_topic_arn = dependency.foundation_primary.outputs.paging_topic_arn
  standby_paging_topic_arn = dependency.foundation_standby.outputs.paging_topic_arn
  enable_application_dns   = local.env_vars.locals.enable_application_dns
}
