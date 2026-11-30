locals {
  env_vars    = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  region_vars = read_terragrunt_config(find_in_parent_folders("region.hcl"))
  org_vars    = read_terragrunt_config(find_in_parent_folders("org.hcl"))
  is_primary  = local.region_vars.locals.region == local.org_vars.locals.primary_region
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/database"
}

dependency "foundation" {
  config_path = "../00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id                 = "vpc-00000000"
    private_subnet_ids     = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn            = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000000"
    kms_replica_key_arn    = "arn:aws:kms:us-west-2:111122223333:key/mrk-00000000"
  }
}

inputs = {
  is_primary                  = local.is_primary
  vpc_id                      = dependency.foundation.outputs.vpc_id
  private_subnet_ids          = dependency.foundation.outputs.private_subnet_ids
  kms_key_arn                 = dependency.foundation.outputs.kms_key_arn
  aurora_min_acu              = local.env_vars.locals.aurora_min_acu
  aurora_max_acu              = local.env_vars.locals.aurora_max_acu
  aurora_deletion_protection  = local.env_vars.locals.aurora_deletion_protection
  aurora_backup_retention     = local.env_vars.locals.aurora_backup_retention_days
  enable_write_forwarding     = !local.is_primary
}
