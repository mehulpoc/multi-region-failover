terraform {
  source = "${dirname(find_in_parent_folders("root.hcl"))}/../stacks/dashboard"
}

dependency "foundation" {
  config_path = "../00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    paging_topic_arn = "arn:aws:sns:us-west-2:111122223333:mock-paging"
  }
}

dependency "failover" {
  config_path = "../50-failover"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    composite_alarm_name = "acme-app1-dev-region-impaired"
    failover_lambda_name = "acme-app1-dev-failover"
  }
}

inputs = {
  composite_alarm_name = dependency.failover.outputs.composite_alarm_name
  failover_lambda_name = dependency.failover.outputs.failover_lambda_name
}
