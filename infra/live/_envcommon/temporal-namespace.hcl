locals {
  env_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/temporal-namespace"
}

inputs = {
  enabled = local.env_vars.locals.enable_temporal
}
