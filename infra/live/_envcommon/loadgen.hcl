locals {
  env_vars    = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  region_vars = read_terragrunt_config(find_in_parent_folders("region.hcl"))
  region      = local.region_vars.locals.region
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/loadgen"
}

inputs = {
  enabled            = local.env_vars.locals.enable_loadgen
  vpc_cidr           = local.env_vars.locals.vpc_cidrs[local.region]
  log_retention_days = local.env_vars.locals.log_retention_days
}
