locals {
  env_vars    = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  region_vars = read_terragrunt_config(find_in_parent_folders("region.hcl"))
  org_vars    = read_terragrunt_config(find_in_parent_folders("org.hcl"))
  region      = local.region_vars.locals.region
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/foundation"
}

inputs = {
  vpc_cidr           = local.env_vars.locals.vpc_cidrs[local.region]
  log_retention_days = local.env_vars.locals.log_retention_days
  alert_email        = local.env_vars.locals.alert_email
  replicate_ecr_to   = local.region == local.org_vars.locals.primary_region ? local.org_vars.locals.standby_region : null
  is_primary_region  = local.region == local.org_vars.locals.primary_region
}
