locals {
  env_vars    = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  region_vars = read_terragrunt_config(find_in_parent_folders("region.hcl"))
  org_vars    = read_terragrunt_config(find_in_parent_folders("org.hcl"))
  is_primary  = local.region_vars.locals.region == local.org_vars.locals.primary_region
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/application"
}

dependency "foundation" {
  config_path = "../00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id                  = "vpc-00000000"
    public_subnet_ids       = ["subnet-10000001", "subnet-10000002"]
    private_subnet_ids      = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn             = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000000"
    ecr_repository_urls     = {}
    service_log_group_names = {}
  }
}

dependency "database" {
  config_path = "../10-database"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    service_wiring = {}
  }
}

dependency "messaging" {
  config_path = "../30-messaging"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    service_wiring = {}
  }
}

dependency "streaming" {
  config_path  = "../20-streaming"
  skip_outputs = !local.env_vars.locals.enable_streaming
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    service_wiring = {}
  }
}

dependency "ai_platform" {
  config_path  = "../35-ai-platform"
  skip_outputs = !local.env_vars.locals.enable_ai_platform
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    service_wiring = {}
  }
}

dependency "switches_dns" {
  config_path = "../../global/10-switches-dns"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    public_zone_id               = "Z0000000000PUBLIC"
    private_zone_id              = "Z0000000000PRIVATE"
    primary_switch_bucket_name   = "acme-app1-dev-usw2-switches-mock"
    standby_switch_bucket_name   = "acme-app1-dev-use1-switches-mock"
  }
}

inputs = {
  is_primary                 = local.is_primary
  vpc_id                     = dependency.foundation.outputs.vpc_id
  public_subnet_ids          = dependency.foundation.outputs.public_subnet_ids
  private_subnet_ids         = dependency.foundation.outputs.private_subnet_ids
  kms_key_arn                = dependency.foundation.outputs.kms_key_arn
  ecr_repository_urls        = dependency.foundation.outputs.ecr_repository_urls
  service_log_group_names    = dependency.foundation.outputs.service_log_group_names
  public_zone_id             = dependency.switches_dns.outputs.public_zone_id
  private_zone_id            = dependency.switches_dns.outputs.private_zone_id
  primary_switch_bucket_name = dependency.switches_dns.outputs.primary_switch_bucket_name
  standby_switch_bucket_name = dependency.switches_dns.outputs.standby_switch_bucket_name
  desired_count              = local.is_primary ? local.env_vars.locals.ecs_primary_desired : local.env_vars.locals.ecs_standby_desired
  active_desired_count       = local.env_vars.locals.ecs_active_desired
  stripe_allow_live_keys     = local.env_vars.locals.stripe_allow_live_keys
  enable_temporal            = local.env_vars.locals.enable_temporal
  capability_wiring = {
    database    = dependency.database.outputs.service_wiring
    messaging   = dependency.messaging.outputs.service_wiring
    streaming   = dependency.streaming.outputs.service_wiring
    ai_platform = dependency.ai_platform.outputs.service_wiring
  }
}
