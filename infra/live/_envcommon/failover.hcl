locals {
  env_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/failover"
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

dependency "database" {
  config_path = "../10-database"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    global_cluster_id = "acme-app1-dev-global"
    cluster_arn       = "arn:aws:rds:us-west-2:111122223333:cluster:mock"
    rds_proxy_endpoint = "mock.proxy.us-west-2.rds.amazonaws.com"
  }
}

dependency "messaging" {
  config_path = "../30-messaging"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    notices_esm_uuid = "00000000-0000-0000-0000-000000000000"
  }
}

dependency "application" {
  config_path = "../40-application"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    ecs_cluster_name = "acme-app1-dev-usw2"
  }
}

dependency "switches_dns" {
  config_path = "../../global/10-switches-dns"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    primary_switch_bucket_name = "acme-app1-dev-usw2-switches-mock"
    primary_switch_bucket_arn  = "arn:aws:s3:::acme-app1-dev-usw2-switches-mock"
    standby_switch_bucket_name = "acme-app1-dev-use1-switches-mock"
  }
}

inputs = {
  vpc_id                     = dependency.foundation.outputs.vpc_id
  private_subnet_ids         = dependency.foundation.outputs.private_subnet_ids
  kms_key_arn                = dependency.foundation.outputs.kms_key_arn
  paging_topic_arn           = dependency.foundation.outputs.paging_topic_arn
  global_cluster_id          = dependency.database.outputs.global_cluster_id
  standby_db_cluster_arn     = dependency.database.outputs.cluster_arn
  standby_rds_proxy_endpoint = dependency.database.outputs.rds_proxy_endpoint
  notices_esm_uuid           = dependency.messaging.outputs.notices_esm_uuid
  ecs_cluster_name           = dependency.application.outputs.ecs_cluster_name
  ecs_active_desired         = local.env_vars.locals.ecs_active_desired
  ecs_standby_desired        = local.env_vars.locals.ecs_standby_desired
  primary_switch_bucket_name = dependency.switches_dns.outputs.primary_switch_bucket_name
  primary_switch_bucket_arn  = dependency.switches_dns.outputs.primary_switch_bucket_arn
  auto_failover_armed        = local.env_vars.locals.auto_failover_armed_default
  log_retention_days         = local.env_vars.locals.log_retention_days
}
