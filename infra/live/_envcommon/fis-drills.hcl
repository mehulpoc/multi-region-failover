locals {
  env_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/fis-drills"
}

dependency "foundation" {
  config_path = "../00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    vpc_id             = "vpc-00000000"
    private_subnet_ids = ["subnet-00000001", "subnet-00000002"]
  }
}

dependency "database" {
  config_path = "../10-database"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    cluster_arn = "arn:aws:rds:us-east-1:111122223333:cluster:mock"
  }
}

dependency "messaging" {
  config_path = "../30-messaging"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    notices_lambda_arn = "arn:aws:lambda:us-east-1:111122223333:function:mock-notices"
  }
}

dependency "application" {
  config_path = "../40-application"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    ecs_cluster_arn = "arn:aws:ecs:us-east-1:111122223333:cluster/mock"
  }
}

inputs = {
  enabled            = local.env_vars.locals.enable_fis_drills
  vpc_id             = dependency.foundation.outputs.vpc_id
  private_subnet_ids = dependency.foundation.outputs.private_subnet_ids
  db_cluster_arn     = dependency.database.outputs.cluster_arn
  notices_lambda_arn = dependency.messaging.outputs.notices_lambda_arn
  ecs_cluster_arn    = dependency.application.outputs.ecs_cluster_arn
}
